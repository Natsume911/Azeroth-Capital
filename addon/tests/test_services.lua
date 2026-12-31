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
-- in two lines (who and what; the materials held or missing at today's
-- prices and the price lines without a tip history and with the median of
-- three services), the reply and the ad written in the chat box and never
-- sent, the panel opening by itself but never in combat (after it), the
-- option, the sound and the visual alert on by default with Enchanting;
-- the line under the trade window, services logged on completion (the
-- game's message, or both accepts then the window closing with the money
-- seen to arrive), none for a cancelled trade, no other player's name or
-- message kept; the self-test, /ac ench, the minimap's line. A trade's
-- evidence: the money arriving after the window closed or before it, both
-- ways, never (nothing logged, the note counts it) or another amount; no
-- money (presumed, «da confermare», out of the totals, then «Confermato»
-- from the menu); the game's message (at once, or confirming a presumed
-- one); a late failure (nothing); a new trade before the wait ends; a
-- payment after a presumed service (confirmed), one before (not). English. Then the demand: the asks for
-- enchants not known counted and shown in the footer, the asks not read
-- counted, the generic ones, each once (a specific ask taking a generic
-- one's place), sellers and the player's own left out, only while resting
-- with chat readable; the listening ticks (resting, not in lockdown or
-- under a restriction, an enchanter, a late tick); the saved schema key by
-- key, its pruning at login and when writing, its caps, and no name or
-- text in it; «risposta preparata»; a choice of ranks shown instead of a
-- guess; the game's escape sequences neutralised, the length read capped,
-- a "%" kept as text; the trade line's warning when the money offered is
-- below the player's own materials; the buyer's tab (the list by slot from
-- the recorded enchants and the app's, the cost, what is held, the median
-- tip, the request in the client's language written for Trade and never
-- sent, the materials' item view); Shift-click links through
-- ChatFrameUtil.InsertLink; the self-test's note. Then a request's path:
-- prepared and sent told apart (CHAT_MSG_WHISPER_INFORM, a whisper to
-- someone else marking nothing), trades opened and services done marked,
-- the session's funnel line, p/s/o/c in the demand's buckets once per row
-- and only for asks counted, never a name; a generic ask told after
-- (g to k or x, once, from the row's right-click menu); other enchanters'
-- adverts kept in memory only (never saved, gone after 30 minutes, fifty
-- at most), the buyer's «offerto da», «Scrivigli» written and never sent;
-- the alert (the raid notice, the error line, a frame of its own; once in
-- 20 seconds, held back in combat, not while the panel shows the
-- requests); the historical cost `c` of a service from the purchase
-- records; the player's fee (set, cleared, in the row, the reply and the
-- ad, the warning below the materials, never in the demand, the services
-- or the median tip). The terminal's Services tab: its label in both
-- languages and its room in the terminal, /ac servizi and /ac services,
-- the status line (listening, not, no Enchanting), the panel's rows drawn
-- as a request arrives, Rispondi (written, never sent) and the right-click
-- menu from the tab, the path's marks, the week's counts from the demand
-- (an enchant not known marked; last week's while this one is nearly
-- empty), the services logged with the median of S.TipMedian, the buyer's
-- button, Today's line and its click. A service over several trades with
-- the same player: the materials before, the money or an item after (one
-- record updated in place, `u`), the money before, another player's trade
-- and the trades outside the windows left out, part of the materials
-- (mixed, then paid back), units beyond one cast and given back, two
-- services for one player, the caps of the memory, no name saved; an
-- item's value (merchant, auction after the cut, disenchanting); the ids
-- (stable, legacy ones in the log's order, never one taken off); the right
-- click on a logged service in the terminal («I materiali erano del
-- cliente», «Togli dal registro» and `servicesRemoved`, kept 30 days).
-- Forever's necklace: the slot's words and the new stats' (spell power,
-- healing, deflection; a stat of two words, «neck def» as Deflection), its
-- rows, its keys in the demand, an advert of it, its button in the buyer's
-- tab. No glyph the game's fonts lack.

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
-- The client's font objects and a button's three fonts, as far as the
-- style's drawing reads and writes them (Theme.lua): a font object has a
-- name and copies another's; a button of the game's template starts with
-- GameFontNormal, GameFontHighlight and GameFontDisable.
local function fontObject(name)
	local o = { name = name, size = 12 }
	function o:GetName() return self.name end
	function o:CopyFontObject(other) self.from = type(other) == "string" and _G[other] or other end
	function o:GetFont() return "Fonts\\ARIALN.TTF", self.size, "" end
	function o:SetFont(_, size) self.size = size end
	function o:SetTextColor() end
	function o:SetShadowColor() end
	_G[name] = o
	return o
end
for _, n in ipairs({ "GameFontNormal", "GameFontHighlight", "GameFontDisable", "GameFontNormalSmall", "GameFontHighlightSmall", "GameFontDisableSmall" }) do fontObject(n) end
-- A line's wrapping, as set (the layout's other calls stay no-ops).
do
	local meta = getmetatable(mock.widget())
	local index = meta.__index
	meta.__index = function(t, k)
		if k == "SetWordWrap" then return function(self, on) rawset(self, "wraps", on) end end
		if k == "SetMaxLines" then return function(self, n) rawset(self, "maxLines", n) end end
		return index(t, k)
	end
end
function CreateFont(name) return fontObject(name) end
do
	local createFrame = CreateFrame
	CreateFrame = function(kind, name, parent, template)
		local f = createFrame(kind, name, parent, template)
		if kind == "Button" then
			local function obj(o) return type(o) == "string" and _G[o] or o end
			if template == "UIPanelButtonTemplate" then
				rawset(f, "fontNormal", GameFontNormal)
				rawset(f, "fontHighlight", GameFontHighlight)
				rawset(f, "fontDisabled", GameFontDisable)
			end
			for _, k in ipairs({ "Normal", "Highlight", "Disabled" }) do
				rawset(f, "Set" .. k .. "FontObject", function(self, o) rawset(self, "font" .. k, obj(o)) end)
				rawset(f, "Get" .. k .. "FontObject", function(self) return rawget(self, "font" .. k) end)
			end
		end
		return f
	end
end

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

-- -------------------- a customer or another enchanter; goods and quests
-- «pst», «whisper me», «bitte», «svp» end an advert as they end a request;
-- a word like «available» asks when the message is a question.

do
	for _, text in ipairs({ "Enchanter here! Your mats, tips appreciated. PST", "Enchanting services: crusader, +7 agi boots, +4 stats chest. Your mats, pst!",
		"Free enchants with your mats, whisper me", "300 Enchanter in IF, all enchants, your mats + tip, /w me",
		"Enchanter online, can do crusader / fiery / +7 agi boots, pst with mats", "Need enchants? I can do crusader and +7 agi boots, your mats",
		"Any enchants needed? your mats, tips, pst", "Can enchant +7 agi boots, crusader, your mats", "I can enchant weapons with crusader, pst",
		"Levelling enchanting: free +stam bracers, +agi boots, need your mats", "Incantatore disponibile, scrivimi: crociato, agilità stivali, materiali tuoi",
		"Incantatore 300, tutti gli incantamenti, pm per info", "Verzauberer hier, bitte anwhispern, eure Mats", "VZ 300 online, alle Verzauberungen, bitte whisper",
		"Enchanteur 300 dispo, vos compos, mp svp", "Encantador disponible, hago cruzado y agilidad en botas, susurrame", S.AdText() }) do
		check(S.Read(text).seller, "an advertisement, however it ends: " .. text)
	end
	local function asked(text, slot, stat, n)
		local r = S.Read(text)
		if r.seller then return false end
		if not slot then return r.generic end
		for _, a in ipairs(r.asks) do
			if a.slot == slot and a.stat == stat and a.n == n then return true end
		end
		return false
	end
	for _, text in ipairs({ "Enchanter available?", "incantatore disponibile?", "verzauberer verfügbar?", "enchanteur dispo svp ?", "any chanter?", "LF chanter",
		"enchanter pls", "LF enchanter, mats available", "LF enchanter mats ready", "Suche VZ, Mats vorhanden, Trinkgeld", "Cerco incantatore, materiali disponibili",
		"besoin d'un enchanteur, qui propose ?" }) do
		check(asked(text), "a customer: " .. text)
	end
	check(asked("enchanter available for crusader?", "weapon", "crusader") and asked("encantador disponible para cruzado?", "weapon", "crusader")
		and asked("Enchanteur dispo pour +7 agi bottes ? j'ai les compos", "boots", "agility", 7) and asked("LF someone selling enchant crusader", "weapon", "crusader")
		and asked("LF 9 stam bracers, your mats", "bracer", "stamina", 9), "and one who names the enchant")
	check(asked("LF +9 sta bracers", "bracer", "stamina", 9) and asked("ench around? +9 sta bracers", "bracer", "stamina", 9)
		and asked("LF Ench 9sta wrists 15agi hands", "bracer", "stamina", 9) and asked("LF Ench 9sta wrists 15agi hands", "gloves", "agility", 15)
		and #S.Read("LF Ench 9sta wrists 15agi hands").asks == 2, "«sta» is stamina: each number with its own")
	check(#S.Read("Marco sta bene, stivali nuovi").asks == 0, "and an Italian verb elsewhere")
	-- Goods, trainers, creatures, groups and gear: no request, nothing counted.
	for _, text in ipairs({ "WTB enchanting mats, strange dust, soul dust", "LF enchanting mats", "WTB enchanted leather x4", "need enchanted thorium bars",
		"Any enchanting trainer in SW?", "LF enchanting rod, runed copper", "cerco materiali da incantamento", "suche Verzauberungsmats", "suche Verzauberkunstlehrer",
		"cherche compos d'enchantement", "necesito encantamiento mats", "LF1M Scarlet Crusader quest, need dps", "LFM Crusader Strike paladin need healer",
		"can anyone help me kill Crusader Bearin?", "LF tank with def for shield quest", "WTB leather chest with stam", "WTB boots with +stam for lvl 20",
		"WTB weapon with crusader", "need boots of agility pls", "what does fiery weapon proc for?" }) do
		local r = S.Read(text)
		check(not r.seller and #r.asks == 0 and not r.generic and S.Classify(r).kind == nil, "no request for an enchanter: " .. text)
	end
	-- Enchants whose name is no stat, asked for by it: found among those
	-- known, whatever the client's language; the rank named, else all of
	-- them; with the slot when the message names one.
	local EFFECTS, added = AzerothCapitalDB.effects, {}
	local function known(list)
		local out = {}
		for k, v in pairs(list) do
			local id = 990000 + #added
			added[#added + 1] = id
			EFFECTS[id] = { name = v[1], prof = "Enchanting", r = {} }
			mock.spellText[id] = v[2] or "Permanently enchant."
			out[#out + 1], list[k] = S.Recipe(id), id
		end
		return out
	end
	local L = { life = { "Enchant Weapon - Lifestealing", "Permanently enchant a Melee Weapon to often steal life from the enemy and heal the wielder." },
		chill = { "Enchant Weapon - Icy Chill" }, unholy = { "Enchant Weapon - Unholy Weapon" }, winter = { "Enchant Weapon - Winter's Might" },
		beast1 = { "Enchant Weapon - Minor Beastslayer" }, beast2 = { "Enchant Weapon - Lesser Beastslayer" }, strike = { "Enchant Weapon - Superior Striking" },
		heal = { "Enchant Weapon - Healing Power", "Permanently enchant a Melee Weapon to add up to 55 to healing spells." },
		res = { "Enchant Cloak - Resistance" }, fire = { "Enchant Cloak - Fire Resistance" }, frost = { "Enchant Shield - Frost Resistance" },
		speed = { "Enchant Boots - Minor Speed" }, fish = { "Enchant Gloves - Fishing" }, ride = { "Enchant Gloves - Riding Skill" },
		off = { "Enchant Off-Hand - Superior Intellect" }, sp = { "Enchant Weapon - Spell Power", "Permanently enchant a Melee Weapon to add up to 30 damage to spells." } }
	local mine = known(L)
	local function answers(text, k)
		local cls, out = S.Classify(S.Read(text), k or mine), {}
		for _, r in ipairs(cls.rows) do out[#out + 1] = r.generic and "generic" or r.spell end
		return table.concat(out, ","), cls
	end
	for text, want in pairs({ ["WTB lifestealing enchant"] = L.life, ["LF enchanter for life stealing"] = L.life, ["LF lifesteal on my sword"] = L.life,
		["LF ench icy chill, have mats"] = L.chill, ["WTB unholy enchant on weapon"] = L.unholy, ["LF enchanter winter's might"] = L.winter,
		["LF enchanter winters might 2h"] = L.winter, ["LF enchanter for lesser beastslayer"] = L.beast2, ["WTB minor beast slayer enchant"] = L.beast1,
		["LF enchanter superior striking"] = L.strike, ["WTB resistance enchant on cloak"] = L.res, ["WTB fire res cloak enchant"] = L.fire,
		["LF enchanter frost resistance shield"] = L.frost, ["WTB minor speed boots enchant"] = L.speed, ["LF enchanter speed on boots"] = L.speed,
		["WTB fishing enchant"] = L.fish, ["LF enchanter for riding gloves"] = L.ride, ["LF enchanter intellect off-hand"] = L.off,
		["LF enchanter 30 spell damage on weapon"] = L.sp, ["LF enchanter 55 healing on weapon"] = L.heal }) do
		local got = answers(text)
		check(got == tostring(want), "by its name: " .. text .. " (" .. got .. ")")
	end
	local got, cls = answers("LF enchanter for beastslayer")
	check(got == tostring(L.beast2) and #cls.rows[1].alts == 2 and cls.kind == "specific", "no rank named: the highest, and the choice")
	check(answers("LF enchanter for crusader and lifestealing", mine) == tostring(L.life), "two asked, one known: that one")
	check(answers("Enchanter around? lifestealing pls") == tostring(L.life) and answers("lifestealing on 2h weapon?") == tostring(L.life), "asked as a question")
	check(answers("LF enchanter for speed on cloak") == "generic", "another slot than the enchant's: the player reads it")
	-- Not known, or not read: shown as it was written, never dropped.
	got, cls = answers("WTB lifestealing enchant", {})
	check(got == "generic" and cls.kind == "unread", "an enchant not known by that name: shown, counted as not read")
	-- The same names in talk, groups, goods and adverts.
	for _, text in ipairs({ "LFM Scholo, frost resistance needed", "need fire resistance gear for MC", "WTB fishing gloves", "any fishing trainer around?",
		"LF boots of speed", "WTB sword with lifestealing", "need striking weapon", "that proc was icy chill", "LF riding trainer", "unholy strength is great",
		"Lifestealing worth it on a rogue?", "WTB resistance potions", "LF mining bag", "WTS lifestealing enchant 5g", "Enchanter here, lifestealing, icy chill, pst" }) do
		check(answers(text) == "", "no request: " .. text .. " (" .. answers(text) .. ")")
	end
	-- An Italian client names them its way; an English request is read too.
	L = { life = { "Incanta Arma - Rubavita" }, winter = { "Incanta Arma - Vigore dell'Inverno" }, fire = { "Incanta Arma - Armardente" }, demon = { "Incanta Arma - Cacciatore di Demoni" },
		strike = { "Incanta Arma - Aggressione Massima" }, spirit = { "Incanta Arma a Due Mani - Spirito Massimo" } }
	mine = known(L)
	for text, want in pairs({ ["cerco incantatore per rubavita"] = L.life, ["WTB lifestealing enchant"] = L.life, ["LF winter's might"] = L.winter, ["LF fiery on weapon"] = L.fire,
		["cerco incantamento cacciatore di demoni"] = L.demon, ["LF enchanter superior striking"] = L.strike }) do
		check(answers(text) == tostring(want), "an Italian client: " .. text .. " (" .. answers(text) .. ")")
	end
	check(S.Recipe(L.winter).stat == nil and S.Recipe(L.fire).stat == "fiery" and S.Recipe(L.spirit).rank == 5, "a name of its own is no stat, «massimo» is Superior")
	for _, id in ipairs(added) do EFFECTS[id], mock.spellText[id] = nil, nil end
	S.SpellText()
	check(asked("crusader on my 2h?", "twohand", "crusader") and asked("LFM SM, and LF ench +7 agi boots", "boots", "agility", 7), "beside them, what is one")
end

-- ------------------------------- reading German, French and Spanish
-- Every language is read at once, whatever the client's (this one is
-- Italian): players mix languages on the same realm. Real-looking
-- messages, the asks and the adverts, and what must stay no request.

do
	local function ask(text, whisper)
		local r = S.Read(text, whisper)
		return r, r.asks[1]
	end
	local function is(a, slot, stat, n)
		return a ~= nil and a.slot == slot and a.stat == stat and a.n == n
	end
	local function generic(text, lang)
		local r = S.Read(text)
		return r and not r.seller and r.generic and (lang == nil or r.lang == lang)
	end
	-- German.
	check(generic("Suche Verzauberer", "de") and generic("VZ gesucht!") and generic("brauche einen VZ bitte") and generic("Jemand VZ da?")
		and generic("gibts nen Verzauberer online?"), "generic asks in German")
	local r, a = ask("Suche Verzauberer für Stiefel +7 Bewegl")
	check(is(a, "boots", "agility", 7) and r.generic and r.lang == "de" and not r.seller, "German: Stiefel +7 Bewegl")
	r, a = ask("Suche VZ: Armschienen Ausdauer +9, Mats habe ich")
	check(is(a, "bracer", "stamina", 9) and r.lang == "de", "German: the number after the stat (Armschienen Ausdauer +9)")
	r, a = ask("wer kann mir Kreuzfahrer auf die Waffe machen? TG gibts")
	check(is(a, "weapon", "crusader", nil), "German: Kreuzfahrer auf die Waffe")
	r, a = ask("brauche Brust +4 alle Werte")
	check(is(a, "chest", "stats", 4), "German: Brust +4 alle Werte")
	r, a = ask("suche jemand für Handschuhe Stärke +7")
	check(is(a, "gloves", "strength", 7), "German: Stärke folds to starke")
	r, a = ask("Halskette Zaubermacht?", true)
	check(is(a, "necklace", "spellpower", nil), "German: the necklace's spell power, in a whisper")
	r = S.Read("2H-Waffe Bewegl +25 gesucht")
	check(is(r.asks[1], "twohand", "agility", 25), "German: a two-hander (2H-Waffe)")
	-- French.
	check(generic("Cherche enchanteur", "fr") and generic("besoin d'un enchant svp") and generic("Un enchanteur dispo ?")
		and generic("qui peut m'enchanter ?"), "generic asks in French")
	r, a = ask("Cherche enchanteur pour bottes +7 agi")
	check(is(a, "boots", "agility", 7) and r.lang == "fr" and not r.seller, "French: bottes +7 agi")
	r, a = ask("besoin d'un enchant cape +3 agilité svp, j'ai les compos")
	check(is(a, "cloak", "agility", 3) and r.lang == "fr", "French: cape +3 agilité, accents off")
	r, a = ask("qui peut m'enchanter l'arme croisé ?")
	check(is(a, "weapon", "crusader", nil) and r.generic, "French: l'arme croisé")
	r, a = ask("LF enchanteur plastron carac +4")
	check(is(a, "chest", "stats", 4), "French: plastron carac +4")
	r, a = ask("cherche ench brassards endu +9")
	check(is(a, "bracer", "stamina", 9), "French: brassards endu +9")
	r, a = ask("cherche ench arme 2M agilité +25")
	check(is(a, "twohand", "agility", 25), "French: arme 2M")
	-- Spanish.
	check(generic("Busco encantador", "es") and generic("¿Algún encantador?") and generic("necesito un encantador porfa")
		and generic("alguien que me encante?"), "generic asks in Spanish")
	r, a = ask("Busco encantador para botas +7 agilidad")
	check(is(a, "boots", "agility", 7) and r.lang == "es" and not r.seller, "Spanish: botas +7 agilidad")
	r, a = ask("alguien que me encante el arma con cruzado? tengo mats")
	check(is(a, "weapon", "crusader", nil) and r.generic and r.lang == "es", "Spanish: el arma con cruzado")
	r, a = ask("necesito encantar capa con agilidad +3")
	check(is(a, "cloak", "agility", 3), "Spanish: capa con agilidad +3")
	r, a = ask("busco ench pecho estadísticas +4")
	check(is(a, "chest", "stats", 4), "Spanish: pecho estadísticas +4")
	r, a = ask("busco encantador para arma a dos manos agilidad +25")
	check(is(a, "twohand", "agility", 25), "Spanish: arma a dos manos")
	-- Languages mixed, as on an English realm.
	r, a = ask("LF ench bottes agi +7")
	check(is(a, "boots", "agility", 7), "English and French: LF ench bottes")
	r = S.Read("LF enchanter für Stiefel")
	check(r.generic and #r.asks == 0 and r.hint, "English and German: a slot with no stat is a generic ask, its enchant not read")
	-- Other enchanters' adverts in each language.
	for _, text in ipairs({ "Verkaufe Stiefel +7 Bewegl, eure Mats", "Biete alle Verzauberungen an, eure Mats + Trinkgeld", "VZ sucht Arbeit",
		"Mache alle VZ, kostenlos", "Vends enchant bottes +7 agi, vos compos", "Enchanteur 300 propose ses services, pourboire apprécié",
		"Enchanteur dispo, vos compos", "Ofrezco encantar botas +7 agilidad", "Vendo encantamientos, tus materiales + propina",
		"¿Quién necesita encantamientos? cruzado, botas agi", "WTS ench Kreuzfahrer, Stiefel Bewegl", "LFW enchanteur, vos compos" }) do
		check(S.Read(text).seller, "an advertisement: " .. text)
	end
	-- No request.
	for _, text in ipairs({ "meine Stiefel haben +7 Bewegl", "Suche Gruppe für BRT, brauche noch Heiler", "mes bottes ont +7 agi",
		"je cherche une guilde pour MC", "me encanta este juego", "busco grupo para MC, falta sanador", "tengo botas con +7 agilidad",
		"ya tengo botas +7 agilidad", "hay botas +7 agilidad en la subasta" }) do
		local x = S.Read(text)
		check(#x.asks == 0 and not x.generic, "no request: " .. text)
		check(S.Classify(x).kind == nil, "and nothing counted: " .. text)
	end
	-- A French bid is not enchanting; «me encanta» (I love it) neither.
	check(not S.Read("tu as vu mes enchères ?", true).generic and not S.Read("tu as vu mes enchères ?", true).ench, "a French bid (enchère) names no enchanting")
	check(not S.Read("me encanta, gracias!", true).generic, "«me encanta» names no enchanting, even whispered")
	check(S.Read("hola, eres encantador?", true).generic, "a whisper naming the enchanter asks the player")
	-- The language a reply goes in: English, unless the addon speaks the
	-- asker's language (here it speaks Italian: an Italian ask is answered
	-- in Italian, a German one in English).
	S.list = {}
	check(S.Read("Suche Verzauberer").lang == "de" and S.Read("cherche enchanteur svp").lang == "fr" and S.Read("busco encantador porfa").lang == "es",
		"each language told apart")
	check(has(S.ReplyText({ lang = "de" }), "Hi! I am an enchanter") and has(S.ReplyText({ lang = "it" }), "Ciao! Sono un incantatore"),
		"a German ask on an Italian addon: the reply in English; an Italian one in Italian")
	-- Rank labels and short names of recipes named by a German, French or
	-- Spanish client.
	check(S.ShortName("Stiefel verzaubern - Große Beweglichkeit") == "Stiefel Große Beweglichkeit"
		and S.ShortName("Enchantement de bottes (agilité supérieure)") == "bottes agilité supérieure"
		and S.ShortName("Enchantement d'arme 2M (Croisé)") == "arme 2M Croisé"
		and S.ShortName("Encantar botas: agilidad superior") == "botas agilidad superior"
		and S.ShortName("Enchant Boots - Greater Agility") == "Boots Greater Agility", "short names in each language, English as before")
	check(S.RankLabel({ name = "Stiefel verzaubern - Geringe Beweglichkeit", bonus = 3 }) == "geringe +3"
		and S.RankLabel({ name = "Enchantement de bottes (agilité mineure)" }) == "mineure"
		and S.RankLabel({ name = "Encantar botas: agilidad menor" }) == "menor", "a rank's words in each language")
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
	-- Essences: three Lesser Eternal at 1g 50s (4g 50s), or one Greater at
	-- 3g 60s split: the materials are worth the cheaper, and the price
	-- asks that.
	local LESSER, GREATER = 16202, 16203
	AzerothCapitalDB.effects[20099] = { name = "Enchant Demo - Eternal", prof = "Enchanting", r = { { LESSER, 3 } } }
	AzerothCapitalDB.scan.items[LESSER] = { 15000, 100, 10, 15000, { 15000, 100 } }
	AzerothCapitalDB.scan.items[GREATER] = { 36000, 100, 10, 36000, { 36000, 100 } }
	m = S.Materials(20099)
	check(m and m.cost == 36000, "three Lesser from a Greater split: " .. tostring(m and m.cost))
	check(S.PriceLines(m)[2] == "Con i miei: almeno 3g 60s + mancia", "the price asks what they cost: " .. tostring(S.PriceLines(m)[2]))
	AzerothCapitalDB.scan.items[GREATER] = nil
	check(S.Materials(20099).cost == 45000, "no Greater on sale: the Lesser as they are")
	AzerothCapitalDB.effects[20099], AzerothCapitalDB.scan.items[LESSER] = nil, nil
end

-- --------------------------------------------- the panel, reply and ad

do
	reset()
	bags[DREAM] = 10
	trade("LF +7 agi boots", "Buyer-Realm")
	local f = S.frame
	check(f:IsShown() and AzerothCapitalEnchanting == f, "the panel")
	local b = f.rows[1]
	-- Two lines: who · what · when · where, then the materials · the price.
	check(saw(b.head:GetText()) == "Buyer · |cff3cc48fEnchant Boots - Greater Agility|r · adesso · Commercio", "who asks, what, when, where: " .. tostring(b.head:GetText()))
	check(saw(b.info:GetText()) == "|cff3cc48fhai i materiali (2g 40s)|r · Con i tuoi materiali: mancia libera · Con i miei: almeno 2g 40s + mancia",
		"the materials held and the price, one line: " .. tostring(b.info:GetText()))
	check(rawget(b, "ask") == nil and rawget(b, "mats") == nil and rawget(b, "price") == nil, "nothing else on the row")
	local tipText = table.concat(b.tip, "\n")
	check(has(tipText, "«LF +7 agi boots»") and has(tipText, "8 Polvere di Sogno: ne hai 10") and has(tipText, "Materiali: hai tutto · valore 2g 40s"),
		"the tooltip: the full text, the materials, each one")
	check(has(tipText, "Clic destro: la tua tariffa per questo incantamento, o togli la richiesta."), "and what the right click does")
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
	check(f.rows[1].row.name == "Cliente" and has(saw(f.rows[1].head:GetText()), "Cliente · |cffb3a998generico|r · adesso")
		and has(saw(f.rows[1].info:GetText()), "materiali: dipendono da cosa gli serve"), "the newest first; a generic ask: " .. tostring(f.rows[1].head:GetText()))
	check(has(saw(f.rows[2].head:GetText()), "· 2 minuti fa · Commercio"), "the age moves on: " .. tostring(f.rows[2].head:GetText()))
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
	check(ad and saw(ad.text) == "/2 Enchanter available: Weapon Crusader, Chest Greater Stats, Boots Greater Stamina, Boots Greater Agility, Bracer Stamina. With your materials: a tip. Whisper me!",
		"the ad for Trade: " .. tostring(ad and ad.text))
	-- The Trade channel's number, as the game numbered it in a message.
	trade("hello", "Someone", { index = 5 })
	ns.Command("ench ad")
	check(mock.chatOpened[2] and mock.chatOpened[2].text:sub(1, 3) == "/5 ", "/ac ench ad, on the Trade channel's number: " .. tostring(mock.chatOpened[2] and mock.chatOpened[2].text))
	S.tradeIndex = nil
	check(#mock.chatSent == 0, "nothing ever sent")
	-- The wheel scrolls past eight.
	for i = 1, 9 do trade("LF enchanter", "Many" .. i) end
	check(has(saw(f.more:GetText()), "1-8 di 10"), "more than eight: " .. tostring(f.more:GetText()))
	f.OnMouseWheel(f, -1)
	check(S.offset == 1 and has(f.more:GetText(), "2-9 di 10"), "the wheel scrolls")
	reset()
end

-- ------------------------------------- opening by itself, combat, sound

do
	reset()
	S.alertAt = nil
	check(S.AutoOpen() and AzerothCapitalDB.settings.enchOpen == nil, "on by default for an enchanter")
	combat = true
	local sounds = mock.sounds
	trade("LF +7 agi boots", "Fighter")
	check(not S.frame:IsShown() and S.pendingOpen, "never in combat")
	check(mock.sounds == sounds and S.pendingAlert and S.pendingAlert.name == "Fighter", "no sound in combat: held back")
	combat = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(S.frame:IsShown() and not S.pendingOpen and not S.pendingAlert, "after combat it opens")
	check(mock.sounds == sounds + 1, "and the sound held back plays, before the panel takes the focus")
	-- The option.
	S.frame:Hide()
	ns.Options.Toggle("enchOpen")
	check(AzerothCapitalDB.settings.enchOpen == false and not S.AutoOpen(), "the option turns it off")
	trade("LF enchanter", "Quiet")
	check(not S.frame:IsShown() and rowOf("Quiet"), "listed, not opened")
	ns.Options.Toggle("enchOpen")
	check(AzerothCapitalDB.settings.enchOpen == nil and S.AutoOpen(), "back to automatic")
	-- The sound and the visual alert: on by default with Enchanting.
	check(ns.Options.State("enchSound") and AzerothCapitalDB.settings.enchSound == nil, "the sound is on by default for an enchanter")
	check(ns.Options.State("enchAlert") and AzerothCapitalDB.settings.enchAlert == nil, "and so is the visual alert")
	ns.Options.Toggle("enchSound")
	check(AzerothCapitalDB.settings.enchSound == false and not S.SoundOn(), "the sound turned off")
	ns.Options.Toggle("enchSound")
	check(AzerothCapitalDB.settings.enchSound == nil and S.SoundOn(), "and back to automatic")
	-- A character without Enchanting: off by default, nothing read.
	local profs = GetProfessions
	local known = c.recipes
	GetProfessions = function() return nil end
	c.recipes = {}
	check(not S.Enchanter() and not S.AutoOpen() and not S.SoundOn() and not S.AlertOn(), "off for a character without Enchanting: the panel, the sound, the alert")
	check(not ns.Options.State("enchSound") and not ns.Options.State("enchAlert"), "as the options say")
	ns.Options.Toggle("enchSound")
	check(AzerothCapitalDB.settings.enchSound == true and S.SoundOn(), "turned on by hand: kept")
	ns.Options.Toggle("enchSound")
	check(AzerothCapitalDB.settings.enchSound == nil, "and off again: automatic")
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
	check(has(S.frame.rows[1].head:GetText(), "(grado da verificare)"), "said on the row: " .. tostring(S.frame.rows[1].head:GetText()))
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
	-- One click writes the whisper that asks for the rest, never sends it.
	local util, sent, name = ChatFrameUtil, nil, nil
	ChatFrameUtil = { SendTellWithMessage = function(who, text) name, sent = who, text end }
	check(S.tradeFrame.ask:IsShown(), "something missing: the button that asks for it")
	S.tradeFrame.ask:Click()
	check(name == "Buyer-Realm" and sent == "For Enchant Boots - Greater Agility I still need: 3 Polvere di Sogno. Can you add them to the trade?", "written to them, in English: " .. tostring(name) .. " " .. tostring(sent))
	put(2, { id = DREAM, n = 3 })
	check(has(saw(S.tradeFrame.text:GetText()), "materiali: tutti ricevuti"), "all received: " .. tostring(S.tradeFrame.text:GetText()))
	sent = nil
	check(not S.tradeFrame.ask:IsShown() and not S.AskMissing() and sent == nil, "nothing missing: no button, nothing written")
	ChatFrameUtil = util
	-- The enchant on the item not traded, the money, both accept, the money
	-- arrives, closed: a service (both accepts, the gold moved by what the
	-- window showed, then the window closing).
	local gold0 = mock.player.money
	put(7, { id = BOOTS, n = 1, ench = "Enchant Boots - Greater Agility" })
	mock.trade.targetMoney = 5000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 0)
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	mock.player.money = mock.player.money + 5000
	mock.fire("PLAYER_MONEY")
	mock.fire("TRADE_CLOSED")
	mock.fire("TRADE_CLOSED")
	local e = services()[1]
	check(#services() == 1 and e.s == 20023 and e.e == "Enchant Boots - Greater Agility" and e.m == 5000 and e.r[DREAM] == 8 and e.mats == "client" and e.t == 5000,
		"a service logged: " .. tostring(e and e.mats) .. " " .. tostring(e and e.t))
	check(e.c == 0, "the client's materials only: nothing of yours, a historical cost of 0")
	check(not S.tradeFrame:IsShown() and rowOf("Buyer") and rowOf("Buyer").served and rowOf("Buyer").traded, "the line goes; the row of the player served is marked")
	S.Show("requests")
	check(has(saw(S.frame.rows[1].head:GetText()), "servizio fatto"), "«servizio fatto» on the row: " .. tostring(S.frame.rows[1].head:GetText()))
	check(S.completion == "money" and e.presumed == nil, "completion by the money seen to arrive (not verified on the client)")
	mock.player.money = gold0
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
	check(e.c == nil, "never bought: no historical cost")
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
	-- A trade with nothing enchanted, past the 10 minutes after Buyer's
	-- service: nothing, and that service as it was.
	mock.now = mock.now + S.AFTER + 1
	openTrade("Buyer")
	put(1, { id = DREAM, n = 8 })
	mock.trade.targetMoney = 100
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("UI_INFO_MESSAGE", 40, "Trade done (any text)")
	mock.fire("TRADE_CLOSED")
	check(#services() == 2 and services()[1].m == 5000 and services()[1].u == nil and services()[1].ti == nil, "no enchantment on the item not traded: no service, nothing attached")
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

-- --------------------------- a trade's evidence: the money, the message
-- Both accepts then the window closing count only with evidence: the
-- player's gold moved by what the window showed (PLAYER_MONEY, within
-- S.SETTLE seconds), or the game's message. With no money moved, the
-- service is logged as presumed, «da confermare», apart from the totals
-- until the player confirms it.

do
	reset()
	local T = ns.Terminal
	c.services, c.servicesRemoved = nil, nil
	S.sessions, S.unconfirmed = {}, 0
	local after = C_Timer.After
	-- The trade's wait is held; any other timer runs at once.
	local waiting, delay
	C_Timer.After = function(d, f)
		if d == S.SETTLE then waiting, delay = f, d else after(d, f) end
	end
	local function wait()
		local f = waiting
		waiting = nil
		if f then f() end
		return f ~= nil
	end
	local gold0 = mock.player.money
	local function money(n)
		mock.player.money = mock.player.money + n
		mock.fire("PLAYER_MONEY")
	end
	-- A trade with the enchant on the item, their money and the player's,
	-- both accepted.
	local function accepted(partner, theirs, mine)
		openTrade(partner)
		put(7, { id = BOOTS, n = 1, ench = "Enchant Boots - Greater Agility" })
		mock.trade.targetMoney, mock.trade.playerMoney = theirs or 0, mine or 0
		mock.fire("TRADE_MONEY_CHANGED")
		mock.fire("TRADE_ACCEPT_UPDATE", 1, 0)
		mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	end
	local function last() return services()[#services()] end

	-- 1. Money due, seen to arrive after the window closed: confirmed.
	accepted("Payer", 20000)
	mock.fire("TRADE_CLOSED")
	check(#services() == 0 and waiting and delay == 3, "the window closed with money due: it waits for it, 3 seconds")
	money(20000)
	local e = last()
	check(#services() == 1 and e.m == 20000 and e.presumed == nil and S.completion == "money", "the money arrived: a service, confirmed: " .. tostring(S.completion))
	wait()
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	check(#services() == 1 and e.presumed == nil, "the end of the wait and the game's message after add nothing")
	-- Money both ways: the net; the gold moved before the window closed:
	-- at once, no wait.
	accepted("Change", 25000, 5000)
	money(20000)
	mock.fire("TRADE_CLOSED")
	check(#services() == 2 and last().m == 20000 and last().presumed == nil and waiting == nil, "the net seen before the window closed: at once")
	-- The player paid: the gold went down by it.
	accepted("Refund", 0, 3000)
	mock.fire("TRADE_CLOSED")
	money(-3000)
	check(#services() == 3 and last().m == 0 and last().presumed == nil and S.completion == "money", "the money the other way: its drop")
	wait()

	-- 2. Money due that never arrives: nothing logged.
	accepted("Ghost", 15000)
	mock.fire("TRADE_CLOSED")
	check(wait() and #services() == 3 and S.unconfirmed == 1, "the money never came: not logged")
	check(has(S.Status(), "trades left out (money not seen) 1"), "the self-test's note counts it: " .. S.Status())
	-- Another amount is no evidence.
	accepted("Ghost", 15000)
	mock.fire("TRADE_CLOSED")
	money(1500)
	check(#services() == 3, "another amount: still waiting")
	wait()
	check(#services() == 3 and S.unconfirmed == 2, "and then nothing logged")

	-- 3. No money: no evidence. Logged as presumed once the wait is over,
	-- «da confermare», out of the totals; then confirmed from the menu.
	accepted("Mats")
	mock.fire("TRADE_CLOSED")
	money(0)
	check(#services() == 3, "no money moved: it waits for the game's word")
	wait()
	e = last()
	check(#services() == 4 and e.presumed == true and e.m == 0 and S.completion == "accepts", "then logged as presumed")
	local tot = S.ServiceTotals()
	check(tot.n == 3 and tot.m == 40000 and tot.p == 1 and tot.pm == 0, "out of the totals, counted apart: " .. tot.n .. " " .. tot.p)
	if T.frame then T.frame:Hide() end
	ns.Command("servizi")
	local p = T.panes.services
	T.Refresh()
	local b = p.log.rows[1]
	check(has(saw(b.left:GetText()), "da confermare") and has(saw(table.concat(b.tip, "\n")), "«Confermato»"), "marked in the list, said on hover: " .. tostring(b.left:GetText()))
	check(saw(p.summary.text:GetText()) == "Servizi: 3 questa settimana, 3 in tutto (+ 1 da confermare) · ricevuti 4g · mancia mediana " .. ns.Signed(S.TipMedian()),
		"the summary: the confirmed ones, the presumed apart: " .. tostring(p.summary.text:GetText()))
	check(has(saw(table.concat(p.summary.tip, "\n")), "Da confermare: 1 (ricevuti 0c)"), "and its tooltip")
	check(has(saw(table.concat(S.FunnelTip(), "\n")), "da confermare: 1"), "the footer's tooltip too")
	b.OnClick(b, "RightButton")
	check(saw(S.pickFrame.items[1].text:GetText()) == "Confermato" and saw(S.pickFrame.items[2].text:GetText()) == "I materiali erano del cliente"
		and saw(S.pickFrame.items[3].text:GetText()) == "Togli dal registro", "its menu: «Confermato» first")
	ns.SetLanguage("en")
	S.RefreshPick()
	check(saw(S.pickFrame.items[1].text:GetText()) == "Confirmed", "in English")
	T.Refresh()
	check(has(saw(p.log.rows[1].left:GetText()), "to confirm") and has(saw(p.summary.text:GetText()), "3 in all (+ 1 to confirm)"), "the list and the summary in English")
	ns.SetLanguage("it")
	mock.now = mock.now + 30
	S.pickFrame.items[1]:Click()
	check(not S.pickFrame:IsShown() and e.presumed == nil and e.u == mock.now, "«Confermato»: confirmed, `u` the time")
	tot = S.ServiceTotals()
	check(tot.n == 4 and tot.p == 0 and not has(p.summary.text:GetText(), "da confermare") and not has(p.log.rows[1].left:GetText(), "da confermare"), "now in the totals: " .. tostring(p.summary.text:GetText()))
	p.log.rows[1].OnClick(p.log.rows[1], "RightButton")
	check(saw(S.pickFrame.items[1].text:GetText()) == "I materiali erano del cliente", "no «Confermato» once confirmed")
	S.ClosePick()
	check(not S.ConfirmService(e), "and confirming it again does nothing")

	-- 4. The game's message: confirmed at once, money or not.
	accepted("Told")
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	mock.fire("TRADE_CLOSED")
	check(#services() == 5 and last().presumed == nil and S.completion == "message" and waiting == nil, "the message before the window closed: at once")
	accepted("Told")
	mock.fire("TRADE_CLOSED")
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	check(#services() == 6 and last().presumed == nil and S.completion == "message", "the message after it closed, before the wait ends: at once")
	wait()
	check(#services() == 6, "the end of the wait adds nothing")
	-- After the wait logged it as presumed: the message confirms it.
	accepted("Slow")
	mock.fire("TRADE_CLOSED")
	wait()
	e = last()
	check(#services() == 7 and e.presumed, "presumed after the wait")
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	check(e.presumed == nil and e.u == mock.now and #services() == 7, "then the game's message: confirmed")

	-- Another trade opened before the wait is over: the one waiting is
	-- settled first.
	accepted("Quick")
	mock.fire("TRADE_CLOSED")
	openTrade("Quick")
	check(#services() == 8 and last().presumed == true, "a new trade before the wait ends: the first one settled, presumed")
	mock.fire("TRADE_CLOSED")
	check(not wait() or #services() == 8, "its wait then does nothing")
	S.RemoveService(last())

	-- 5. A failure the game says after the window closed: nothing, with or
	-- without money due.
	GetGameMessageInfo = function(kind) return ({ [41] = "ERR_TRADE_TARGET_BAG_FULL" })[kind] end
	accepted("Full")
	mock.fire("TRADE_CLOSED")
	mock.fire("UI_ERROR_MESSAGE", 41, "Their bags are full.")
	wait()
	accepted("Full", 9000)
	mock.fire("TRADE_CLOSED")
	mock.fire("UI_ERROR_MESSAGE", 41, "Their bags are full.")
	wait()
	check(#services() == 7, "a late failure: not logged")
	-- Said even after the wait logged it as presumed: taken off the log.
	accepted("Full")
	mock.fire("TRADE_CLOSED")
	wait()
	e = last()
	check(#services() == 8 and e.presumed, "presumed after the wait")
	mock.fire("UI_ERROR_MESSAGE", 41, "Their bags are full.")
	check(#services() == 7 and last() ~= e, "then the game's failure: taken off the log")
	GetGameMessageInfo = nil

	-- 6. A payment after a presumed service: it went through.
	mock.now = mock.now + S.AFTER + 1
	accepted("Later")
	mock.fire("TRADE_CLOSED")
	wait()
	e = last()
	check(e.presumed == true, "the enchant without money: presumed")
	mock.now = mock.now + 60
	openTrade("Later")
	mock.trade.targetMoney = 7000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	mock.fire("TRADE_CLOSED")
	money(7000)
	check(#services() == 8 and e.m == 7000 and e.presumed == nil and e.u == mock.now, "the money after: on it, and confirmed")
	-- A payment before is no evidence of the enchant's trade.
	mock.now = mock.now + S.AFTER + 1
	openTrade("Early")
	mock.trade.targetMoney = 4000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	mock.fire("TRADE_CLOSED")
	money(4000)
	mock.now = mock.now + 60
	accepted("Early")
	mock.fire("TRADE_CLOSED")
	wait()
	e = last()
	check(#services() == 9 and e.m == 4000 and e.presumed == true, "the money before: on it, still to confirm")
	check(S.ServiceTotals().pm == 4000, "its money apart")

	-- 7. What the orders of the crafters' network hear (Orders.lua): each
	-- trade that went through, once, however late the game says so or if it
	-- never does; a failed one never.
	do
		local real, heard = ns.Orders.Traded, {}
		ns.Orders.Traded = function(who, snap) heard[#heard + 1] = { who = who, snap = snap } end
		local function gives(partner)
			openTrade(partner)
			put(1, { id = DREAM, n = 4 })
			mock.fire("TRADE_ACCEPT_UPDATE", 0, 1)
			mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
			mock.fire("TRADE_CLOSED")
		end
		bags[DREAM] = 10
		gives("Mats")
		wait()
		check(#heard == 0, "materials given, nothing to tell it by: not told to the orders")
		mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
		check(#heard == 1 and heard[1].snap.items[DREAM] == 4, "the game says so after the wait: told")
		mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
		check(#heard == 1, "once")
		gives("Mats")
		bags[DREAM] = 14
		wait()
		check(#heard == 2 and S.completion == "bags", "the game says nothing, the four are in the bags: told")
		mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
		check(#heard == 2, "and once")
		gives("Mats")
		bags[DREAM] = 15
		wait()
		check(#heard == 2, "another number of them came: nothing known")
		GetGameMessageInfo = function(kind) return ({ [41] = "ERR_TRADE_TARGET_BAG_FULL" })[kind] end
		gives("Mats")
		mock.fire("UI_ERROR_MESSAGE", 41, "Their bags are full.")
		wait()
		check(#heard == 2, "a trade that failed: not told")
		GetGameMessageInfo = nil
		ns.Orders.Traded = real
	end

	-- Saved: `presumed = true` on the entry, no name.
	local saved = mock.serialize("x", c.services)
	check(has(saved, '["presumed"] = true'), "the saved field")
	for _, word in ipairs({ "Payer", "Ghost", "Mats", "Told", "Slow", "Full", "Later", "Early" }) do
		check(not has(saved, word), "no partner's name saved: " .. word)
	end
	check(#mock.chatSent == 0, "nothing sent")
	T.Select("today")
	T.frame:Hide()
	C_Timer.After = after
	mock.player.money = gold0
	c.services, c.servicesRemoved = nil, nil
	S.sessions, S.unconfirmed = {}, 0
	reset()
end

-- ---------------------------------------------------------- in English

do
	reset()
	ns.SetLanguage("en")
	bags[DREAM] = 2
	trade("cerco incantamento stivali agilità +7", "Cliente")
	S.Show()
	local b = S.frame.rows[1]
	check(saw(b.head:GetText()) == "Cliente · |cff3cc48fEnchant Boots - Greater Agility|r · just now · Trade", "English head: " .. tostring(b.head:GetText()))
	check(saw(b.info:GetText()) == "|cfff0a04bmissing mats (1g 80s)|r · With your materials: tip as you like · With mine: at least 2g 40s + tip", "English materials and price: " .. tostring(b.info:GetText()))
	check(has(saw(table.concat(b.tip, "\n")), "Materials: missing: 6 Polvere di Sogno (1g 80s)"), "the missing materials in the tooltip")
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

-- ---------------------------------------------------------- the demand

local function demand() return AzerothCapitalDB.characters[ME].demand end
local resting = false
function IsResting() return resting end
local HOUR, WEEK = 3600, 604800
local function starts(t) return math.floor(t / HOUR) * HOUR, math.floor(t / WEEK) * WEEK end
local function keyCount(t)
	local n = 0
	for _ in pairs(t or {}) do n = n + 1 end
	return n
end

do
	reset()
	S.unknownSeen = {}
	-- A fresh hour, well inside its week.
	mock.now = math.floor(mock.now / WEEK) * WEEK + 2 * 86400 + 60
	local H, W = starts(mock.now)
	-- Not resting: listed, never counted.
	trade("LF +7 agi boots", "Outside")
	check(rowOf("Outside") and demand() == nil and S.counted.k == 0, "not resting: the request is listed, nothing is counted")
	resting = true
	local T0 = mock.now
	trade("LF +7 agi boots", "Buyer1")
	mock.now = T0 + 60
	trade("LF +7 agi boots!!", "Buyer1")
	local d = demand()
	check(d and d.v == 1 and d.h[H] and d.h[H].k[20023] == 1 and d.w[W] and d.w[W].k[20023] == 1, "resting: an ask for an enchant known, by its spell, in the hour and the week, once")
	-- Enchants not known: a spell link, words (implied slot, a rank not
	-- known), a recipe item by its slot and stat, or by the spell an
	-- account's character recorded.
	trade("LF |Hspell:20011|h[Enchant Bracer - Superior Stamina]|h", "Asker")
	trade("LF fiery weapon", "Fire1")
	trade("anyone fiery weapon?", "Fire2", { channel = 1, index = 1, base = "General" })
	trade("need +9 agi boots", "Nine")
	trade("|Hitem:16217::::|h[Formula: Enchant Shield - Greater Stamina]|h anyone?", "Formula2")
	trade("|cff1eff00|Hitem:16246::::::::60:::::|h[Formula: Enchant Bracer - Superior Stamina]|h|r pls", "Formula3")
	check(rowOf("Asker") == nil and rowOf("Fire1") == nil and rowOf("Nine") == nil and rowOf("Formula2") == nil, "no row for an enchant not known")
	-- A generic ask, then the same player's specific one: one ask, the specific.
	trade("LF enchanter", "Gen1")
	check(d.h[H].g == 1, "a generic ask counted")
	trade("LF +4 stats chest", "Gen1")
	check(d.h[H].g == 0 and d.w[W].g == 0 and d.h[H].k[20025] == 1, "the same player's specific ask takes its place")
	trade("LF enchanter", "Gen1")
	check(d.h[H].g == 0, "and a generic ask beside it adds nothing")
	trade("any enchanter?", "Gen2")
	trade("any enchanter??", "Gen2")
	-- Asks not read: a slot with no stat, enchanting named in a question, a
	-- whisper naming a slot.
	trade("LF enchanter for boots", "Un1")
	trade("enchanting anyone?", "Un2")
	mock.chat("CHAT_MSG_WHISPER", "hey, enchant my gloves pls", "Un3")
	check(rowOf("Un1") and rowOf("Un1").generic and rowOf("Un3") and rowOf("Un3").generic and rowOf("Un2") == nil, "listed as generic asks (a bare question is not)")
	-- Left out: a seller, the player's own, a remark.
	trade("WTS enchants: crusader, +7 agi boots, +5 stats chest", "Seller")
	trade("Enchanter LFW pst, your mats + tip", "Seller2")
	trade("LF enchanter", "Liraen")
	trade("LF enchanter", "Somealt", { guid = ME })
	trade("these boots have +7 agi", "Remark")
	local b = d.h[H]
	check(b.l == 0 and b.g == 1 and b.u == 3, "generic 1, not read 3: " .. b.g .. " " .. b.u)
	check(b.k[20023] == 1 and b.k[20025] == 1 and keyCount(b.k) == 2, "k: the enchants known, each ask once")
	check(b.x["spell:20011"] == 2 and b.x["weapon:fiery:0"] == 2 and b.x["boots:agi:9"] == 1 and b.x["shield:stam:0"] == 1 and keyCount(b.x) == 4,
		"x: by spell (a link, a recipe item recorded) or slot:stat:number: " .. mock.serialize("x", b.x))
	local wb = d.w[W]
	check(wb.g == b.g and wb.u == b.u and wb.k[20023] == 1 and wb.x["spell:20011"] == 2 and keyCount(wb.x) == 4, "the week has the same")
	check(S.AskKey({ slot = "twohand", stat = "agility", n = 15 }) == "2h:agi:15" and S.AskKey({ slot = "bracer", stat = "defense" }) == "bracer:def:0"
		and S.AskKey({ slot = "boots", stat = "agility", n = 5000 }) == "boots:agi:0" and S.AskKey({ slot = "helm", stat = "luck" }) == "other:0:0", "the keys' words")
	-- The same ask after five minutes counts again.
	mock.now = T0 + 60 + 301
	trade("LF +7 agi boots", "Buyer1")
	check(b.k[20023] == 2, "the same ask five minutes later counts again")
	-- The footer: the last hour's asks not known.
	local foot = S.UnknownText()
	check(saw(foot) == "Ultima ora: 6 richieste che non sai fare (Bracer Superior Stamina ×2, Infuocata ×2, Stivali: Agilità +9, …)", "the footer: " .. tostring(foot))
	S.Show("requests")
	check(S.frame.unknown:GetText() == foot and S.frame.unknown:IsShown(), "under the requests")
	ns.SetLanguage("en")
	check(saw(S.UnknownText()) == "Last hour: 6 requests you cannot do (Bracer Superior Stamina ×2, Fiery ×2, Boots: Agility +9, …)", "in English: " .. tostring(S.UnknownText()))
	ns.SetLanguage("it")
	check(S.UnknownText(mock.now + 3601) == nil, "an hour later: none")

	-- Listening: about a minute a tick, while resting with chat readable.
	S.lastTick = nil
	local L0 = S.listened
	check(S.ListenTick(mock.now) == 60, "a tick while resting: a minute")
	mock.now = mock.now + 60
	check(S.ListenTick(mock.now) == 60 and b.l == 120 and wb.l == 120, "two ticks: " .. b.l)
	resting = false
	mock.now = mock.now + 60
	check(S.ListenTick(mock.now) == 0, "not resting: nothing")
	resting = true
	mock.chatLockdown = true
	mock.now = mock.now + 60
	check(S.ListenTick(mock.now) == 0, "chat locked for addons: nothing")
	mock.chatLockdown = false
	restrictions[1] = true
	mock.now = mock.now + 60
	check(S.ListenTick(mock.now) == 0, "under an addon restriction: nothing")
	restrictions[1] = nil
	local profs, known = GetProfessions, c.recipes
	GetProfessions = function() return nil end
	c.recipes = {}
	mock.now = mock.now + 60
	check(S.ListenTick(mock.now) == 0, "a character without Enchanting: nothing")
	GetProfessions, c.recipes = profs, known
	mock.now = mock.now + 600
	check(S.ListenTick(mock.now) == 120, "a tick held up: two at most")
	-- Combat's own restriction does not stop it.
	restrictions[0] = true
	mock.now = mock.now + 60
	check(S.ListenTick(mock.now) == 60, "combat's restriction: still listening")
	restrictions[0] = nil
	check(b.l == 300 and wb.l == 300 and S.listened - L0 == 300, "listened: " .. b.l)

	-- The saved schema, key by key.
	local saved = demand()
	local top = {}
	for k in pairs(saved) do top[#top + 1] = tostring(k) end
	table.sort(top)
	check(table.concat(top, ",") == "h,v,w" and saved.v == 1, "demand = { v = 1, h, w }: " .. table.concat(top, ","))
	local shape, buckets = true, 0
	for _, set in ipairs({ { saved.h, HOUR }, { saved.w, WEEK } }) do
		for start, bk in pairs(set[1]) do
			buckets = buckets + 1
			if type(start) ~= "number" or start % set[2] ~= 0 then shape = false end
			local fields = {}
			for k in pairs(bk) do fields[#fields + 1] = tostring(k) end
			table.sort(fields)
			if table.concat(fields, ",") ~= "g,k,l,u,x" then shape = false end
			for _, f in ipairs({ "l", "g", "u" }) do
				if type(bk[f]) ~= "number" or bk[f] ~= math.floor(bk[f]) or bk[f] < 0 then shape = false end
			end
			for k, n in pairs(bk.k) do
				if type(k) ~= "number" or type(n) ~= "number" then shape = false end
			end
			for k, n in pairs(bk.x) do
				if type(k) ~= "string" or not (k:match("^spell:%d+$") or k:match("^%w+:%w+:%d+$")) or type(n) ~= "number" then shape = false end
			end
		end
	end
	check(shape and buckets == 2 and saved.h[H] and saved.w[W], "each bucket { l, g, u, k = { [spellID] = n }, x = { [key] = n } }, at an hour's and a week's start")
	-- Pruned at login: hours older than 30 days, weeks older than 400.
	local Hn, Wn = starts(mock.now)
	local function empty() return { l = 60, g = 0, u = 0, k = {}, x = {} } end
	saved.h[Hn - 31 * 86400], saved.h[Hn - 30 * 86400] = empty(), empty()
	saved.w[Wn - 58 * WEEK], saved.w[Wn - 57 * WEEK] = empty(), empty()
	S.OnLogin()
	check(saved.h[Hn - 31 * 86400] == nil and saved.h[Hn - 30 * 86400] ~= nil and saved.w[Wn - 58 * WEEK] == nil and saved.w[Wn - 57 * WEEK] ~= nil,
		"at login the hours older than 30 days and the weeks older than 400 go")
	-- And when writing, in a new hour.
	saved.h[Hn - 31 * 86400] = empty()
	mock.now = mock.now + HOUR
	trade("LF +5 agi boots", "Writer")
	local H2 = starts(mock.now)
	check(saved.h[Hn - 31 * 86400] == nil and saved.h[H2] and saved.h[H2].k[13935] == 1, "when writing in a new hour too")
	-- The caps: 60 keys a table, the rest under other:0:0.
	mock.now = mock.now + HOUR
	local H3 = starts(mock.now)
	for i = 1, 65 do S.Demand("x", "boots:agi:" .. i, 1, mock.now) end
	for i = 1, 61 do S.Demand("k", 900000 + i, 1, mock.now) end
	local bc = saved.h[H3]
	check(keyCount(bc.x) == 60 and bc.x["other:0:0"] == 7 and keyCount(bc.k) == 60 and bc.k[900061] == nil, "60 keys at most: " .. keyCount(bc.x) .. " " .. tostring(bc.x["other:0:0"]))
	check(keyCount(saved.w[W].x) <= 60 and keyCount(saved.w[W].k) <= 60 and saved.w[W].x["other:0:0"] > 0, "the week's too")
	saved.h[H3] = nil
	for k in pairs(saved.w[W].x) do if k:match("^boots:agi:%d+$") and k ~= "boots:agi:9" then saved.w[W].x[k] = nil end end
	saved.w[W].x["other:0:0"] = nil
	for k in pairs(saved.w[W].k) do if k > 900000 then saved.w[W].k[k] = nil end end
	-- A table of another version is left alone.
	AzerothCapitalDB.characters[ME].demand = { v = 2, z = true }
	trade("LF +3 agi boots", "Later")
	check(AzerothCapitalDB.characters[ME].demand.v == 2 and AzerothCapitalDB.characters[ME].demand.h == nil, "another version's table: untouched")
	AzerothCapitalDB.characters[ME].demand = saved
	-- No name, GUID or text, ever.
	local text = mock.serialize("demand", saved)
	for _, word in ipairs({ "Buyer1", "Asker", "Fire1", "Fire2", "Nine", "Formula", "Gen1", "Gen2", "Un1", "Un2", "Un3", "Writer", "Outside", "Later", "Player-",
		"LF", "enchanter", "anyone", "Superior", "Enchant", "agi boots", "fiery weapon", "Infuocata", "Stivali", "gloves" }) do
		check(not has(text, word), "no name, GUID or text in the demand: " .. word)
	end
	local all = mock.serialize("AzerothCapitalDB", AzerothCapitalDB)
	for _, word in ipairs({ "Buyer1", "Asker", "Fire1", "Nine", "Gen1", "Un3", "Writer", "Outside", "fiery weapon", "enchant my gloves", "any enchanter" }) do
		check(not has(all, word), "no other player's name or message in the saved variables: " .. word)
	end
	resting = false
	reset()
end

-- ------------------------------------------------- Forever's necklaces

do
	reset()
	S.unknownSeen = {}
	-- Forever's own slot: five enchants, learned at 210 from a vendor's
	-- formula. The names are the guides', to be confirmed on the client.
	local NECK = {
		[990501] = { "Enchant Necklace - Strength", { { VISION, 2 } }, "Permanently enchant a necklace to increase Strength by 5." },
		[990502] = { "Enchant Necklace - Agility", { { VISION, 2 } }, "Permanently enchant a necklace to increase Agility by 5." },
		[990503] = { "Enchant Necklace - Spell Power", { { VISION, 3 } },
			"Permanently enchant a necklace to increase damage and healing done by magical spells and effects by up to 6." },
		[990504] = { "Enchant Necklace - Healing Power", { { VISION, 3 } },
			"Permanently enchant a necklace to increase healing done by spells and effects by up to 11 and damage done by up to 4." },
		[990505] = { "Enchant Necklace - Deflection", { { SOUL, 4 } }, "Permanently enchant a necklace to increase Defense by 5." },
	}
	for spell, r in pairs(NECK) do
		AzerothCapitalDB.effects[spell] = { name = r[1], prof = "Enchanting", r = r[2] }
		mock.spellText[spell] = r[3]
		c.recipes[spell] = true
	end
	local function ask(text)
		local r = S.Read(text)
		return r.asks[1], r
	end
	local function match(text)
		local a = ask(text)
		local m = a and S.Match(a)
		return m and m.spell
	end
	-- The recipes, read from their names and descriptions.
	local sp, heal, deflect = S.Recipe(990503), S.Recipe(990504), S.Recipe(990505)
	check(sp.slot == "necklace" and sp.stat == "spellpower" and sp.bonus == 6 and heal.stat == "healing" and heal.bonus == 11 and deflect.stat == "deflection" and deflect.bonus == 5,
		"the necklace's recipes: slot and stat by their names")
	check(S.RankLabel(sp) == "base +6" and S.RankLabel(heal) == "base +11", "a stat of two words is no rank: " .. S.RankLabel(sp))
	-- The asks, in English and Italian.
	local a, r = ask("LF neck agi")
	check(a and a.slot == "necklace" and a.stat == "agility" and a.n == nil and r.lang == "en" and match("LF neck agi") == 990502, "LF neck agi: Enchant Necklace - Agility")
	a, r = ask("need sp neck")
	check(a and a.slot == "necklace" and a.stat == "spellpower" and match("need sp neck") == 990503, "need sp neck: Spell Power")
	a, r = ask("cerco collana per le cure")
	check(a and a.slot == "necklace" and a.stat == "healing" and r.lang == "it" and match("cerco collana per le cure") == 990504, "cerco collana per le cure: Healing Power")
	for _, text in ipairs({ "LF neck def", "LF neck deflection", "need deflect amulet", "LF +5 def neck", "cerco collana difesa", "cerco deviazione sulla collana" }) do
		check(match(text) == 990505, "Deflection: " .. text)
	end
	check(S.Match({ slot = "bracer", stat = "defense" }) == nil and S.Match({ slot = "necklace", stat = "defense", n = 7 }) == nil, "Defense only on the necklace, and only its rank")
	-- A stat of two words, with its number on either side.
	a = ask("LF +6 spell power neck")
	check(a and a.stat == "spellpower" and a.n == 6 and a.slot == "necklace" and match("LF +6 spell power neck") == 990503, "+6 spell power neck")
	a = ask("cerco collana potere magico +6")
	check(a and a.stat == "spellpower" and a.n == 6 and match("cerco collana potere magico +6") == 990503, "collana potere magico +6")
	check(match("need healing power necklace") == 990504 and match("LF spell dmg amulet") == 990503 and match("serve ciondolo potere curativo") == 990504
		and match("LF necklace strength") == 990501 and match("cerco collanina agilità +5") == 990502, "every word of the slot and the stats")
	check(ask("LF +7 agi boots").slot == "boots" and #S.Read("need heal for SM").asks == 0, "the other slots as before; a stat alone is no ask")
	-- «heal» and «sp» are group chat's words too: beside another slot they
	-- ask only with a word of enchanting or in a whisper.
	check(#S.Read("need heal, back in 5").asks == 0 and #S.Read("LF sp for ZG, need chest run").asks == 0, "need heal, back in 5: no ask")
	a = ask("LF enchanter: healing gloves")
	check(a and a.slot == "gloves" and a.stat == "healing" and #S.Read("heal gloves?", true).asks == 1
		and S.Read("need healing power gloves").asks[1].stat == "healing", "heal with a word of enchanting, in a whisper, or the long word")
	-- Through chat: a row.
	trade("LF neck agi", "Collier")
	trade("need sp neck", "Collier2")
	trade("cerco collana per le cure", "Collier3")
	trade("neck def pls", "Collier4")
	check(rowOf("Collier").spell == 990502 and rowOf("Collier2").spell == 990503 and rowOf("Collier3").spell == 990504 and rowOf("Collier4").spell == 990505, "the rows")
	-- The panel's words and the demand's keys.
	check(saw(S.AskLabel({ slot = "necklace", stat = "agility", n = 5 })) == "Collana: Agilità +5" and saw(S.AskLabel({ slot = "necklace", stat = "spellpower" })) == "Collana: Potere magico",
		"the panel's words: " .. S.AskLabel({ slot = "necklace", stat = "agility", n = 5 }))
	ns.SetLanguage("en")
	check(saw(S.AskLabel({ slot = "necklace", stat = "agility", n = 5 })) == "Necklace: Agility +5" and saw(S.AskLabel({ slot = "necklace", stat = "deflection" })) == "Necklace: Deflection",
		"in English: " .. S.AskLabel({ slot = "necklace", stat = "agility", n = 5 }))
	ns.SetLanguage("it")
	check(S.AskKey({ slot = "necklace", stat = "agility", n = 5 }) == "necklace:agi:5" and S.AskKey({ slot = "necklace", stat = "spellpower" }) == "necklace:sp:0"
		and S.AskKey({ slot = "necklace", stat = "healing" }) == "necklace:heal:0" and S.AskKey({ slot = "necklace", stat = "deflection", n = 5 }) == "necklace:deflect:5", "the keys")
	local back = S.KeyAsk("necklace:heal:11")
	check(back and back.slot == "necklace" and back.stat == "healing" and back.n == 11 and S.KeyAsk("necklace:deflect:0").stat == "deflection" and S.KeyAsk("neck:agi:5") == nil,
		"and read back")
	-- A necklace ask not known: in the demand as necklace:<stat>:<n>.
	reset()
	resting = true
	local H, W = starts(mock.now)
	c.recipes[990503], c.recipes[990505] = nil, nil
	trade("need +9 agi neck", "NeckNine")
	trade("LF sp neck", "NeckSp")
	trade("LF neck deflection", "NeckDef")
	trade("cerco collana difesa +5", "NeckDifesa")
	local d = demand()
	check(rowOf("NeckNine") == nil and rowOf("NeckSp") == nil and rowOf("NeckDef") == nil, "no row for a necklace enchant not known")
	check(d.h[H].x["necklace:agi:9"] == 1 and d.h[H].x["necklace:sp:0"] == 1 and d.h[H].x["necklace:deflect:0"] == 1 and d.h[H].x["necklace:def:5"] == 1
		and d.w[W].x["necklace:sp:0"] ~= nil, "x[\"necklace:<stat>:<n>\"]: " .. mock.serialize("x", d.h[H].x))
	check(has(saw(S.UnknownText()), "Collana: Agilità +9") and has(S.UnknownText(), "Collana: Potere magico"), "the footer: " .. tostring(S.UnknownText()))
	c.recipes[990503], c.recipes[990505] = true, true
	resting = false
	-- An advert: «neck def» offers Deflection.
	S.sellers = {}
	trade("WTS enchants: neck def, +5 agi neck, sp neck, your mats", "NeckSeller")
	local entry = {}
	for _, e in ipairs(S.Catalogue()) do
		if e.spell and NECK[e.spell] then entry[e.spell] = e end
	end
	check(#S.SellersFor(entry[990505]) == 1 and #S.SellersFor(entry[990502]) == 1 and #S.SellersFor(entry[990503]) == 1 and #S.SellersFor(entry[990501]) == 0
		and #S.SellersFor(entry[990504]) == 0, "who offers each necklace enchant")
	S.sellers = {}
	-- The buyer's tab: the necklace's slot, between gloves and weapon.
	S.Show("buyer")
	local w = S.frame.buyer
	local v = S.BuyerView()
	check(table.concat(v.slots, ",") == "boots,bracer,chest,necklace,weapon", "the slots with an enchant: " .. table.concat(v.slots, ","))
	check(saw(w.slots[4]:GetText()) == "Collana" and w.slots[4]:IsShown() and saw(w.slots[5]:GetText()) == "Arma", "a button for the necklace")
	w.slots[4]:Click()
	local names = {}
	for i = 1, 5 do names[i] = w.list[i]:IsShown() and w.list[i].text:GetText():gsub("|c.*$", "") or "-" end
	check(table.concat(names, " / ") == "Enchant Necklace - Agility / Enchant Necklace - Deflection / Enchant Necklace - Strength / Enchant Necklace - Healing Power / "
		.. "Enchant Necklace - Spell Power" and not w.list[6]:IsShown(), "its enchants: " .. table.concat(names, " / "))
	check(saw(w.name:GetText()) == "Enchant Necklace - Agility" and has(saw(w.mats:GetText()), "2 Polvere di Visione"), "the first picked, its materials")
	ns.SetLanguage("en")
	S.Refresh()
	check(saw(w.slots[4]:GetText()) == "Necklace", "in English")
	ns.SetLanguage("it")
	S.Show("buyer")
	S.mode = nil
	-- The necklaces go: the other blocks know the fixtures above.
	for spell in pairs(NECK) do
		AzerothCapitalDB.effects[spell] = nil
		mock.spellText[spell] = nil
		c.recipes[spell] = nil
	end
	S.buyer.slot, S.buyer.key, S.buyer.offset = nil, nil, 0
	reset()
end

-- ------------------------------------------- reply prepared, a choice

do
	reset()
	trade("LF +7 agi boots", "Answer-Realm")
	S.Show("requests")
	local f = S.frame
	check(not has(f.rows[1].head:GetText(), "risposta"), "no reply yet")
	local n0 = S.funnel.p
	mock.chatOpened = {}
	f.rows[1].reply:Click()
	check(rowOf("Answer").prepared and not rowOf("Answer").sent and has(saw(f.rows[1].head:GetText()), "Answer · ") and has(f.rows[1].head:GetText(), "· |cff3cc48frisposta preparata|r")
		and S.funnel.p == n0 + 1, "Reply marks the row «risposta preparata», never sent: " .. tostring(f.rows[1].head:GetText()))
	check(has(saw(table.concat(f.rows[1].tip, "\n")), "Risposta preparata: è nella chat, la mandi tu con Invio."), "and its tooltip says it")
	f.rows[1].reply:Click()
	check(S.funnel.p == n0 + 1 and S.funnel.s == 0 and #mock.chatOpened == 2, "a second click writes it again, counted once")
	-- No number, several ranks known: the choice, not a guess.
	trade("cerco agilità per gli stivali", "Ambi")
	local row = rowOf("Ambi")
	check(row and row.spell == 20023 and row.alts and #row.alts == 4, "no number, four ranks: all of them, the highest picked")
	S.Refresh()
	check(has(saw(f.rows[1].head:GetText()), "Stivali: Agilità (minor +1, lesser +3, base +5 o greater +7?)"), "the row says the choice: " .. tostring(f.rows[1].head:GetText()))
	check(has(table.concat(f.rows[1].tip, "\n"), "Più gradi possibili"), "and its tooltip")
	check(saw(S.ReplyText(row)) == "Ciao! Posso farti Enchant Boots - Greater Agility (o un grado più basso: dimmi quale). Con i tuoi materiali: mancia libera. Con i miei: almeno 2g 40s + mancia. Aprimi lo scambio quando vuoi.",
		"the reply names the highest and says so: " .. S.ReplyText(row))
	check(saw(S.ReplyText(row, "en")):sub(1, 72) == "Hi! I can do Enchant Boots - Greater Agility (or a lower rank: tell me w", "in English: " .. S.ReplyText(row, "en"))
	trade("mi serve tempra sui bracciali", "Bracers")
	check(saw(S.AltText(rowOf("Bracers").alts)) == "Bracciali: Tempra (lesser +3 o base +5?)", "a rank with no word of its own: " .. S.AltText(rowOf("Bracers").alts))
	ns.SetLanguage("en")
	check(saw(S.AltText(row.alts)) == "Boots: Agility (minor +1, lesser +3, base +5 or greater +7?)", "in English: " .. S.AltText(row.alts))
	ns.SetLanguage("it")
	trade("LF +5 agi boots", "Five")
	check(rowOf("Five").spell == 13935 and rowOf("Five").alts == nil, "a number picks one: no choice")
	trade("LF crusader", "Crusader")
	check(rowOf("Crusader").alts == nil, "one rank known: no choice")
	check(#mock.chatSent == 0, "nothing sent")
	reset()
end

-- --------------------------------------------- chat text is a stranger's

do
	reset()
	S.unknownSeen = {}
	local evil = "LF |TInterface\\Icons\\INV_Misc_Bag_08:64|t enchanter |cffff0000+7 agi boots|r |Hgarrmission:1|h[click me]|h |Kq123|k |A:raceicon:16:16|a ||T x"
	trade(evil, "Evil")
	local row = rowOf("Evil")
	check(row and row.spell == 20023 and not has(row.text, "|"), "a crafted message: read, kept without any escape sequence: " .. tostring(row and row.text))
	S.Show("requests")
	local b = S.frame.rows[1]
	local shownText = table.concat({ b.head:GetText(), b.info:GetText() }, "\n")
	for _, code in ipairs({ "|T", "|t", "|H", "|h", "|K", "|A", "|a", "|cffff0000" }) do
		check(not has(shownText, code), "no " .. code .. " in the row")
	end
	for _, l in ipairs(b.tip) do
		check(not has(l, "|"), "nor in its tooltip: " .. l)
	end
	-- A link's name with a picture in it, for an enchant not known.
	trade("LF |Hspell:99999|h[|TInterface\\evil:0|t Evil Enchant]|h", "Evil2")
	check(S.UnknownText() and not has(S.UnknownText(), "|") and has(S.UnknownText(), "(Evil Enchant)"), "the footer: plain text: " .. tostring(S.UnknownText()))
	-- The trade line: the request as plain text.
	openTrade("Evil")
	check(S.tradeFrame:IsShown() and not has(S.tradeFrame.text:GetText(), "|T") and not has(S.tradeFrame.text:GetText(), "|H"), "the trade line: " .. tostring(S.tradeFrame.text:GetText()))
	mock.fire("TRADE_CLOSED")
	-- Past the bytes read: not read.
	trade(string.rep("a", 600) .. " LF enchanter", "Long")
	check(rowOf("Long") == nil, "an ask past the first 512 bytes is not read")
	check(#S.Readable(string.rep("é", 400)) <= 255, "a text shown is cut")
	-- "%" is text, never a format.
	trade("LF +7 agi boots %s %d %% %n", "Percent")
	check(rowOf("Percent") and rowOf("Percent").text == "LF +7 agi boots %s %d %% %n", "a % is kept as text: " .. tostring(rowOf("Percent") and rowOf("Percent").text))
	S.Refresh()
	openTrade("Percent")
	check(has(S.tradeFrame.text:GetText(), "«LF +7 agi boots %s %d %% %n»"), "and shown as it is")
	mock.fire("TRADE_CLOSED")
	local src = assert(io.open("../AzerothCapital/Services.lua")):read("*a")
	check(not src:find("loadstring", 1, true) and not src:find("RunScript", 1, true) and not src:find("SendChatMessage", 1, true), "Services.lua never runs a text and never sends one")
	check(#(AzerothCapitalDB.errors or {}) == 0, "no error")
	reset()
end

-- ------------------------------------------ the trade line's warning

do
	reset()
	bags[DREAM], bank[DREAM] = 0, nil
	trade("LF +7 agi boots", "Payer")
	openTrade("Payer")
	put(1, { id = DREAM, n = 2 })
	check(not has(S.tradeFrame.text:GetText(), "Attenzione"), "no money and no accept yet: no warning")
	mock.trade.targetMoney = 12000
	mock.fire("TRADE_MONEY_CHANGED")
	local line = S.tradeFrame.text:GetText()
	check(has(saw(line), "Attenzione: ti offre 1g 20s, i tuoi materiali valgono 1g 80s"), "less than the player's own materials: said: " .. tostring(line))
	ns.SetLanguage("en")
	check(has(saw(S.TradeText()), "Careful: they offer 1g 20s, your materials are worth 1g 80s"), "in English: " .. S.TradeText())
	ns.SetLanguage("it")
	mock.trade.targetMoney = 0
	mock.fire("TRADE_MONEY_CHANGED")
	check(not has(S.tradeFrame.text:GetText(), "Attenzione"), "the money taken back: nothing")
	mock.fire("TRADE_ACCEPT_UPDATE", 0, 1)
	check(has(saw(S.tradeFrame.text:GetText()), "Attenzione: ti offre 0c, i tuoi materiali valgono 1g 80s"), "they accept with nothing: said")
	mock.trade.targetMoney = 18000
	mock.fire("TRADE_MONEY_CHANGED")
	check(not has(S.tradeFrame.text:GetText(), "Attenzione"), "enough money: nothing")
	mock.trade.targetMoney = 5000
	put(2, { id = DREAM, n = 6 })
	check(not has(S.tradeFrame.text:GetText(), "Attenzione") and has(S.tradeFrame.text:GetText(), "tutti ricevuti"), "all the materials theirs: nothing to cover")
	mock.fire("TRADE_ACCEPT_UPDATE", 0, 0)
	mock.fire("TRADE_CLOSED")
	mock.fire("UI_INFO_MESSAGE", 0, "Trade cancelled.")
	check(#services() == 0, "it never stops nor logs a trade by itself")
	bags[DREAM] = 10
	reset()
end

-- ------------------------------------------------- «Cerco un incantamento»

do
	reset()
	S.mode = nil
	AzerothCapitalAppData = { prices = {}, recipes = {
		[16217] = { o = 0, n = "Enchant Shield - Greater Stamina", f = "enchanting", k = 265 },
		[11111] = { o = 0, n = "Enchant Boots - Greater Agility", f = "enchanting" },
		[6218] = { o = 6218, n = "Runed Copper Rod", f = "enchanting" },
		[2222] = { o = 0, n = "Elixir of Something", f = "alchemy" },
	} }
	local cat = S.Catalogue()
	local names = {}
	for i, e in ipairs(cat) do names[i] = e.name end
	check(table.concat(names, " / ") == "Enchant Boots - Greater Agility / Enchant Boots - Agility / Enchant Boots - Lesser Agility / Enchant Boots - Minor Agility / "
		.. "Enchant Boots - Greater Stamina / Enchant Bracer - Superior Stamina / Enchant Bracer - Stamina / Enchant Bracer - Lesser Stamina / Enchant Chest - Greater Stats / "
		.. "Enchant Weapon - Crusader / Enchant Shield - Greater Stamina", "the list: the recorded enchants by slot, the highest first, then the app's: " .. table.concat(names, " / "))
	check(cat[1].known and not cat[6].known and cat[11].app and cat[11].slot == "shield", "known by this character, recorded only, from the app")
	-- A character without Enchanting: the panel opens on this tab.
	local profs, known = GetProfessions, c.recipes
	GetProfessions = function() return nil end
	c.recipes = {}
	check(S.Mode() == "buyer", "without Enchanting: the buyer's tab")
	mock.printed = {}
	ns.Command("ench")
	local f = S.frame
	check(f:IsShown() and not f.tabs.buyer:IsEnabled() and f.tabs.requests:IsEnabled() and not f.rows[1]:IsShown() and not f.ad:IsShown(), "/ac ench opens it on «Cerco un incantamento»")
	check(has(saw(mock.printed[#mock.printed]), "Cerco un incantamento"), "and says so: " .. tostring(mock.printed[#mock.printed]))
	local w = f.buyer
	check(w.slots[1]:GetText() == "Stivali" and not w.slots[1]:IsEnabled() and w.slots[2]:GetText() == "Bracciali" and w.slots[3]:GetText() == "Petto"
		and w.slots[4]:GetText() == "Arma" and w.slots[5]:GetText() == "Scudo" and w.slots[5]:IsShown() and not w.slots[6]:IsShown(), "a button for each slot with an enchant")
	-- Ten in a row, in the small font (the game's normal one cuts
	-- «Bracciali»): kept through a change of style either way.
	local function fonts(b)
		local out = {}
		for _, k in ipairs({ "Normal", "Highlight", "Disabled" }) do
			local o = rawget(b, "font" .. k)
			out[#out + 1] = o and (o.from or o) or false
		end
		return out
	end
	local slot = w.slots[2]
	local f0 = fonts(slot)
	check(f0[1] == GameFontNormalSmall and f0[2] == GameFontNormalSmall and f0[3] == GameFontNormalSmall, "the slot buttons in the small font, in the style's colours")
	ns.Theme.Set("classic")
	check(rawget(slot, "fontNormal") == GameFontNormalSmall and rawget(slot, "fontHighlight") == GameFontHighlightSmall and rawget(slot, "fontDisabled") == GameFontDisableSmall, "Classic: the small fonts, not the template's")
	ns.Theme.Set("obsidian")
	local f1 = fonts(slot)
	check(f1[1] == GameFontNormalSmall and f1[2] == GameFontNormalSmall and f1[3] == GameFontNormalSmall and rawget(slot, "fontNormal") ~= GameFontNormalSmall,
		"Obsidian again: its own small font, recoloured, never the big one")
	check(fonts(f.tabs.buyer)[1] == GameFontNormal, "a button of the game's template keeps its own size")
	check(saw(w.list[1].text:GetText()) == "Enchant Boots - Greater Agility" and w.list[5].text:GetText() == "Enchant Boots - Greater Stamina" and not w.list[6]:IsShown(),
		"the slot's enchants: " .. tostring(w.list[1].text:GetText()))
	check(w.list[1].cost:GetText() == "2g 40s" and w.list[1].sel:IsShown() and not w.list[2].sel:IsShown(), "each with its materials' value; the first picked")
	bags[DREAM] = 3
	S.Refresh()
	check(saw(w.name:GetText()) == "Enchant Boots - Greater Agility", "the enchant picked")
	check(saw(w.mats:GetText()) == "Materiali: 8 Polvere di Sogno (ne hai 3) · valore 2g 40s", "its materials at today's prices: " .. tostring(w.mats:GetText()))
	check(has(saw(w.have:GetText()), "mancano: 5 Polvere di Sogno (1g 50s)"), "what is missing: " .. tostring(w.have:GetText()))
	check(saw(w.tip:GetText()) == "Con i tuoi materiali: mancia", "with your materials, a tip: " .. tostring(w.tip:GetText()))
	check(saw(w.theirs:GetText()) == "Con i materiali dell'incantatore: almeno 2g 40s + mancia", "with the enchanter's: " .. tostring(w.theirs:GetText()))
	check(saw(w.request:GetText()) == "Richiesta: «LF enchanter: Enchant Boots - Greater Agility, can pay mats + tip»", "the request: " .. tostring(w.request:GetText()))
	-- «Prepara richiesta»: on the Trade channel, in the chat box, never sent.
	mock.chatOpened = {}
	w.prep:Click()
	check(mock.chatOpened[1] and saw(mock.chatOpened[1].text) == "/2 LF enchanter: Enchant Boots - Greater Agility, can pay mats + tip", "written for Trade: " .. tostring(mock.chatOpened[1] and mock.chatOpened[1].text))
	bags[DREAM] = 8
	S.Refresh()
	check(has(saw(w.have:GetText()), "Hai tutti i materiali"), "all held: " .. tostring(w.have:GetText()))
	w.prep:Click()
	check(mock.chatOpened[2].text == "/2 LF enchanter: Enchant Boots - Greater Agility, I have the mats, tip", "with the materials: " .. mock.chatOpened[2].text)
	local locale = GetLocale
	GetLocale = function() return "enUS" end
	w.prep:Click()
	check(saw(mock.chatOpened[3].text) == "/2 LF enchanter: Enchant Boots - Greater Agility, I have the mats, tip", "an English client: in English: " .. mock.chatOpened[3].text)
	GetLocale = locale
	check(#mock.chatSent == 0, "nothing sent")
	-- The player's own services: their median tip.
	c.services = { { t = 5000 }, { t = 6000 }, { t = 3000 } }
	S.Refresh()
	check(saw(w.tip:GetText()) == "Con i tuoi materiali: mancia (di solito 50s)", "with services of your own: " .. tostring(w.tip:GetText()))
	c.services = nil
	-- Another slot, another enchant.
	w.slots[2]:Click()
	check(w.list[1].text:GetText() == "Enchant Bracer - Superior Stamina" and w.name:GetText() == "Enchant Bracer - Superior Stamina" and has(w.mats:GetText(), "15 Polvere Illusoria (ne hai 0) · valore 7g 50s"),
		"the bracers, an enchant recorded but not learned: " .. tostring(w.mats:GetText()))
	w.list[2]:Click()
	check(w.name:GetText() == "Enchant Bracer - Stamina" and w.list[2].sel:IsShown(), "a click picks another")
	-- Where to find the materials: the first missing, as the addon's item
	-- views do (the house closed: its name to copy).
	check(has(table.concat(S.WhereLines(S.BuyerView().sel), "\n"), "6 Polvere d'Anima: ne hai 0"), "its tooltip lists them")
	local ahShown = AuctionHouseFrame and AuctionHouseFrame:IsShown()
	if AuctionHouseFrame then AuctionHouseFrame:Hide() end
	w.where:Click()
	if ahShown then AuctionHouseFrame:Show() end
	check(ns.Items.Box() and ns.Items.Box():IsShown() and AzerothCapitalCopyEdit:GetText() == "Polvere d'Anima", "the first missing material's name to copy")
	ns.Items.Box():Hide()
	-- The app's enchant: no materials known.
	w.slots[5]:Click()
	check(w.name:GetText() == "Enchant Shield - Greater Stamina" and has(saw(w.mats:GetText()), "Materiali non noti") and not w.where:IsShown()
		and w.request:GetText() == "Richiesta: «LF enchanter: Enchant Shield - Greater Stamina, tip»", "an enchant from the app: " .. tostring(w.request:GetText()))
	-- The tabs.
	f.tabs.requests:Click()
	check(S.Mode() == "requests" and not w.slots[1]:IsShown() and not w.name:IsShown() and f.rows[1]:IsShown() and f.ad:IsShown(), "the requests' tab")
	ns.Command("ench buy")
	check(S.Mode() == "buyer" and f:IsShown() and w.slots[1]:IsShown() and not f.rows[1]:IsShown(), "/ac ench buy: the buyer's tab")
	ns.Command("ench cerco")
	check(not f:IsShown(), "and again closes it")
	GetProfessions, c.recipes = profs, known
	-- For an enchanter, the enchants known are marked.
	S.Show("buyer")
	w.slots[1]:Click()
	check(has(saw(w.list[1].text:GetText()), " · la sai fare"), "an enchant you know: " .. tostring(w.list[1].text:GetText()))
	ns.SetLanguage("en")
	S.Refresh()
	check(saw(w.tip:GetText()) == "With your materials: a tip" and saw(w.theirs:GetText()) == "With the enchanter's materials: at least 2g 40s + tip" and w.slots[1]:GetText() == "Boots", "in English")
	ns.SetLanguage("it")
	-- Nothing recorded: said.
	local effects = AzerothCapitalDB.effects
	AzerothCapitalDB.effects = {}
	AzerothCapitalAppData = nil
	S.Refresh()
	check(has(saw(f.sub:GetText()), "Nessun incantamento registrato") and not w.slots[1]:IsShown() and not w.prep:IsShown() and not w.list[1]:IsShown(), "no enchant known anywhere: said")
	AzerothCapitalDB.effects = effects
	S.mode = nil
	check(#mock.chatSent == 0, "nothing ever sent")
	reset()
end

-- ------------------------------------- Shift-click: the client's way

do
	local I = ns.Items
	IsShiftKeyDown = function() return true end
	mock.chatActive = true
	mock.chatInserted = {}
	check(I.InsertLinkFunction() == ChatFrameUtil.InsertLink and I.Click(DUST, nil, "LeftButton") and mock.chatInserted[1] == "|Hitem:" .. DUST .. "|h",
		"Shift-click: the link through ChatFrameUtil.InsertLink")
	mock.chatActive = nil
	check(I.Click(DUST, nil, "LeftButton") and I.Box():IsShown() and AzerothCapitalCopyEdit:GetText() == "Polvere Strana", "no chat box open: the name to copy")
	I.Box():Hide()
	local insert = ChatFrameUtil.InsertLink
	ChatFrameUtil.InsertLink = nil
	local got
	ChatEdit_InsertLink = function(link) got = link return true end
	check(I.InsertLinkFunction() == ChatEdit_InsertLink and I.Click(DUST, nil, "LeftButton") and got == "|Hitem:" .. DUST .. "|h", "the old global only without it")
	ChatEdit_InsertLink = nil
	check(I.InsertLinkFunction() == nil and I.Click(DUST, nil, "LeftButton") and I.Box():IsShown(), "neither: the name to copy")
	I.Box():Hide()
	ChatFrameUtil.InsertLink = function() error("broken") end
	check(I.Click(DUST, nil, "LeftButton") and I.Box():IsShown(), "a broken one: the name to copy, no error")
	I.Box():Hide()
	ChatFrameUtil.InsertLink = insert
	IsShiftKeyDown = function() return false end
end

-- ------------------------------------------------ the self-test's note

do
	local note = saw(S.Status())
	check(has(note, "listening 5 min (resting, chat readable)"), "the minutes listened: " .. note)
	check(has(note, "asks counted: known 4, unknown 10, generic 1, unread 3"), "the asks counted: " .. note)
	check(has(note, "channels seen: 1=General, 2=Trade, 26=LookingForGroup"), "the channels by zone id: " .. note)
	local f = S.funnel
	local path = saw(S.PathStatus())
	check(path == string.format("enchanting path: %d requests, %d replies prepared, %d sent (whispers sent seen 0), %d trades, %d services; sellers seen 0 (memory only); fees set 0; alert shown by errors",
		f.n, f.p, f.s, f.o, f.c) and f.p >= 3 and f.n > 50, "the second note, the path of the requests: " .. path)
	ns.Selftest(true)
	local both = table.concat(AzerothCapitalDB.selftest.notes, "\n")
	check(has(both, "enchanting requests: ") and has(both, "enchanting path: "), "both in the self-test's notes")
	check(has(note, "trade messages seen: ERR_TRADE_COMPLETE, ERR_TRADE_TARGET_BAG_FULL"), "the trade's message names")
end

-- ------------------------------------------- the request's path, counted

-- The game says the player sent a whisper (CHAT_MSG_WHISPER_INFORM: the
-- text, then whom to).
local function whisperSent(to, text)
	mock.fire("CHAT_MSG_WHISPER_INFORM", text or "ciao", to, "Common", "", to, "", 0, 0, "", 7, 1, "Player-1403-" .. tostring(to))
end
local function headOf(name)
	S.Refresh()
	for _, b in ipairs(S.frame.rows) do
		local r = rawget(b, "row")
		if r and r.name == name then return saw(b.head:GetText()) end
	end
end

do
	reset()
	resting = true
	S.funnel = { n = 0, p = 0, s = 0, o = 0, c = 0 }
	-- A fresh hour.
	mock.now = math.floor(mock.now / HOUR) * HOUR + HOUR + 30
	local H, W = starts(mock.now)
	trade("LF +7 agi boots", "Path-Realm")
	trade("LF crusader", "Other")
	local row = rowOf("Path")
	check(row and row.ask and row.ask.h == H and row.ask.w == W, "a counted ask: its row knows the hour and the week it was counted in")
	check(saw(S.FunnelText()) == "Questa sessione: 2 richieste > 0 risposte inviate > 0 scambi > 0 servizi", "the funnel: " .. tostring(S.FunnelText()))
	local d = demand()
	-- Prepared: Reply writes it in the chat box; the Enter is the player's.
	S.Show("requests")
	S.Reply(row)
	check(row.prepared and not row.sent and d.h[H].p == 1 and d.w[W].p == 1 and d.h[H].s == nil, "Reply: «risposta preparata», p counted, never s")
	check(has(headOf("Path"), "risposta preparata"), "said on the row")
	-- A whisper to someone else marks nothing.
	whisperSent("Stranger-Realm", "hello there")
	check(not row.sent and d.h[H].s == nil and S.funnel.s == 0, "a whisper to someone else marks nothing")
	-- The whisper to them (with their realm): sent.
	whisperSent("Path-Realm")
	check(row.sent and d.h[H].s == 1 and d.w[W].s == 1 and S.funnel.s == 1, "the game says it was sent: «risposta inviata», s counted")
	check(has(headOf("Path"), "risposta inviata") and not has(headOf("Path"), "preparata"), "the row says the furthest step: " .. tostring(headOf("Path")))
	-- Without the realm, again: the same row, once.
	whisperSent("Path")
	check(d.h[H].s == 1 and S.funnel.s == 1, "a second whisper: once per row")
	-- A whisper written by hand, without Reply: sent, never prepared.
	whisperSent("Other-OtherRealm")
	check(rowOf("Other").sent and not rowOf("Other").prepared and d.h[H].p == 1 and d.h[H].s == 2, "sent by hand: s, and no p")
	-- Under the game's chat lockdown, or a name it keeps secret: nothing.
	trade("LF +4 stats chest", "Third")
	mock.chatLockdown = true
	whisperSent("Third")
	mock.chatLockdown = false
	issecretvalue = function(v) return v == "Third" end
	whisperSent("Third")
	issecretvalue = nil
	check(not rowOf("Third").sent and d.h[H].s == 2, "chat locked, or a secret name: nothing marked")
	-- A trade opened with them: «scambio aperto», once.
	openTrade("Path")
	check(row.traded and d.h[H].o == 1 and d.w[W].o == 1 and S.funnel.o == 1, "a trade opened with a requester: o counted")
	check(has(headOf("Path"), "scambio aperto"), "said on the row")
	mock.fire("TRADE_CLOSED")
	openTrade("Path")
	check(d.h[H].o == 1 and S.funnel.o == 1, "a second trade: once per row")
	-- The service done.
	put(7, { id = BOOTS, n = 1, ench = "Enchant Boots - Greater Agility" })
	mock.trade.targetMoney = 30000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	mock.fire("TRADE_CLOSED")
	check(row.served and d.h[H].c == 1 and d.w[W].c == 1 and S.funnel.c == 1, "a service done for a requester: c counted")
	check(has(headOf("Path"), "servizio fatto") and rowOf("Path") == row, "the row stays, «servizio fatto»")
	-- A trade with a player who asked nothing marks nothing.
	openTrade("Nobody2")
	mock.fire("TRADE_CLOSED")
	check(S.funnel.o == 1 and d.h[H].o == 1, "a trade with someone who asked nothing: nothing")
	check(saw(S.FunnelText()) == "Questa sessione: 3 richieste > 2 risposte inviate > 1 scambio > 1 servizio", "the funnel: " .. tostring(S.FunnelText()))
	S.Refresh()
	check(S.frame.funnel:IsShown() and S.frame.funnel.text:GetText() == S.FunnelText(), "one grey line under the requests")
	local tip = table.concat(S.FunnelTip(), "\n")
	check(has(saw(tip), "Richieste: 3 · risposte preparate: 1 · inviate: 2") and has(tip, "Scambi con chi ha chiesto: 1 · servizi fatti: 1"), "its tooltip: " .. tip)
	ns.SetLanguage("en")
	check(saw(S.FunnelText()) == "This session: 3 requests > 2 replies sent > 1 trade > 1 service", "in English: " .. tostring(S.FunnelText()))
	ns.SetLanguage("it")
	-- A generic ask replied to, then the same player's specific one: the
	-- reply is not counted twice for one ask.
	trade("LF enchanter", "Twice")
	S.Reply(rowOf("Twice"))
	check(d.h[H].p == 2, "a generic ask prepared: p")
	trade("LF +7 agi boots", "Twice")
	S.Reply(rowOf("Twice"))
	check(rowOf("Twice").spell == 20023 and rowOf("Twice").prepared and d.h[H].p == 2 and S.funnel.n == 4, "its specific ask replied to again: not counted twice in the demand, nor as one more request")
	-- Not resting: the session's path, nothing in the demand.
	resting = false
	trade("LF +5 agi boots", "NotCounted")
	S.Reply(rowOf("NotCounted"))
	whisperSent("NotCounted")
	check(rowOf("NotCounted").sent and rowOf("NotCounted").ask == nil and d.h[H].p == 2 and d.h[H].s == 2, "an ask not counted: its path counts nothing in the demand")
	resting = true
	-- The saved schema: integers, no names, no text.
	local okShape = true
	for _, set in ipairs({ d.h, d.w }) do
		for _, bk in pairs(set) do
			for k, v in pairs(bk) do
				local known = ({ l = true, g = true, u = true, k = true, x = true, p = true, s = true, o = true, c = true })[k]
				if not known then okShape = false end
				if ({ p = true, s = true, o = true, c = true })[k] and (type(v) ~= "number" or v ~= math.floor(v) or v <= 0) then okShape = false end
			end
		end
	end
	check(okShape and d.h[H].p == 2 and d.h[H].s == 2 and d.h[H].o == 1 and d.h[H].c == 1, "the bucket's p, s, o, c: positive integers, nothing else added")
	local text = mock.serialize("demand", d)
	for _, word in ipairs({ "Path", "Other", "Stranger", "Third", "Twice", "NotCounted", "Realm", "ciao", "hello" }) do
		check(not has(text, word), "no name or text in the demand: " .. word)
	end
	check(#mock.chatSent == 0, "nothing sent")
	resting = false
	reset()
end

-- ------------------------------------------- a generic ask, told after

do
	reset()
	resting = true
	local d = demand()
	local H, W = starts(mock.now)
	local g0, gw0, k0 = d.h[H].g, d.w[W].g, d.h[H].k[20034] or 0
	trade("LF enchanter", "Vague")
	local row = rowOf("Vague")
	check(row.generic and d.h[H].g == g0 + 1 and d.w[W].g == gw0 + 1, "a generic ask counted")
	S.Show("requests")
	local b = S.frame.rows[1]
	check(b.row == row and rawget(b, "classify") == nil, "no button for it on the row: one action, Rispondi")
	-- The right click: the menu.
	b.OnClick(b, "RightButton")
	local menu = S.pickFrame
	check(menu and menu:IsShown() and saw(menu.items[1].text:GetText()) == "Era per…" and saw(menu.items[2].text:GetText()) == "Togli dalla lista" and not menu.items[3]:IsShown(),
		"a generic row's menu: «Era per…», «Togli dalla lista»")
	menu.items[1]:Click()
	local entries = S.PickEntries()
	check(saw(menu.title:GetText()) == "Era per…" and saw(entries[#entries].text) == "un incantamento che non so fare" and #entries == 10, "the enchants known, then one it cannot make: " .. #entries)
	local crusader
	for i, e in ipairs(entries) do
		if e.text == "Weapon Crusader" then crusader = i end
	end
	check(crusader ~= nil and crusader <= 12, "listed by slot")
	menu.items[crusader]:Click()
	check(not menu:IsShown() and row.spell == 20034 and not row.generic and row.classified, "the row is told")
	check(d.h[H].g == g0 and d.w[W].g == gw0 and d.h[H].k[20034] == k0 + 1 and d.w[W].k[20034] ~= nil, "the count moves from g to k[spellID], the hour and the week")
	check(has(saw(headOf("Vague")), "Enchant Weapon - Crusader"), "the row says the enchant")
	local k23 = d.h[H].k[20023]
	check(not S.ClassifyRow(row, { spell = 20023 }) and row.spell == 20034 and d.h[H].k[20023] == k23 and d.h[H].k[20034] == k0 + 1, "once per row")
	S.OpenMenu(row)
	check(saw(S.PickEntries()[1].text) == "La tua tariffa…" and #S.PickEntries() == 2, "its menu now: the fee, remove")
	S.ClosePick()
	-- Their specific ask a moment later is the same ask: not counted again.
	trade("LF crusader", "Vague")
	check(d.h[H].k[20034] == k0 + 1 and #rows() == 1, "the same ask, said again: not counted again, one row")
	-- One it cannot make: a slot, a stat.
	trade("cerco incantatore", "Vague2")
	S.OpenMenu(rowOf("Vague2"))
	S.PickEntries()[1].run()
	local list = S.PickEntries()
	list[#list].run()
	check(S.pick.mode == "slot" and saw(S.PickEntries()[4].text) == "Mantello" and saw(S.PickEntries()[6].text) == "Collana" and #S.PickEntries() == 9, "the slots")
	S.PickEntries()[4].run()
	check(S.pick.mode == "stat" and saw(S.pickFrame.title:GetText()) == "Era per… Mantello" and saw(S.PickEntries()[1].text) == "Agilità", "the stats")
	S.PickEntries()[1].run()
	local v2 = rowOf("Vague2")
	check(v2.classified and v2.unknownAsk and d.h[H].g == g0 and d.h[H].x["cloak:agi:0"] == 1 and d.w[W].x["cloak:agi:0"] ~= nil, "g to x[\"cloak:agi:0\"]")
	check(has(saw(headOf("Vague2")), "Mantello: Agilità (non la sai fare)") and has(S.UnknownText(), "Mantello: Agilità"), "the row and the footer say it")
	check(not S.ClassifyRow(v2, { slot = "boots", stat = "agility" }) and d.h[H].x["boots:agi:0"] == nil, "once")
	-- An ask that was not counted (not resting) moves nothing.
	resting = false
	trade("LF enchanter", "Vague3")
	local before = mock.serialize("d", d)
	check(S.ClassifyRow(rowOf("Vague3"), { spell = 20023 }) and rowOf("Vague3").spell == 20023 and mock.serialize("d", d) == before, "not counted: the row is told, the demand untouched")
	-- In English.
	ns.SetLanguage("en")
	trade("LF enchanter", "Vague4")
	S.OpenMenu(rowOf("Vague4"))
	check(saw(S.PickEntries()[1].text) == "It was for…", "in English")
	S.PickEntries()[1].run()
	local en = S.PickEntries()
	check(saw(en[#en].text) == "one I can't make", "one I can't make")
	S.ClosePick()
	ns.SetLanguage("it")
	reset()
end

-- --------------------------------------------- other enchanters seen

do
	reset()
	S.sellers = {}
	bags[DREAM] = 10
	local T0 = mock.now
	trade("WTS enchants: crusader, +7 agi boots, +5 stats chest", "Seller-Realm")
	mock.now = T0 + 60
	trade("|Hspell:20023|h[A]|h |Hspell:20034|h[B]|h |Hspell:20025|h[C]|h", "Linker2")
	mock.now = T0 + 120
	mock.chat("CHAT_MSG_WHISPER", "vendo incantamenti: stivali agilità +7, con i tuoi materiali", "Venditore")
	trade("Enchanter LFW, your mats + tips", "Vague5")
	check(#S.sellers == 3 and #rows() == 0, "the adverts: three sellers kept, no request (one naming no enchant is not kept)")
	-- The buyer's tab.
	S.Show("buyer")
	local w = S.frame.buyer
	w.slots[1]:Click()
	local e = S.BuyerView().sel
	check(e.spell == 20023, "Greater Agility picked")
	check(saw(w.offers:GetText()) == "Offerto da 3 incantatori in questa sessione: Venditore (adesso), Linker2 (1 minuto fa), Seller (2 minuti fa)", "who offers it: " .. tostring(w.offers:GetText()))
	check(w.cells[1].name:GetText() == "Venditore" and w.cells[1].write:IsShown() and w.cells[3].write:IsShown() and not w.cells[4].write:IsShown(), "one «Scrivigli» per seller")
	check(saw(w.cells[1].write:GetText()) == "Scrivigli", "named «Scrivigli»")
	check(has(saw(w.list[1].text:GetText()), " · offerto da 3"), "the list says how many offer it: " .. tostring(w.list[1].text:GetText()))
	-- «Scrivigli»: a whisper written in the chat box, never sent.
	mock.chatOpened = {}
	w.cells[1].write:Click()
	check(mock.chatOpened[1] and mock.chatOpened[1].to == "Venditore" and saw(mock.chatOpened[1].text) == "Ciao! Mi faresti Enchant Boots - Greater Agility? Ho i materiali, mancia.",
		"in the language of their advert: " .. tostring(mock.chatOpened[1] and mock.chatOpened[1].text))
	w.cells[3].write:Click()
	check(mock.chatOpened[2].to == "Seller-Realm" and saw(mock.chatOpened[2].text) == "Hi! Could you do Enchant Boots - Greater Agility? I have the mats, tip.", "an English advert: " .. tostring(mock.chatOpened[2].text))
	bags[DREAM] = 2
	check(saw(S.SellerText(e, S.Materials(20023), "it")) == "Ciao! Mi faresti Enchant Boots - Greater Agility? Pago materiali + mancia." and saw(S.SellerText(e, nil, "en")) == "Hi! Could you do Enchant Boots - Greater Agility? Tip.",
		"without all the materials, or materials not known")
	bags[DREAM] = 10
	check(#mock.chatSent == 0, "nothing sent")
	-- A rank the advert does not name is not offered; a link is.
	local function offerOf(spell)
		for _, x in ipairs(S.Catalogue()) do
			if x.spell == spell then return S.OfferText(x) end
		end
	end
	check(saw(offerOf(20025)) == "Offerto da 1 incantatore in questa sessione: Linker2 (1 minuto fa)", "Greater Stats (+4): only the link, not «+5 stats»: " .. tostring(offerOf(20025)))
	check(offerOf(20034) == "Offerto da 2 incantatori in questa sessione: Linker2 (1 minuto fa), Seller (2 minuti fa)", "Crusader: " .. tostring(offerOf(20034)))
	check(saw(offerOf(20011)) == "Offerto da: nessuno in questa sessione", "none: said")
	ns.SetLanguage("en")
	check(saw(offerOf(20011)) == "Offered by: no one this session" and saw(offerOf(20025)) == "Offered by 1 enchanter this session: Linker2 (1 min ago)", "in English")
	ns.SetLanguage("it")
	-- Memory only: no seller's name in the saved variables, but for the
	-- crafter book's own (Artisans.lua: a switch, 30 days).
	local book = AzerothCapitalDB.crafters
	AzerothCapitalDB.crafters = nil
	local saved = mock.serialize("AzerothCapitalDB", AzerothCapitalDB)
	AzerothCapitalDB.crafters = book
	for _, word in ipairs({ "Seller", "Linker2", "Venditore", "Vague5", "WTS", "vendo" }) do
		check(not has(saved, word), "no seller in the saved variables: " .. word)
	end
	-- They go after 30 minutes.
	mock.now = T0 + 1801
	check(#S.SellersFor(e) == 2 and not has(S.OfferText(e), "Seller ("), "30 minutes later the first is gone")
	mock.now = T0 + 120 + 1801
	S.Refresh()
	check(#S.SellersFor(e) == 0 and saw(w.offers:GetText()) == "Offerto da: nessuno in questa sessione" and not w.cells[1].write:IsShown(), "then all: " .. tostring(w.offers:GetText()))
	check(not has(w.list[1].text:GetText(), "offerto da"), "and the list says none")
	-- Fifty at most, the one seen longest ago leaves.
	for i = 1, 55 do
		mock.now = mock.now + 1
		trade("WTS crusader enchant", "Many" .. i)
	end
	check(#S.sellers == 50 and #S.SellersFor(e) == 0, "fifty sellers at most: " .. #S.sellers)
	local names = {}
	for _, s in ipairs(S.sellers) do names[s.name] = true end
	check(names.Many55 and not names.Many5 and names.Many6, "the oldest left")
	-- A character without Enchanting keeps them too (the buyer's tab is
	-- for anyone), and still lists no request.
	local profs, known = GetProfessions, c.recipes
	GetProfessions = function() return nil end
	c.recipes = {}
	S.sellers = {}
	trade("WTS +7 agi boots enchant, your mats", "ForBuyer")
	trade("LF enchanter", "NotForBuyer")
	check(#S.sellers == 1 and S.sellers[1].name == "ForBuyer" and #rows() == 0, "without Enchanting: the sellers, no request")
	trade("hello there", "Chatter")
	check(#S.sellers == 1, "and an ordinary message is not even read")
	GetProfessions, c.recipes = profs, known
	S.mode = nil
	S.sellers = {}
	reset()
end

-- ------------------------------------------------------ the alerts

do
	reset()
	S.alertAt = nil
	bags[DREAM] = 10
	local raid = {}
	RaidWarningFrame = mock.widget()
	RaidNotice_AddMessage = function(frame, text, color) raid[#raid + 1] = { frame = frame, text = text, color = color } end
	local sounds = mock.sounds
	S.frame:Hide()
	trade("LF +7 agi boots", "Alerted")
	check(#raid == 1 and raid[1].frame == RaidWarningFrame and saw(raid[1].text) == "Boots Greater Agility: Alerted lo cerca · hai i materiali" and raid[1].color.r,
		"the raid notice: the whole thing at a glance: " .. tostring(raid[1] and raid[1].text))
	check(mock.sounds == sounds + 1 and S.alertWay == "raid", "and the sound")
	-- At most once in 20 seconds.
	S.frame:Hide()
	mock.now = mock.now + 10
	trade("LF crusader", "Second")
	check(#raid == 1 and mock.sounds == sounds + 1, "a second one 10 seconds later: nothing")
	-- Not while the panel shows the requests.
	S.Show("requests")
	mock.now = mock.now + 30
	trade("LF +4 stats chest", "Focused")
	check(#raid == 1 and mock.sounds == sounds + 1, "the panel already shows the requests: nothing")
	-- A generic ask: nothing to fulfil yet.
	S.frame:Hide()
	mock.now = mock.now + 30
	trade("LF enchanter", "GenericOne")
	check(#raid == 1, "a generic ask: no alert")
	-- Crusader, the materials missing.
	S.frame:Hide()
	mock.now = mock.now + 30
	trade("LF crusader", "Third2")
	check(#raid == 2 and saw(raid[2].text) == "Crociato: Third2 lo cerca · ti mancano materiali", "the enchant by its word, the materials missing: " .. tostring(raid[2] and raid[2].text))
	-- In combat: held back, shown as it ends (before the panel opens).
	S.frame:Hide()
	combat = true
	mock.now = mock.now + 30
	trade("LF +7 agi boots", "Combat1")
	check(#raid == 2 and S.pendingAlert and S.pendingAlert.name == "Combat1", "in combat: held back")
	combat = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(#raid == 3 and has(raid[3].text, "Combat1") and S.frame:IsShown(), "shown as combat ends, then the panel opens")
	-- Without the raid notice: the game's error line.
	RaidNotice_AddMessage = nil
	mock.onScreen = {}
	S.frame:Hide()
	mock.now = mock.now + 30
	trade("LF +7 agi boots", "Fallback")
	check(saw(mock.onScreen[1]) == "Boots Greater Agility: Fallback lo cerca · hai i materiali" and S.alertWay == "errors", "UIErrorsFrame without the raid notice")
	-- Neither: a small frame of the addon's own.
	local errs = UIErrorsFrame
	UIErrorsFrame = nil
	S.frame:Hide()
	mock.now = mock.now + 30
	trade("LF +7 agi boots", "Own")
	check(S.alertWay == "own" and S.alertFrame and S.alertFrame.text:GetText() == "Boots Greater Agility: Own lo cerca · hai i materiali", "its own frame without either")
	UIErrorsFrame = errs
	-- In English.
	ns.SetLanguage("en")
	check(saw(S.AlertText(rowOf("Third2"))) == "Crusader: Third2 is looking for it · you lack some mats", "in English: " .. tostring(S.AlertText(rowOf("Third2"))))
	bags[SHARD], bags[ORB] = 4, 2
	check(saw(S.AlertText(rowOf("Third2"))) == "Crusader: Third2 is looking for it · you have the mats", "with the mats")
	bags[SHARD], bags[ORB] = nil, nil
	ns.SetLanguage("it")
	-- One player who asks for one thing after the other: a few alerts an hour,
	-- and none for a line typed in the network's own hidden channel.
	do
		S.frame:Hide()
		mock.now = mock.now + 30
		local before = mock.sounds
		trade("LF crusader", "Unseen Voice", { base = "AzCapNet", channel = 0, index = 5 })
		check(mock.sounds == before and not rowOf("Unseen Voice"), "a line in the hidden channel is not read")
		local asked = { "LF crusader", "LF +7 agi boots", "LF +4 stats chest" }
		for i = 1, 24 do
			mock.now = mock.now + 130
			S.list = {}
			S.frame:Hide()
			trade(asked[i % 3 + 1], "Greedy Voice")
		end
		check(mock.sounds - before == S.ALERTS_EACH, "one player: at most " .. S.ALERTS_EACH .. " alerts an hour (" .. mock.sounds - before .. ")")
		mock.now = mock.now + 130
		S.list = {}
		S.frame:Hide()
		trade("LF crusader", "Another Voice")
		check(mock.sounds - before == S.ALERTS_EACH + 1, "another player's still rings")
		S.list = {}
	end
	-- The visual alert off: the sound alone.
	ns.Options.Toggle("enchAlert")
	check(AzerothCapitalDB.settings.enchAlert == false and not S.AlertOn(), "the visual alert turned off")
	mock.onScreen = {}
	local s0 = mock.sounds
	S.frame:Hide()
	mock.now = mock.now + 30
	trade("LF +7 agi boots", "SoundOnly")
	check(#mock.onScreen == 0 and mock.sounds == s0 + 1, "off: no message, the sound still")
	ns.Options.Toggle("enchSound")
	S.frame:Hide()
	mock.now = mock.now + 30
	trade("LF +7 agi boots", "Silent")
	check(mock.sounds == s0 + 1 and #mock.onScreen == 0, "both off: nothing")
	ns.Options.Toggle("enchAlert")
	ns.Options.Toggle("enchSound")
	check(AzerothCapitalDB.settings.enchAlert == nil and AzerothCapitalDB.settings.enchSound == nil, "back to automatic")
	RaidWarningFrame = nil
	reset()
end

-- ------------------------------------- what the player paid, apart

do
	reset()
	AzerothCapitalDB.characters[ME].services = nil
	-- Bought at a merchant: 10 Polvere di Sogno for 2g, 10 for 3g.
	ns.Queue.Record(DREAM, 10, 20000, true)
	ns.Queue.Record(DREAM, 10, 30000, true)
	check(S.PaidUnit(DREAM) == 2500, "the average paid: " .. tostring(S.PaidUnit(DREAM)))
	check(S.PaidUnit(ORB) == nil, "never bought: unknown")
	local e = S.Service(20023, "Enchant Boots - Greater Agility", 30000, {})
	check(e.mats == "own" and e.v == GREATER_AGI and e.c == 8 * 2500 and e.t == 30000 - GREATER_AGI, "own materials: c = what they were bought for; v and t as before: " .. tostring(e.c))
	local mixed = S.Service(20023, "Enchant Boots - Greater Agility", 12000, { [DREAM] = 5 })
	check(mixed.mats == "mixed" and mixed.c == 3 * 2500 and mixed.v == 3 * 3000, "only the units that were yours: " .. tostring(mixed.c))
	local client = S.Service(20023, "Enchant Boots - Greater Agility", 5000, { [DREAM] = 8 })
	check(client.c == 0 and client.v == 0, "the client's materials only: 0")
	ns.Queue.Record(SHARD, 4, 40000, true)
	local crus = S.Service(20034, "Enchant Weapon - Crusader", 200000, {})
	check(crus.c == nil and crus.v == 4 * 12000 + 2 * 40000, "one material never bought: c absent, v kept")
	check(S.Service(nil, "Something", 100, {}).c == nil, "an enchant not known: no c")
	-- The footer's tooltip: received, the market value and what was paid, apart.
	S.Log(e)
	S.Log(client)
	local tip = table.concat(S.FunnelTip(), "\n")
	check(has(saw(tip), "Servizi registrati: 2 · ricevuti 3g 50s · tuoi materiali: valore di mercato 2g 40s, pagati 2g"), "the totals: " .. tip)
	check(has(tip, "Enchant Boots - Greater Agility · adesso: ricevuti 3g · tuoi materiali: valore di mercato 2g 40s, pagati 2g · mancia +60s"), "a service: " .. tip)
	check(has(tip, "ricevuti 50s e materiali · materiali tutti del cliente · mancia +50s"), "the client's materials: " .. tip)
	S.Log(crus)
	check(has(saw(table.concat(S.FunnelTip(), "\n")), "pagati 2g (noto per 1 di 2)"), "a cost not known: said")
	check(saw(S.ServiceLine(crus)) == "ricevuti 20g · tuoi materiali: valore di mercato 12g 80s, pagati non noto · mancia +7g 20s", "unknown said: " .. S.ServiceLine(crus))
	ns.SetLanguage("en")
	check(saw(S.ServiceLine(e)) == "received 3g · your materials: market value 2g 40s, paid 2g · tip +60s", "in English: " .. S.ServiceLine(e))
	ns.SetLanguage("it")
	S.Show("requests")
	check(S.frame.funnel:IsShown(), "the footer line, with services logged")
	AzerothCapitalDB.characters[ME].services = nil
	AzerothCapitalDB.purchases.log = {}
	reset()
end

-- ----------------------------------------------------- the player's fee

do
	reset()
	bags[DREAM] = 10
	check(S.ParseMoney("3g") == 30000 and S.ParseMoney("2g 50s") == 25000 and S.ParseMoney("1g50s20c") == 15020 and S.ParseMoney("75s") == 7500
		and S.ParseMoney("3") == 30000 and S.ParseMoney("2,5") == 25000 and S.ParseMoney(" ") == 0 and S.ParseMoney("0") == 0 and S.ParseMoney("tre") == nil
		and S.ParseMoney("3g gold") == nil, "amounts as the player types them")
	-- The tips before: three services.
	c.services = { { at = 1, t = 5000 }, { at = 2, t = 6000 }, { at = 3, t = 3000 } }
	local median = S.TipMedian()
	-- /ac ench fee <enchant> <amount>.
	mock.printed = {}
	ns.Command("ench fee crusader 3g")
	check(S.Fee(20034) == 30000 and c.fees and c.fees[20034] == 30000, "set by name")
	check(saw(mock.printed[#mock.printed]) and has(mock.printed[#mock.printed], "La tua tariffa per Enchant Weapon - Crusader: 3g"), "and said: " .. tostring(mock.printed[#mock.printed]))
	ns.Command("ench tariffa |cff71d5ff|Hspell:20023|h[Enchant Boots - Greater Agility]|h|r 1g")
	check(S.Fee(20023) == 10000, "by its link, in Italian")
	ns.Command("ench fee agi boots 2g")
	check(has(saw(mock.printed[#mock.printed]), "Più gradi") and S.Fee(13935) == nil, "several ranks: said, nothing set")
	ns.Command("ench fee +5 agi boots 2g 50s")
	check(S.Fee(13935) == 25000, "a rank by its number")
	ns.Command("ench fee +5 agi boots")
	check(S.Fee(13935) == nil and c.fees[13935] == nil, "no amount: cleared")
	ns.Command("ench fee superior stamina 2g")
	check(has(saw(mock.printed[#mock.printed]), "Non trovo") and S.Fee(20011) == nil, "an enchant not known: said")
	ns.Command("ench fee crusader tre")
	check(has(saw(mock.printed[#mock.printed]), "Non trovo"), "an amount not read is a name not found: said, nothing cleared")
	check(S.Fee(20034) == 30000, "and the fee kept")
	-- The row: the fee as the player's own; below the materials, a warning.
	trade("LF crusader", "FeeBuyer")
	trade("LF +7 agi boots", "FeeBuyer2")
	S.Show("requests")
	local info = {}
	for _, b in ipairs(S.frame.rows) do
		local r = rawget(b, "row")
		if r then info[r.name] = saw(b.info:GetText()) end
	end
	check(info.FeeBuyer == "|cfff0a04bmancano materiali (12g 80s)|r · La mia tariffa: 3g (+ materiali se sono miei) · |cfff0a04bsotto il valore dei tuoi materiali (12g 80s)|r", "the row with a fee below the materials: " .. tostring(info.FeeBuyer))
	check(info.FeeBuyer2 == "|cff3cc48fhai i materiali (2g 40s)|r · La mia tariffa: 1g (+ materiali se sono miei) · |cfff0a04bsotto il valore dei tuoi materiali (2g 40s)|r", "and another: " .. tostring(info.FeeBuyer2))
	S.SetFee(20023, 50000)
	S.Refresh()
	for _, b in ipairs(S.frame.rows) do
		local r = rawget(b, "row")
		if r and r.name == "FeeBuyer2" then info.FeeBuyer2 = b.info:GetText() end
	end
	check(info.FeeBuyer2 == "|cff3cc48fhai i materiali (2g 40s)|r · La mia tariffa: 5g (+ materiali se sono miei)", "a fee above them: no warning: " .. tostring(info.FeeBuyer2))
	-- The reply.
	check(saw(S.ReplyText(rowOf("FeeBuyer"))) == "Hi! I can do Enchant Weapon - Crusader. My fee: 3g (+ materials if mine). My materials are worth 12g 80s. Open a trade whenever you like.",
		"the reply: " .. S.ReplyText(rowOf("FeeBuyer")))
	check(saw(S.ReplyText(rowOf("FeeBuyer"), "it")) == "Ciao! Posso farti Enchant Weapon - Crusader. La mia tariffa: 3g (+ materiali se sono miei). I miei materiali valgono 12g 80s. Aprimi lo scambio quando vuoi.",
		"in Italian: " .. S.ReplyText(rowOf("FeeBuyer"), "it"))
	-- The ad.
	local ad = saw(S.AdText())
	check(ad == "Enchanter available: Weapon Crusader (fee 3g), Chest Greater Stats, Boots Greater Stamina, Boots Greater Agility (fee 5g), Bracer Stamina. My fees + materials if mine; others: a tip. Whisper me!",
		"the ad: " .. ad)
	check(#ad <= 200, "and short")
	ns.SetLanguage("en")
	check(has(saw(S.AdText()), "Weapon Crusader (fee 3g)") and has(S.AdText(), ". My fees + materials if mine; others: a tip. Whisper me!"), "in English: " .. S.AdText())
	S.SetFee(20025, 20000)
	S.SetFee(20020, 20000)
	S.SetFee(13648, 10000)
	check(has(saw(S.AdText()), ". My fees + materials if mine. Whisper me!") and #S.AdText() <= 200, "every enchant with a fee: " .. S.AdText())
	S.SetFee(20025, 0)
	S.SetFee(20020, 0)
	S.SetFee(13648, 0)
	ns.SetLanguage("it")
	-- The right click on the row: the fee's box.
	local rowB
	for _, b in ipairs(S.frame.rows) do
		local r = rawget(b, "row")
		if r and r.name == "FeeBuyer" then rowB = b end
	end
	rowB.OnClick(rowB, "RightButton")
	check(saw(S.pickFrame.items[1].text:GetText()) == "La tua tariffa: 3g…", "the menu says the fee: " .. tostring(S.pickFrame.items[1].text:GetText()))
	S.pickFrame.items[1]:Click()
	local box = S.feeFrame
	check(box:IsShown() and box.edit:GetText() == "3g" and saw(box.title:GetText()) == "La tua tariffa: Enchant Weapon - Crusader" and not S.pickFrame:IsShown(), "the box, with the fee")
	saw(box.note:GetText())
	box.edit:SetText("abc")
	box.edit.OnEnterPressed(box.edit)
	check(box:IsShown() and has(saw(box.note:GetText()), "Non leggo") and S.Fee(20034) == 30000, "an amount not read: said, kept")
	box.edit:SetText("4g 20s")
	box.edit.OnEnterPressed(box.edit)
	check(not box:IsShown() and S.Fee(20034) == 42000, "Enter keeps it")
	S.OpenFee(20034)
	box.edit:SetText("")
	box.save:Click()
	check(S.Fee(20034) == nil and c.fees[20034] == nil, "empty clears it")
	S.SetFee(20023, 0)
	check(c.fees == nil, "the last cleared: no table left")
	-- Never market data: the services, their median, the demand.
	S.SetFee(20034, 30000)
	check(S.TipMedian() == median, "the median tip is the services' alone")
	trade("LF crusader", "FeeBuyer3")
	openTrade("FeeBuyer3")
	put(7, { id = BOOTS, n = 1, ench = "Enchant Weapon - Crusader" })
	mock.trade.targetMoney = 30000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	mock.fire("TRADE_CLOSED")
	local last = c.services[#c.services]
	check(last.m == 30000 and last.t == 30000 - (4 * 12000 + 2 * 40000) and last.fee == nil, "a service logs the money received, never the fee")
	local saved = mock.serialize("x", { services = c.services, demand = demand() })
	check(not has(saved, "fee") and not has(saved, "[20034] = 30000"), "no fee in the services or the demand")
	local inDemand = false
	for _, set in ipairs({ demand().h, demand().w }) do
		for _, bk in pairs(set) do
			for k in pairs(bk) do
				if k == "fee" or k == "fees" then inDemand = true end
			end
		end
	end
	check(not inDemand and demand().fees == nil and c.fees[20034] == 30000, "fees = { [spellID] = copper } in the character's record, never in demand or services")
	c.fees, c.services = nil, nil
	check(#mock.chatSent == 0, "nothing sent")
	reset()
end

-- ------------------------------------------ the terminal's Services tab

-- The rows of a terminal column, by their left text.
local function columnRow(col, left)
	for _, b in ipairs(col.rows) do
		if b:IsShown() and b.left:GetText() == left then return b end
	end
end
local function columnText(col)
	local out = {}
	for _, b in ipairs(col.rows) do
		if b:IsShown() then out[#out + 1] = saw(b.left:GetText()) .. " | " .. saw(b.right:GetText()) end
	end
	return table.concat(out, "\n")
end

do
	reset()
	local T = ns.Terminal
	local WK = 604800
	-- A fresh week, two days in; a demand table of this block's own.
	mock.now = (math.floor(mock.now / WK) + 1) * WK + 2 * 86400 + 30
	local weekStart = math.floor(mock.now / WK) * WK
	local savedDemand = AzerothCapitalDB.characters[ME].demand
	AzerothCapitalDB.characters[ME].demand = { v = 1, h = {}, w = {} }
	c.services, c.fees = nil, nil
	bags[DREAM] = 10
	S.alertAt = mock.now
	S.funnel = { n = 0, p = 0, s = 0, o = 0, c = 0 }

	-- A tab «Servizi» / «Services», before «Comandi» / «Commands», and the
	-- room for it.
	local tab
	for _, t in ipairs(T.GROUPS) do if t.id == "hire" then tab = t end end
	check(#T.GROUPS == 6 and T.GROUPS[#T.GROUPS - 1] == tab and T.GROUPS[#T.GROUPS].id == "commands" and tab.label[1] == "Servizi" and tab.label[2] == "Services", "Servizi / Services, then Commands last")
	ns.SetLanguage("en")
	check(ns.T(tab.label[1], tab.label[2]) == "Services", "in English: Services")
	ns.SetLanguage("it")
	local SV = T.SERVICES
	-- All six tab buttons in their row even at the terminal's smallest.
	local tabW, step = T.TabMetrics(T.MIN_W, #T.GROUPS)
	check(SV.bottom >= -SV.paneH and SV.x + SV.w < SV.rx and SV.rx + SV.rw <= SV.paneW - 16 and 14 + (#T.GROUPS - 1) * step + tabW <= T.MIN_W - 14,
		"the tab fits the terminal at its size: the pane, the columns, the tab buttons in their row: " .. SV.bottom)

	-- /ac servizi: the terminal on the tab.
	if T.frame then T.frame:Hide() end
	ns.Command("servizi")
	local p = T.panes.services
	check(T.frame:IsShown() and T.tab == "services" and p:IsShown() and not T.panes.today:IsShown(), "/ac servizi opens the terminal on Services")
	check(saw(T.frame.tabs.hire.label:GetText()) == "Servizi" and T.frame.tabs.hire.underline:IsShown(), "its tab, chosen")
	check(saw(p.title:GetText()) == "Richieste adesso" and saw(p.week.title:GetText()) == "Questa settimana" and saw(p.log.title:GetText()) == "I tuoi servizi", "the three blocks")

	-- No request: the status line says what the addon is doing.
	resting = false
	T.Refresh()
	check(saw(p.status:GetText()) == "Non in ascolto: in città le richieste arrivano qui." and not p.rows[1]:IsShown(), "not resting: " .. tostring(p.status:GetText()))
	resting = true
	T.Refresh()
	check(saw(p.status:GetText()) == "In ascolto: Trade e sussurri. Ti avviso quando qualcuno chiede un incantamento che sai fare.", "resting: " .. tostring(p.status:GetText()))
	mock.chatLockdown = true
	T.Refresh()
	check(has(p.status:GetText(), "Non in ascolto"), "chat locked for addons: not listening")
	mock.chatLockdown = false
	local profs, known = GetProfessions, c.recipes
	GetProfessions = function() return nil end
	c.recipes = {}
	T.Refresh()
	check(saw(p.status:GetText()) == "Questo personaggio non incanta: usa «Cerco un incantamento».", "no Enchanting: " .. tostring(p.status:GetText()))
	ns.SetLanguage("en")
	T.Refresh()
	check(saw(p.status:GetText()) == "This character doesn't enchant: use «Looking for an enchant».", "in English: " .. tostring(p.status:GetText()))
	GetProfessions, c.recipes = profs, known
	T.Refresh()
	check(saw(p.status:GetText()) == "Listening: Trade and whispers. I'll let you know when someone asks for an enchant you can make.", "listening, in English: " .. tostring(p.status:GetText()))
	resting = false
	T.Refresh()
	check(saw(p.status:GetText()) == "Not listening: in a city, requests show up here.", "not listening, in English")
	ns.SetLanguage("it")
	resting = true

	-- No request now: the left column is no empty box. What will show
	-- there and how, an example in grey, the enchants asked most that you
	-- make (none counted yet: said), the ad for Trade; «Cerco un
	-- incantamento» stays on the right only.
	T.Refresh()
	local I = p.idle
	check(I.head:IsShown() and saw(I.head:GetText()) == "Cosa comparirà qui" and has(saw(I.how:GetText()), "Invita e Rispondi (la risposta la mandi tu)"),
		"no request: what will show here, and how: " .. tostring(I.how:GetText()))
	check(I.example:IsShown() and has(saw(I.example:GetText()), "|cffb3a998Un giocatore · ") and has(saw(I.example2:GetText()), "chiede in Commercio"),
		"an example of a request, in grey: " .. tostring(I.example:GetText()))
	check(not I.asked.title:IsShown() and not I.asked.rows[1]:IsShown(), "the enchants asked most: none counted yet, not drawn")
	check(I.ad:IsShown() and saw(I.ad:GetText()) == "Annuncio per Commercio" and p.buyer:IsShown(), "one button, the ad; the buyer's stays on the right")
	mock.chatOpened = {}
	local sentBefore = #mock.chatSent
	I.ad:Click()
	check(mock.chatOpened[1] and has(mock.chatOpened[1].text, "Enchanter available") and #mock.chatSent == sentBefore, "the ad written in the chat box, never sent: " .. tostring(mock.chatOpened[1] and mock.chatOpened[1].text))
	check(p.funnel:IsShown() == (S.FooterText() ~= nil), "the footer line still under it")
	ns.SetLanguage("en")
	T.Refresh()
	check(saw(I.head:GetText()) == "What will show up here" and has(saw(I.example2:GetText()), "asks in Trade · your materials and the price · Invite · Reply") and saw(I.ad:GetText()) == "Ad for Trade",
		"in English: " .. tostring(I.head:GetText()) .. " / " .. tostring(I.example2:GetText()) .. " / " .. tostring(I.ad:GetText()))
	ns.SetLanguage("it")
	-- A character that does not enchant: no example, no ad.
	GetProfessions, c.recipes = function() return nil end, {}
	T.Refresh()
	check(not I.head:IsShown() and not I.ad:IsShown() and not I.asked.title:IsShown(), "no Enchanting: no example, no ad")
	GetProfessions, c.recipes = profs, known
	T.Refresh()

	-- A request arrives: the tab shows it by itself, the panel's data.
	trade("LF +7 agi boots", "Tabby-Realm")
	S.frame:Hide()
	local b = p.rows[1]
	check(b:IsShown() and rawget(b, "row") == rowOf("Tabby") and not p.rows[2]:IsShown(), "the request on the tab, as it arrives")
	check(not p.idle.head:IsShown() and not p.idle.ad:IsShown() and not p.idle.asked.title:IsShown(), "and the column's empty state gives way")
	check(saw(p.status:GetText()) == "1 richiesta negli ultimi 15 minuti · clic destro: il resto", "the status: " .. tostring(p.status:GetText()))
	check(saw(b.head:GetText()) == "Tabby · |cff3cc48fEnchant Boots - Greater Agility|r", "who · what: " .. tostring(b.head:GetText()))
	check(saw(b.info:GetText()) == "|cff3cc48fhai i materiali (2g 40s)|r · Con i tuoi materiali: mancia libera",
		"can you make it, the price with their materials (the rest on hover): " .. tostring(b.info:GetText()))
	check(rawget(b, "dismiss") == false and b.reply:IsShown() and saw(b.reply:GetText()) == "Rispondi", "one button, Rispondi")
	local tipText = saw(table.concat(b.tip, "\n"))
	check(has(tipText, "Tabby · adesso · Commercio") and has(tipText, "«LF +7 agi boots»") and has(tipText, "Con i miei: almeno 2g 40s + mancia"), "the whole of it on hover: " .. tipText)
	-- Rispondi: the whisper written in the chat box, never sent.
	mock.chatOpened = {}
	check(b.reply:Click(), "Rispondi from the tab")
	local w = mock.chatOpened[1]
	check(w and w.to == "Tabby-Realm" and saw(w.text) == "Hi! I can do Enchant Boots - Greater Agility. With your materials: tip as you like. With mine: at least 2g 40s + tip. Open a trade whenever you like.",
		"the same reply as the panel's: " .. tostring(w and w.text))
	check(#mock.chatSent == 0, "nothing sent: SendChatMessage never called")
	check(rowOf("Tabby").prepared and S.funnel.p == 1 and has(saw(p.rows[1].info:GetText()), "|cff3cc48frisposta preparata|r · |cff3cc48fhai i materiali"),
		"the row marked, first on its second line: " .. tostring(p.rows[1].info:GetText()))
	S.Show("requests")
	check(has(headOf("Tabby"), "risposta preparata"), "the panel says the same: one row")
	S.frame:Hide()
	-- The path's marks: sent, a trade, a service.
	whisperSent("Tabby")
	check(has(saw(p.rows[1].info:GetText()), "|cff3cc48frisposta inviata|r · "), "sent: " .. tostring(p.rows[1].info:GetText()))
	openTrade("Tabby")
	check(has(saw(p.rows[1].info:GetText()), "|cff3cc48fscambio aperto|r · "), "a trade opened: " .. tostring(p.rows[1].info:GetText()))
	put(7, { id = BOOTS, n = 1, ench = "Enchant Boots - Greater Agility" })
	mock.trade.targetMoney = 30000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	mock.fire("TRADE_CLOSED")
	check(has(saw(p.rows[1].info:GetText()), "|cff3cc48fservizio fatto|r · "), "a service done: " .. tostring(p.rows[1].info:GetText()))
	check(p.log.rows[1]:IsShown() and has(saw(p.log.rows[1].left:GetText()), "Boots Greater Agility"), "and the service logged shows under «I tuoi servizi» at once")
	-- The session's path under the rows, as in the panel's footer.
	check(p.funnel:IsShown() and saw(p.funnel.text:GetText()) == "Questa sessione: 1 richiesta > 1 risposta inviata > 1 scambio > 1 servizio", "the funnel line: " .. tostring(p.funnel.text:GetText()))

	-- A generic ask: the right click, the panel's menu.
	trade("LF enchanter", "Vago")
	S.frame:Hide()
	b = p.rows[1]
	check(rawget(b, "row") == rowOf("Vago") and saw(b.head:GetText()) == "Vago · |cffb3a998generico|r", "the newest first: " .. tostring(b.head:GetText()))
	b.OnClick(b, "RightButton")
	check(S.pickFrame:IsShown() and S.pick.anchor == b and saw(S.pickFrame.items[1].text:GetText()) == "Era per…" and saw(S.pickFrame.items[2].text:GetText()) == "Togli dalla lista",
		"its menu: «Era per…», «Togli dalla lista»")
	T.Select("today")
	check(not S.pickFrame:IsShown(), "another tab closes the menu")
	T.Select("services")
	b.OnClick(b, "RightButton")
	S.pickFrame.items[2]:Click()
	check(rowOf("Vago") == nil and rawget(p.rows[1], "row") == rowOf("Tabby"), "«Togli dalla lista» from the tab")
	p.rows[1].OnClick(p.rows[1], "RightButton")
	check(saw(S.pickFrame.items[1].text:GetText()) == "La tua tariffa…", "an enchant's menu: the fee")
	T.frame.OnHide(T.frame)
	check(not S.pickFrame:IsShown(), "and it goes with the terminal")

	-- Today: the requests the character can fulfil are rows of its list
	-- (past the first-run guide: test_home.lua's). With no fee and fewer
	-- than three services they have no figure, and say so: never a made
	-- up one; with a fee, ranked by the gold an hour.
	AzerothCapitalDB.guide = { done = mock.now }
	T.Select("today")
	local today = T.panes.today
	local function requestRow(who)
		for _, b in ipairs(today.opps.rows) do
			if b:IsShown() and b.o and b.o.kind == "service" and has(b.left:GetText(), who) then return b end
		end
	end
	check(requestRow("Crux") == nil, "the request served: no row on Today")
	trade("LF crusader", "Crux")
	S.frame:Hide()
	T.Select("today")
	local line = requestRow("Crux")
	check(line and saw(line.left:GetText()) == "Crociato: Crux lo cerca · ti mancano materiali" and has(line.sub:GetText(), "nessuna cifra") and has(line.rate:GetText(), "—"),
		"Today's row, no figure yet: " .. tostring(line and line.sub:GetText()))
	check(line and line.go:IsShown() and line.go:GetText() == "Rispondi", "its button: Reply")
	trade("need +4 stats chest", "Petto")
	S.frame:Hide()
	check(requestRow("Crux") and requestRow("Petto"), "a request more, while Today is shown")
	line = requestRow("Crux")
	local tip = saw(table.concat(line.tip, "\n"))
	check(has(tip, "Crociato: Crux lo cerca · ti mancano materiali") and has(tip, "non ne inventa"), "on hover, what it lacks: " .. tip)
	-- The player's fee for it: a figure, ranked.
	c.fees = { [20034] = 30000 }
	ns.Touch()
	T.Refresh()
	line = requestRow("Crux")
	check(line and has(line.sub:GetText(), "la tua tariffa: 3g") and has(line.rate:GetText(), "/ora") and line.o.gold == 30000 and line.o.minutes == ns.Home.ACTION.service,
		"with your fee: ranked by the gold an hour: " .. tostring(line and line.rate:GetText()))
	c.fees = nil
	ns.Touch()
	line = requestRow("Crux")
	check(line:Click() and T.tab == "services" and p:IsShown(), "a click: the Services tab")
	-- With the app's data, among the plan's figures.
	AzerothCapitalAppData = { prices = {} }
	local withApp
	for _, l in ipairs(T.CycleLines()) do if l[1] == "Richieste di incantamento" then withApp = l end end
	check(withApp and withApp[2] == "|cff3cc48f2 adesso|r" and type(withApp[5]) == "function", "with the app's data too: " .. tostring(withApp and withApp[2]))
	AzerothCapitalAppData = nil
	ns.SetLanguage("en")
	check(saw(T.RequestLine()[1]) == "Enchanting requests" and saw(T.RequestLine()[2]) == "|cff3cc48f2 now|r", "in English: Enchanting requests · 2 now")
	ns.SetLanguage("it")
	check(saw(p.status:GetText()) == "3 richieste negli ultimi 15 minuti · clic destro: il resto", "three on the tab: " .. tostring(p.status:GetText()))
	-- Past eight: the wheel.
	for i = 1, 7 do trade("LF enchanter", "Ruota" .. i) end
	S.frame:Hide()
	check(saw(p.more:GetText()) == "1-8 di 10" and p.rows[8]:IsShown(), "more than eight: " .. tostring(p.more:GetText()))
	p.OnMouseWheel(p, -1)
	check(T.servicesOffset == 1 and p.more:GetText() == "2-9 di 10", "the wheel scrolls: " .. tostring(p.more:GetText()))
	p.OnMouseWheel(p, 5)
	check(T.servicesOffset == 0, "and back")

	-- «Questa settimana», from the demand's week bucket.
	local d = AzerothCapitalDB.characters[ME].demand
	d.w = { [weekStart] = { l = 6 * 3600 + 20 * 60, g = 3, u = 1, k = { [20023] = 4, [20034] = 2 },
		x = { ["spell:20011"] = 3, ["boots:agi:9"] = 2, ["weapon:fiery:0"] = 1, ["other:0:0"] = 2 } } }
	T.Refresh()
	check(columnText(p.week) == "Ore di ascolto | 6 h 20 min\nRichieste contate: 18 | le sai fare 6 · generiche 3\nBoots Greater Agility | ×4\n"
		.. "Bracer Superior Stamina | ×3 · |cfff0a04bnon la sai fare|r\nWeapon Crusader | ×2\nStivali: Agilità +9 | ×2 · |cfff0a04bnon la sai fare|r\nInfuocata | ×1 · |cfff0a04bnon la sai fare|r",
		"the week: the hours, the requests, the five asked most, the unknown marked:\n" .. columnText(p.week))
	local wtip = saw(table.concat(columnRow(p.week, "Richieste contate: 18").tip, "\n"))
	check(has(wtip, "Per incantamenti che non sai fare: 8") and has(wtip, "Non lette (un incantamento senza nome, una domanda): 1"), "the counts in full on hover: " .. wtip)
	check(not has(columnText(p.week), "other") and not has(columnText(p.week), "chiesto e non"), "no overflow key, no verdict")
	check(S.Week().start == weekStart and AzerothCapitalDB.characters[ME].demand.w[weekStart].l == 6 * 3600 + 20 * 60, "read, not written")
	-- With no request now, the enchants asked most that you make, each with
	-- its price: your fee, else what your own materials are worth today.
	c.fees = { [20034] = 30000 }
	local active = S.Active
	S.Active = function() return {} end
	T.Refresh()
	local asked = columnText(p.idle.asked)
	check(asked == "Boots Greater Agility  |cffb3a998×4|r | materiali 2g 40s\nWeapon Crusader  |cffb3a998×2|r | la tua tariffa: 3g",
		"only those you make, the most asked first, with their price:\n" .. asked)
	local crusader = columnRow(p.idle.asked, "Weapon Crusader  |cffb3a998×2|r")
	local atip = saw(table.concat(crusader and crusader.tip or {}, "\n"))
	check(has(atip, "Chiesta 2 volte questa settimana.") and has(atip, "La mia tariffa: 3g"), "on hover, how often and the price: " .. atip)
	check(has(saw(p.idle.example:GetText()), "Un giocatore · Boots Greater Agility"), "the example: the enchant asked most that you make: " .. tostring(p.idle.example:GetText()))
	-- Its second line, longer in German (72 letters) and French (70) than
	-- the column holds on one line in the small font: it wraps on two, the
	-- room down to the enchants asked most holds them.
	check(rawget(p.idle.example2, "wraps") == true and rawget(p.idle.example2, "maxLines") == 2, "the example's second line wraps, on two lines at most")
	ns.SetLanguage("de")
	T.Refresh()
	local de = ns.Results.Chars(ns.Results.Plain(p.idle.example2:GetText() or ""))
	check(de > 66 and de <= 2 * 66 and T.SERVICES.askedTop < T.SERVICES.idleTop - 62 - 2 * 12, "German: " .. de .. " letters, two lines' room before the next block")
	ns.SetLanguage("it")
	S.Active = active
	c.fees = nil
	T.Refresh()
	ns.SetLanguage("en")
	T.Refresh()
	check(has(columnText(p.week), "Requests counted: 18 | you can make 6 · generic 3") and has(columnText(p.week), "Boots: Agility +9 | ×2 · |cfff0a04byou can't make it|r")
		and has(columnText(p.week), "Fiery | ×1"), "in English:\n" .. columnText(p.week))
	ns.SetLanguage("it")
	-- Nearly empty: last week's.
	d.w = { [weekStart] = { l = 600, g = 0, u = 0, k = { [20023] = 1 }, x = {} }, [weekStart - WK] = { l = 7200, g = 2, u = 0, k = { [20034] = 5 }, x = {} } }
	T.Refresh()
	check(saw(p.week.title:GetText()) == "La settimana scorsa" and columnRow(p.week, "Ore di ascolto").right:GetText() == "2 h" and columnRow(p.week, "Weapon Crusader"),
		"a week nearly empty: last week's: " .. columnText(p.week))
	check(has(saw(table.concat(columnRow(p.week, "Ore di ascolto").tip, "\n")), "Questa settimana è quasi vuota (10 min, 1 richiesta contata): qui c'è la scorsa."), "and why, on hover")
	d.w = {}
	T.Refresh()
	check(not p.week.title:IsShown() and not p.week.rows[1]:IsShown(), "nothing counted: the week is not drawn")

	-- «I tuoi servizi», from the service log; the median from S.TipMedian.
	c.services = {
		{ at = weekStart - 86400, s = 20034, e = "Enchant Weapon - Crusader", m = 150000, mats = "own", v = 128000, t = 22000 },
		{ at = mock.now - 7200, s = 20023, e = "Enchant Boots - Greater Agility", m = 30000, mats = "own", v = 24000, c = 20000, t = 6000 },
		{ at = mock.now - 60, s = 20023, e = "Enchant Boots - Greater Agility", m = 5000, r = { [DREAM] = 8 }, mats = "client", v = 0, c = 0, t = 5000 },
	}
	T.Refresh()
	check(columnText(p.log) == "1 minuto fa · Boots Greater Agility | 50s · mancia +50s\n2 ore fa · Boots Greater Agility | 3g · mancia +60s\n3 giorni fa · Weapon Crusader | 15g · mancia +2g 20s",
		"the last services: when, the enchant, received, the tip:\n" .. columnText(p.log))
	check(S.TipMedian() == 6000 and saw(p.summary.text:GetText()) == "Servizi: 2 questa settimana, 3 in tutto · ricevuti 18g 50s · mancia mediana " .. ns.Signed(S.TipMedian()),
		"one summary line, the median the reply's: " .. tostring(p.summary.text:GetText()))
	check(has(saw(table.concat(p.summary.tip, "\n")), "Questa settimana: 2, ricevuti 3g 50s."), "its tooltip")
	check(has(saw(table.concat(p.log.rows[2].tip, "\n")), "ricevuti 3g · tuoi materiali: valore di mercato 2g 40s, pagati 2g · mancia +60s"), "a service in full on hover")
	c.services[3] = nil
	T.Refresh()
	check(S.TipMedian() == nil and saw(p.summary.text:GetText()) == "Servizi: 1 questa settimana, 2 in tutto · ricevuti 18g · mancia mediana: dal terzo servizio", "before three services: " .. tostring(p.summary.text:GetText()))
	ns.SetLanguage("en")
	T.Refresh()
	check(saw(p.summary.text:GetText()) == "Services: 1 this week, 2 in all · received 18g · median tip: from your third service" and has(saw(p.log.rows[1].left:GetText()), "2 hours ago · Boots Greater Agility"),
		"in English: " .. tostring(p.summary.text:GetText()))
	ns.SetLanguage("it")
	c.services = nil
	T.Refresh()
	check(not p.log.title:IsShown() and not p.log.rows[1]:IsShown() and not p.summary:IsShown(), "no service yet: neither the list nor its totals")
	-- «Cerco un incantamento»: the panel on its buyer's tab.
	check(saw(p.buyer:GetText()) == "Cerco un incantamento", "the buyer's button")
	p.buyer:Click()
	check(S.frame:IsShown() and S.Mode() == "buyer", "it opens the panel on «Cerco un incantamento»")
	S.mode = nil
	S.frame:Hide()

	-- /ac services, /ac help all, /ac ench, combat.
	T.Select("today")
	T.frame:Hide()
	ns.Command("services")
	check(T.frame:IsShown() and T.tab == "services", "/ac services too")
	ns.Command("ench")
	check(S.frame:IsShown() and T.tab == "services", "/ac ench still opens the panel")
	S.frame:Hide()
	mock.printed = {}
	ns.Command("help all")
	local helpLine
	for _, l in ipairs(mock.printed) do if has(l, "/ac servizi") then helpLine = saw(l) end end
	check(helpLine == "  /ac servizi — la scheda Servizi: le richieste di incantamento adesso, la settimana contata, i tuoi servizi", "/ac help all lists it: " .. tostring(helpLine))
	check(has(mock.printed[2], "Oggi, Mercato, Professioni, Compravendita, Artigiani"), "and the terminal's tabs: " .. tostring(mock.printed[2]))
	T.frame:Hide()
	combat = true
	mock.printed = {}
	check(not T.ShowTab("services") and not T.frame:IsShown() and has(mock.printed[1], "fuori dal combattimento"), "in combat it does not open")
	combat = false
	check(#mock.chatSent == 0, "nothing sent")

	-- Back as it was.
	AzerothCapitalDB.characters[ME].demand = savedDemand
	resting = false
	T.Select("today")
	T.frame:Hide()
	reset()
end

-- ------------------------------- a service over several trades
-- The materials in one trade, the enchant in the next, the payment (money
-- or an item) in a third: one service, worked out from the trades with
-- the same player kept in memory (20 minutes before, 10 after), updated in
-- place. Then the right click's corrections from the terminal.

do
	reset()
	c.services, c.servicesRemoved, c.fees = nil, nil, nil
	S.sessions = {}
	bags[DREAM] = 10
	S.funnel = { n = 0, p = 0, s = 0, o = 0, c = 0 }
	-- An item given as a tip that only a merchant buys, and a piece of gear.
	local GIFT, GEAR = 990911, 990912
	mock.itemInfo[GIFT] = { "Dono del Cliente", 1, 20, 0, 1, 1234, 7, 0, 0 }
	mock.itemInfo[GEAR] = { "Elmo del Cliente", 2, 40, 0, 1, 500, 4, 0, 0, "INVTYPE_HEAD" }
	mock.cachedItems[GIFT], mock.cachedItems[GEAR] = true, true
	local ORB_NET = ns.CraftQueue.NetOfCut(40000, 500)
	local DREAM_NET = ns.CraftQueue.NetOfCut(3000, 500)
	check(S.ItemValue(GIFT) == 1234 and S.ItemValue(ORB) == ORB_NET and ORB_NET == 38000 and S.ItemValue(GEAR) == 500,
		"an item's value: a merchant's price, the auction's after the cut: " .. tostring(S.ItemValue(ORB)))
	local offer = ns.Disenchant.CraftOffer
	ns.Disenchant.CraftOffer = function(id) if id == GEAR then return { unit = 50000 } end return nil end
	check(S.ItemValue(GEAR) == 50000 and S.ItemValue(GIFT) == 1234, "gear the enchanter can disenchant: what disenchanting it gives, when more")
	ns.Disenchant.CraftOffer = function() return { unit = 10 } end
	check(S.ItemValue(GIFT) == 1234, "and never less than its sale")
	ns.Disenchant.CraftOffer = offer

	local function done(money)
		if money then mock.trade.targetMoney = money end
		mock.fire("TRADE_MONEY_CHANGED")
		mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
		mock.fire("TRADE_CLOSED")
	end
	local function enchant(name)
		put(7, { id = BOOTS, n = 1, ench = name or "Enchant Boots - Greater Agility" })
	end
	local T0 = mock.now

	-- 1. Three trades: the materials, the enchant, the money.
	trade("LF +7 agi boots", "Tizio-Realm")
	openTrade("Tizio")
	put(1, { id = DREAM, n = 8 })
	done()
	check(#services() == 0, "the materials alone: no service yet")
	mock.now = T0 + 120
	openTrade("Tizio")
	enchant()
	done()
	local e = services()[1]
	check(#services() == 1 and e.mats == "client" and e.r and e.r[DREAM] == 8 and e.m == 0 and e.v == 0 and e.c == 0 and e.t == 0 and e.u == nil,
		"the enchant's trade: the materials of the trade before are the client's: " .. tostring(e and e.mats))
	check(e.id == string.format("%d-%d", T0 + 120, 20023), "a stable id from the time and the spell: " .. tostring(e.id))
	check(rowOf("Tizio").served and S.funnel.c == 1, "the row served, one service in the funnel")
	mock.now = T0 + 400
	openTrade("Tizio")
	done(5000)
	check(#services() == 1 and services()[1] == e and e.m == 5000 and e.t == 5000 and e.mats == "client" and e.u == T0 + 400,
		"the money after: the same record, updated in place, with u: " .. tostring(e.m) .. " " .. tostring(e.u))
	check(S.funnel.c == 1 and e.id == string.format("%d-%d", T0 + 120, 20023), "still one service in the funnel, the same id")
	check(saw(S.ServiceLine(e)) == "ricevuti 50s e materiali · materiali tutti del cliente · mancia +50s", "its line: " .. S.ServiceLine(e))

	-- 2. An item as the tip, after: ti, tv, the tip with it.
	mock.now = T0 + 4000
	openTrade("Caio")
	put(1, { id = DREAM, n = 8 })
	done()
	mock.now = mock.now + 60
	openTrade("Caio")
	enchant()
	done()
	mock.now = mock.now + 60
	openTrade("Caio")
	put(1, { id = GIFT, n = 2 })
	put(2, { id = ORB, n = 1 })
	done()
	e = services()[2]
	local tv = 2 * 1234 + ORB_NET
	check(#services() == 2 and e.mats == "client" and e.m == 0 and e.ti and e.ti[GIFT] == 2 and e.ti[ORB] == 1 and e.tv == tv and e.t == tv and e.u == mock.now,
		"an item given after: a tip in items, and its value in the tip: " .. tostring(e.tv))
	check(has(saw(S.ServiceLine(e)), "oggetti in mancia: " .. ns.Coins(tv)), "said in its line: " .. S.ServiceLine(e))
	check(has(saw(table.concat(S.FunnelTip(), "\n")), " · mancia in oggetti " .. ns.Coins(tv)), "and in the totals")
	ns.SetLanguage("en")
	check(has(saw(S.ServiceLine(e)), "items as a tip: " .. ns.Coins(tv)), "in English: " .. S.ServiceLine(e))
	ns.SetLanguage("it")

	-- 3. The money before the service counts; another player's trade is
	-- not attached.
	mock.now = T0 + 8000
	openTrade("Sempronio")
	put(1, { id = DREAM, n = 8 })
	done(7000)
	mock.now = mock.now + 90
	openTrade("Sempronio")
	enchant()
	done(0)
	e = services()[3]
	check(e.m == 7000 and e.mats == "client" and e.t == 7000 and e.u == nil, "money in the trade before: counted: " .. tostring(e.m))
	mock.now = mock.now + 30
	openTrade("Mevio")
	put(1, { id = DREAM, n = 3 })
	done(3000)
	check(#services() == 3 and e.m == 7000 and e.u == nil and e.r[DREAM] == 8, "another player's trade: not attached")

	-- 4. Outside the windows: the materials 20 minutes and a second before,
	-- the money 10 minutes and a second after.
	mock.now = T0 + 12000
	openTrade("Filano")
	put(1, { id = DREAM, n = 8 })
	done(2000)
	mock.now = mock.now + S.BEFORE + 1
	openTrade("Filano")
	enchant()
	done(30000)
	e = services()[4]
	check(e.mats == "own" and e.r == nil and e.m == 30000 and e.v == GREATER_AGI and e.t == 30000 - GREATER_AGI, "the materials too long before: not the client's: " .. tostring(e.mats))
	mock.now = mock.now + S.AFTER + 1
	openTrade("Filano")
	done(5000)
	check(#services() == 4 and e.m == 30000 and e.u == nil, "the money too long after: not attached")
	-- Within them, to the second.
	mock.now = T0 + 16000
	openTrade("Filano")
	put(1, { id = DREAM, n = 8 })
	done()
	mock.now = mock.now + S.BEFORE
	openTrade("Filano")
	enchant()
	done(1000)
	e = services()[5]
	check(e.mats == "client" and e.m == 1000, "20 minutes before, to the second: counted")
	mock.now = mock.now + S.AFTER
	openTrade("Filano")
	done(500)
	check(e.m == 1500 and e.u == mock.now, "10 minutes after, to the second: attached")

	-- 5. Part of the materials: mixed, own value only for the rest; the
	-- rest paid back after: the client's.
	mock.now = T0 + 20000
	openTrade("Calpurnio")
	put(1, { id = DREAM, n = 5 })
	done()
	mock.now = mock.now + 60
	openTrade("Calpurnio")
	enchant()
	done(12000)
	e = services()[6]
	check(e.mats == "mixed" and e.r[DREAM] == 5 and e.v == 3 * 3000 and e.t == 12000 - 9000 and e.ti == nil, "part of the materials: mixed, your value for the 3 missing: " .. tostring(e.v))
	mock.now = mock.now + 60
	openTrade("Calpurnio")
	put(1, { id = DREAM, n = 3 })
	done()
	check(e.mats == "client" and e.r[DREAM] == 8 and e.v == 0 and e.c == 0 and e.t == 12000 and e.ti == nil and e.u == mock.now, "the materials paid back after: the client's: " .. tostring(e.mats))
	-- More than one cast: the rest is a tip in items; given back, nothing.
	mock.now = T0 + 24000
	openTrade("Gaio")
	put(1, { id = DREAM, n = 10 })
	done()
	mock.now = mock.now + 60
	openTrade("Gaio")
	enchant()
	done(1000)
	e = services()[7]
	check(e.r[DREAM] == 8 and e.ti and e.ti[DREAM] == 2 and e.tv == 2 * DREAM_NET and e.t == 1000 + 2 * DREAM_NET, "beyond one cast: a tip in items: " .. tostring(e.tv))
	mock.now = mock.now + 60
	openTrade("Gaio")
	mock.trade.player[1] = { id = DREAM, n = 2 }
	mock.fire("TRADE_PLAYER_ITEM_CHANGED")
	done()
	check(e.r[DREAM] == 8 and e.ti == nil and e.tv == nil and e.t == 1000 and e.u == mock.now, "the two given back: no tip in items")

	-- 6. Two services for the same player: a later trade goes to the most
	-- recent.
	mock.now = T0 + 28000
	openTrade("Lucio")
	enchant()
	done(5000)
	mock.now = mock.now + 60
	openTrade("Lucio")
	enchant("Enchant Boots - Greater Stamina")
	done(6000)
	mock.now = mock.now + 60
	openTrade("Lucio")
	done(1000)
	local a, b = services()[8], services()[9]
	check(a.s == 20023 and a.m == 5000 and a.u == nil and b.s == 20020 and b.m == 7000 and b.u == mock.now, "the payment to the most recent service: " .. tostring(a.m) .. " " .. tostring(b.m))
	-- The materials of the second, given after the first: the second's.
	mock.now = T0 + 32000
	openTrade("Tullio")
	put(1, { id = DREAM, n = 8 })
	done()
	mock.now = mock.now + 60
	openTrade("Tullio")
	enchant()
	done(2000)
	mock.now = mock.now + 60
	openTrade("Tullio")
	put(1, { id = ILLUSION, n = 5 })
	put(2, { id = SHARD, n = 2 })
	done()
	a = services()[10]
	check(a.ti and a.ti[ILLUSION] == 5 and a.u == mock.now, "items the first enchant does not use: its tip, for now")
	mock.now = mock.now + 60
	openTrade("Tullio")
	put(7, { id = BOOTS, n = 1, ench = "Enchant Chest - Greater Stats" })
	done(3000)
	b = services()[11]
	check(b.s == 20025 and b.mats == "client" and b.r[ILLUSION] == 5 and b.r[SHARD] == 2 and b.m == 3000, "the second enchant's materials: its own: " .. tostring(b.mats))
	check(a.ti == nil and a.tv == nil and a.t == 2000 and a.m == 2000, "and no longer the first one's tip")

	-- Saved: no name; the session in memory only.
	local saved = mock.serialize("AzerothCapitalDB", AzerothCapitalDB)
	for _, word in ipairs({ "Tizio", "Caio", "Sempronio", "Mevio", "Filano", "Calpurnio", "Gaio", "Lucio", "Tullio", "Realm" }) do
		check(not has(saved, word), "no partner's name in the saved variables: " .. word)
	end
	check(S.sessions.Tullio and #S.sessions.Tullio.trades == 4, "the trades kept in this file's memory")
	-- Its caps: 10 trades a partner, 20 partners, 60 minutes.
	for i = 1, 12 do S.NoteTrade("Cap", { items = {}, money = i }, mock.now) end
	check(#S.sessions.Cap.trades == 10 and S.sessions.Cap.trades[1].money == 3, "10 trades a partner")
	for i = 1, 25 do S.NoteTrade("P" .. i, { items = {}, money = 1 }, mock.now + i) end
	local n = 0
	for _ in pairs(S.sessions) do n = n + 1 end
	check(n == 20 and S.sessions.P25 and not S.sessions.Cap, "20 partners, the oldest go")
	S.PruneSessions(mock.now + 25 + 3601)
	check(next(S.sessions) == nil, "and nothing after 60 minutes")

	-- 7. A service corrected or taken off the log goes on so with the
	-- trades after it.
	mock.now = T0 + 40000
	openTrade("Elio")
	enchant()
	done(30000)
	e = services()[12]
	check(e.mats == "own" and e.t == 30000 - GREATER_AGI, "own materials")
	S.FixService(e)
	check(e.mats == "client" and e.v == nil and e.c == nil and e.t == 30000 and e.fix == true and e.u == mock.now, "corrected: the client's materials, the tip all the money")
	mock.now = mock.now + 60
	openTrade("Elio")
	done(1000)
	check(e.mats == "client" and e.v == nil and e.t == 31000 and e.m == 31000 and e.fix, "a payment after: the correction stays: " .. tostring(e.t))
	S.RemoveService(e)
	check(#services() == 11 and c.servicesRemoved[e.id] == mock.now, "taken off the log, its id kept for the app")
	mock.now = mock.now + 60
	openTrade("Elio")
	done(1000)
	check(#services() == 11, "a trade after: nothing comes back")

	check(#mock.chatSent == 0, "nothing sent")
	c.services, c.servicesRemoved = nil, nil
	S.sessions = {}
	reset()
end

-- ------------------------------------ correcting a service in game

do
	reset()
	local T = ns.Terminal
	c.services = {
		{ at = mock.now - 7200, s = 20023, e = "Enchant Boots - Greater Agility", m = 0, mats = "own", v = 24000, c = 20000, t = -24000 },
		{ at = mock.now - 3600, s = 20023, e = "Enchant Boots - Greater Agility", m = 5000, ti = { [ORB] = 1 }, tv = 38000, mats = "own", v = 24000, t = 19000 },
		{ at = mock.now - 3600, s = 20023, e = "Enchant Boots - Greater Agility", m = 100, mats = "client", v = 0, c = 0, t = 100 },
	}
	-- Saved before ids: theirs in the log's order, the same the app derives.
	S.OnLogin()
	local id1, id2 = string.format("%d-20023", mock.now - 3600), string.format("%d-20023-2", mock.now - 3600)
	check(c.services[1].id == string.format("%d-20023", mock.now - 7200) and c.services[2].id == id1 and c.services[3].id == id2, "ids for the services logged before them: " .. tostring(c.services[3].id))
	if T.frame then T.frame:Hide() end
	ns.Command("servizi")
	local p = T.panes.services
	T.Refresh()
	-- The newest first: the client's, the one with the item, the own one.
	local b = p.log.rows[2]
	check(has(saw(b.right:GetText()), "mancia +1g 90s") and has(saw(table.concat(b.tip, "\n")), "oggetti in mancia: 3g 80s") and has(table.concat(b.tip, "\n"), "Clic destro"),
		"the tip with the item, said on hover: " .. tostring(b.right:GetText()))
	check(has(saw(table.concat(p.summary.tip, "\n")), "Mancia in oggetti: 3g 80s (1 servizio)"), "the summary's tooltip: the tip in items")
	b.OnClick(b, "RightButton")
	check(S.pickFrame:IsShown() and S.pick.anchor == b and saw(S.pickFrame.items[1].text:GetText()) == "I materiali erano del cliente"
		and saw(S.pickFrame.items[2].text:GetText()) == "Togli dal registro" and not S.pickFrame.items[3]:IsShown(), "its right click: two entries")
	check(saw(S.pickFrame.title:GetText()) == "Boots Greater Agility", "titled with the enchant")
	S.pickFrame.items[1]:Click()
	local e = c.services[2]
	check(not S.pickFrame:IsShown() and e.mats == "client" and e.v == nil and e.c == nil and e.t == 5000 + 38000 and e.fix == true and e.u == mock.now and e.id == id1,
		"«I materiali erano del cliente»: no own materials, the tip all the money and the items: " .. tostring(e.t))
	check(has(saw(S.ServiceLine(e)), "materiali tutti del cliente") and has(S.ServiceLine(e), "corretto da te"), "said: " .. S.ServiceLine(e))
	check(has(p.log.rows[2].right:GetText(), "mancia +4g 30s"), "the tab drawn again: " .. tostring(p.log.rows[2].right:GetText()))
	p.log.rows[2].OnClick(p.log.rows[2], "RightButton")
	check(saw(S.pickFrame.items[1].text:GetText()) == "Togli dal registro" and not S.pickFrame.items[2]:IsShown(), "the client's already: only «Togli dal registro»")
	ns.SetLanguage("en")
	S.RefreshPick()
	check(saw(S.pickFrame.items[1].text:GetText()) == "Remove from the log", "in English")
	ns.SetLanguage("it")
	S.pickFrame.items[1]:Click()
	check(#c.services == 2 and c.services[1].id ~= id1 and c.services[2].id ~= id1 and c.servicesRemoved[id1] == mock.now, "«Togli dal registro»: gone, its id kept: " .. tostring(c.servicesRemoved and c.servicesRemoved[id1]))
	-- The own one: the menu from the tab, then the correction in English.
	ns.SetLanguage("en")
	T.Refresh()
	local last = p.log.rows[2]
	last.OnClick(last, "RightButton")
	check(saw(S.pickFrame.items[1].text:GetText()) == "The materials were the client's", "in English: " .. tostring(S.pickFrame.items[1].text:GetText()))
	S.pickFrame.items[1]:Click()
	check(c.services[1].mats == "client" and c.services[1].t == 0, "corrected")
	ns.SetLanguage("it")
	-- A new id never takes one taken off the log.
	local again = S.Log({ at = mock.now - 3600, s = 20023, e = "x", m = 1, mats = "own" })
	check(again.id ~= id1 and again.id == string.format("%d-20023-3", mock.now - 3600), "a new id never one taken off: " .. tostring(again.id))
	-- servicesRemoved: kept 30 days, pruned at login.
	c.servicesRemoved["1-0"] = mock.now - 30 * 86400 - 1
	S.OnLogin()
	check(c.servicesRemoved["1-0"] == nil and c.servicesRemoved[id1] == mock.now, "after 30 days an id taken off goes")
	c.servicesRemoved[id1] = mock.now - 31 * 86400
	S.OnLogin()
	check(c.servicesRemoved == nil, "the table with its last one")
	-- Saved: services with id, ti, tv, u, fix; servicesRemoved by id and time.
	S.RemoveService(again)
	local saved = mock.serialize("x", { services = c.services, servicesRemoved = c.servicesRemoved })
	check(has(saved, '["fix"] = true') and has(saved, '["id"] = "') and has(saved, '["servicesRemoved"] = {'), "the saved fields:\n" .. saved)
	-- The menu goes with the terminal.
	p.log.rows[1].OnClick(p.log.rows[1], "RightButton")
	T.frame.OnHide(T.frame)
	check(not S.pickFrame:IsShown(), "the menu goes with the terminal")
	T.Select("today")
	T.frame:Hide()
	c.services, c.servicesRemoved = nil, nil
	reset()
end

-- ------------------------------------------------- «Invita» and «Saluta»
-- One click invites the player who asked, only on a request the character
-- can answer; when they join, the greeting for the group is written in
-- the chat box (never sent): at once standing still out of combat with no
-- chat box open, otherwise «Saluta» writes it and a message says they
-- joined; not leading a group: the button is off and nothing is called.

do
	reset()
	local invited, members, leader, speed, typing = {}, {}, true, 0, nil
	C_PartyInfo = { InviteUnit = function(name) invited[#invited + 1] = name end }
	function UnitInParty(name) return members[name] == true end
	function UnitInRaid(name) if mock.group == "raid" and members[name] then return 1 end return nil end
	function UnitIsGroupLeader(unit) return unit == "player" and leader end
	function UnitIsGroupAssistant() return false end
	function GetUnitSpeed() return speed end
	function GetRealZoneText() return "Stormwind City" end
	function GetSubZoneText() return "Trade District" end
	ChatFrameUtil.GetActiveWindow = function() return typing end
	mock.group = nil
	local function buttonOf(name)
		S.Refresh()
		for _, b in ipairs(S.frame.rows) do
			local r = rawget(b, "row")
			if r and r.name == name then return b end
		end
	end
	trade("LF +7 agi boots", "Inv-Realm")
	local row, b = rowOf("Inv"), buttonOf("Inv")
	check(S.CanInvite(row) and b and b.invite:IsShown() and b.invite:GetText() == "Invita" and b.invite:IsEnabled(), "an enchant the character knows: «Invita», on")
	check(S.CanInvite({ generic = true }) and not S.CanInvite({ generic = true, unknownAsk = { slot = "boots" } }) and not S.CanInvite({ spell = 20023, served = true }),
		"a generic ask may be invited; one marked for an enchant not known, or served, may not")
	-- The click: the game's invite, nothing written, nothing sent.
	mock.chatOpened = {}
	check(b.invite:Click() and invited[1] == "Inv-Realm" and row.invited and #mock.chatOpened == 0, "one click invites the player who asked, by their name with the realm")
	b = buttonOf("Inv")
	check(b.invite:GetText() == "Invitato" and has(saw(b.head:GetText()), "invitato"), "the row says «invitato»: " .. tostring(b.head:GetText()))
	-- Someone else joining changes nothing.
	mock.group, members.Other = "party", true
	mock.fire("GROUP_ROSTER_UPDATE")
	check(not row.joined and #mock.chatOpened == 0, "another player joining: nothing")
	-- They join, standing still out of combat: the greeting, written for the group.
	members["Inv-Realm"] = true
	mock.fire("GROUP_ROSTER_UPDATE")
	local w = mock.chatOpened[1]
	check(row.joined and w and saw(w.text) == "/p Hi, welcome! Enchant Boots - Greater Agility. With your materials: tip as you like. With mine: at least 2g 40s + tip. I'm at Trade District, Stormwind City. When you're close, open a trade and put the item in the bottom slot.",
		"they joined: the greeting written in the group's chat box: " .. tostring(w and w.text))
	check(#mock.chatSent == 0, "never sent")
	b = buttonOf("Inv")
	check(b.invite:GetText() == "Saluta" and b.invite:IsEnabled() and has(saw(b.head:GetText()), "nel gruppo"), "the row: «nel gruppo», «Saluta»")
	mock.fire("GROUP_ROSTER_UPDATE")
	check(#mock.chatOpened == 1, "once: the next change of the group writes nothing more")
	check(b.invite:Click() and #mock.chatOpened == 2 and has(mock.chatOpened[2].text, "/p Hi, welcome!"), "«Saluta» writes it again")
	-- Moving, typing or in combat when they join: no chat box, a message and «Saluta».
	for _, case in ipairs({ { "Mover", function() speed = 7 end }, { "Typer", function() typing = {} end }, { "Fighter", function() combat = true end } }) do
		trade("LF crusader", case[1])
		check(S.Invite(rowOf(case[1])), case[1] .. ": invited")
		case[2]()
		local n, way = #mock.chatOpened, nil
		S.alertWay = nil
		members[case[1]] = true
		mock.fire("GROUP_ROSTER_UPDATE")
		way = S.alertWay
		speed, typing, combat = 0, nil, false
		check(rowOf(case[1]).joined and #mock.chatOpened == n and way ~= nil, case[1] .. ": no chat box opened by itself, a message instead")
		local bb = buttonOf(case[1])
		check(bb and bb.invite:GetText() == "Saluta" and bb.invite:Click() and #mock.chatOpened == n + 1, case[1] .. ": «Saluta» writes it")
	end
	-- In a raid: to the raid. A generic ask in Italian: what they need, in Italian.
	mock.group = "raid"
	trade("cerco incantatore", "Cliente")
	check(S.Invite(rowOf("Cliente")), "a generic ask: invited")
	members.Cliente = true
	mock.fire("GROUP_ROSTER_UPDATE")
	w = mock.chatOpened[#mock.chatOpened]
	check(w and saw(w.text) == "/ra Ciao, benvenuto! Che incantamento ti serve? Sono a Trade District, Stormwind City.", "in a raid, to the raid; in the request's language: " .. tostring(w and w.text))
	-- Not leading the group: off, and nothing is called.
	leader = false
	trade("LF +7 agi boots", "Late")
	local n = #invited
	b = buttonOf("Late")
	check(b.invite:IsShown() and not b.invite:IsEnabled() and not b.invite:Click() and not S.Invite(rowOf("Late")) and #invited == n, "not leading the group: «Invita» off, no invite")
	check(select(2, S.InviteRoom()) == "Non guidi il gruppo: invita chi lo guida.", "and why")
	leader = true
	mock.group, mock.groupSize = "party", 5
	check(not S.InviteRoom() and select(2, S.InviteRoom()) == "Il gruppo è pieno.", "a full party: off")
	mock.groupSize = nil
	-- No place known: the greeting goes without it.
	GetRealZoneText, GetSubZoneText = nil, nil
	check(S.GreetText({ generic = true }, "en") == "Hi, welcome! Which enchant do you need?", "no place: the greeting without it")
	-- The game without C_PartyInfo: the old InviteUnit.
	C_PartyInfo = nil
	local old
	function InviteUnit(name) old = name end
	mock.group = nil
	trade("LF +7 agi boots", "Oldway")
	check(S.Invite(rowOf("Oldway")) and old == "Oldway", "the old InviteUnit on a client without C_PartyInfo")
	InviteUnit, UnitInParty, UnitInRaid, UnitIsGroupLeader, UnitIsGroupAssistant, GetUnitSpeed = nil, nil, nil, nil, nil, nil
	ChatFrameUtil.GetActiveWindow = nil
	mock.group = nil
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

-- ---------------------- where the game blocks what an addon writes in chat
do
	local S, U = ns.Services, ChatFrameUtil
	local wrote, copied
	ChatFrameUtil = { OpenChat = function(t) wrote = t end, SendTellWithMessage = function(who, t) wrote = who .. ": " .. t end }
	local copy = ns.Items.Copy
	ns.Items.Copy = function(t) copied = t return true end
	mock.chatLockdown = nil
	check(S.OpenWhisper("Liraen", "hello") and wrote == "Liraen: hello" and copied == nil, "anywhere else: written in the chat box")
	wrote, mock.chatLockdown = nil, true
	check(S.OpenWhisper("Liraen", "hello") and wrote == nil and copied == "/w Liraen hello", "a battleground or a raid boss: the whole line to copy: " .. tostring(copied))
	check(S.OpenChat("/p hello") and wrote == nil and copied == "/p hello", "the group's line as well")
	check(S.MayOpenChat() == false, "and nothing opens by itself")
	mock.chatLockdown, ns.Items.Copy, ChatFrameUtil = nil, copy, U
end

io.write(string.format("services tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
