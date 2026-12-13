-- Azeroth Capital — enchanting services: the requests in chat this
-- character can fulfil, in one panel, and a hand at the trade window.
--
--   Radar    the chat channels (Trade, General, LookingForGroup, any other),
--            whispers, say and yell are read for a request for an enchant,
--            in English and Italian: a link to an enchant (its spell, its
--            enchant link, or the recipe item that teaches it), a generic
--            ask («LF enchanter», «cerco incantatore») or a slot and a stat
--            with an optional number («+7 agi boots», «tempra sui
--            bracciali»). Other enchanters' advertisements are left out
--            (LFW, WTS, «offro», «vendo», a list of enchants), and so are the
--            player's own messages. A request is matched with the enchants
--            this character knows (`characters[guid].recipes` and
--            `effects`, which the profession window records): a number
--            picks the rank whose description (C_Spell.GetSpellDescription)
--            says it, no number the highest rank known; a generic ask is
--            kept as it is. Nothing is read while the game locks chat for
--            addons (C_ChatInfo.InChatMessagingLockdown) or one of its addon
--            restrictions other than combat's is on (C_RestrictedActions,
--            as Sessions.lua); a value the game keeps secret is left out.
--   Panel    «Richieste di incantamento»: who asks and how long ago, the
--            request, the enchant matched, the materials (held or missing,
--            at today's prices: Crafting.lua's one valuation) and the price
--            by the project's rule, never a typed figure: with the client's
--            materials a tip, with the player's at least what they are
--            worth plus the tip; the tip is the median of the player's own
--            past tips from three services on. «Rispondi» writes a short
--            whisper in the chat box and «Prepara annuncio» a line for the
--            Trade channel: the player presses Enter. It opens by itself
--            for a new request when the option is on (by default for a
--            character with Enchanting), never in combat (after it).
--   Trade    with a player who asked, one line under the trade window: what
--            they asked and the materials they put in against the recipe's.
--            A completed trade whose enchant slot carries an enchantment is
--            logged as a service of the character (`services`): when, the
--            enchant, the money, the materials received, whose materials
--            they were and the tip. Never the other player's name.
--
-- The addon never sends a chat message, never trades and never casts: each
-- of those stays the player's own key press or click. The requests and the
-- names of who sent them live in this file's memory only (the reply needs
-- the name), never in the saved variables; they go after 15 minutes.

local _, ns = ...
local S = { list = {}, offset = 0 }
ns.Services = S

local function T(it, en) return ns.T(it, en) end
-- A text in the language of the request ("it", "en"), else the addon's.
local function TL(lang, it, en)
	if lang == "it" then return it end
	if lang == "en" then return en end
	return ns.T(it, en)
end
local floor = math.floor

-- The same ask of the same player within DEDUPE seconds is one request; a
-- request goes EXPIRE seconds after it was last seen; KEEP requests at
-- most in memory; LOG services kept per character (the player's own
-- record, kept beyond 30 days); ROWS shown at once.
S.DEDUPE, S.EXPIRE, S.KEEP, S.LOG, S.ROWS = 300, 900, 30, 200, 5

-- What this session saw, for the self-test's note: requests recognised,
-- chat messages skipped under the game's lockdown or restrictions (and
-- why, last), messages with a secret value, the trade's info messages.
S.seen, S.skipped, S.secret = 0, 0, 0
S.infoNames = {}

-- ------------------------------------------------------------ the text

-- Cuts a text to `max` bytes without splitting a letter (UTF-8).
local function cut(s, max)
	s = tostring(s or "")
	if #s <= max then return s end
	local n = max
	while n > 0 do
		local b = s:byte(n + 1)
		if not b or b < 128 or b >= 192 then break end
		n = n - 1
	end
	return s:sub(1, n)
end
S.Cut = cut

-- A text to show or to put in the chat box: no escape sequence, no
-- control character.
local function clean(s)
	return (tostring(s or ""):gsub("|", ""):gsub("%c", " "))
end

-- A chat message as it reads: links as their shown text, no colours or
-- pictures.
function S.Readable(msg)
	local s = tostring(msg or "")
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	s = s:gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", " "):gsub("|A.-|a", " ")
	s = clean(s):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	return cut(s, 255)
end

-- Folded for matching: lower case, accents off, digits apart from the
-- words they touch ("7agi"), punctuation as spaces, one space between
-- words and around the whole («c'è» reads " c e ").
local FOLD = {
	{ "à", "a" }, { "á", "a" }, { "è", "e" }, { "é", "e" }, { "ì", "i" }, { "í", "i" }, { "ò", "o" }, { "ó", "o" }, { "ù", "u" }, { "ú", "u" },
	{ "À", "a" }, { "Á", "a" }, { "È", "e" }, { "É", "e" }, { "Ì", "i" }, { "Í", "i" }, { "Ò", "o" }, { "Ó", "o" }, { "Ù", "u" }, { "Ú", "u" },
}
local function fold(s)
	s = tostring(s or "")
	for _, p in ipairs(FOLD) do s = s:gsub(p[1], p[2]) end
	s = s:lower()
	s = s:gsub("(%d)(%a%a)", "%1 %2"):gsub("(%a)%+", "%1 +")
	s = s:gsub("[^%w%+]", " "):gsub("%+%s+(%d)", "+%1"):gsub("%s+", " ")
	return " " .. s:gsub("^ ", ""):gsub(" $", "") .. " "
end
S.Fold = fold

-- ------------------------------------------------------- the vocabulary
-- Words as fold() leaves them. A request says a slot and a stat; the
-- recipes' names and descriptions are read with the same words.

S.SLOTS = {
	boots = { "boots", "boot", "feet", "stivali", "stivale" },
	bracer = { "bracer", "bracers", "wrist", "wrists", "bracciali", "bracciale", "polsi", "polso" },
	chest = { "chest", "petto", "torso", "pettorale" },
	cloak = { "cloak", "back", "cape", "mantello", "mantella" },
	gloves = { "gloves", "glove", "hands", "guanti", "guanto" },
	weapon = { "weapon", "wep", "weap", "1h", "one hand", "arma", "armi" },
	twohand = { "2h", "2 hand", "two hand", "twohand", "2 hander", "due mani" },
	shield = { "shield", "scudo" },
}
S.STATS = {
	agility = { "agi", "agility", "agilita" },
	strength = { "str", "strength", "forza" },
	stamina = { "stam", "stamina", "tempra", "vigore" },
	intellect = { "int", "intellect", "intel", "intelletto" },
	spirit = { "spi", "spirit", "spirito" },
	stats = { "stats", "stat", "statistiche", "caratteristiche" },
	health = { "health", "hp", "vita", "salute" },
	mana = { "mana" },
	defense = { "defense", "def", "difesa" },
	crusader = { "crusader", "crociato" },
	fiery = { "fiery", "infuocata", "infuocato" },
}
-- A stat that names its slot too.
local IMPLIED = { crusader = "weapon", fiery = "weapon" }

local STAT_OF = {}
for key, words in pairs(S.STATS) do
	for _, w in ipairs(words) do STAT_OF[w] = key end
end

-- Asking for an enchanter (a request with no enchant named).
local GENERIC = {
	" lf ench", " lfm ench", " lf an ench", " lf a ench", " looking for ench", " looking for an ench", " looking for a ench",
	" need ench", " need an ench", " need a ench", " needs ench", " needing ench", " need some ench",
	" wtb ench", " wtb an ench", " wtb a ench", " any ench", " anyone ench", " anybody ench", " is there an ench", " is there any ench",
	" can someone ench", " can anyone ench", " can somebody ench", " someone to ench", " someone who can ench", " who can ench",
	" cerco incant", " cerco un incant", " cerco ench", " cerco un ench", " serve incant", " serve un incant", " serve ench", " serve un ench",
	" servirebbe un incant", " servirebbe incant", " c e un incant", " ce un incant", " c e qualche incant", " qualche incant",
	" qualcuno incant", " qualcuno che incant", " qualcuno mi incant", " qualcuno puo incant", " chi incant", " chi mi incant", " chi puo incant", " chi sa incant",
}
-- Words of a question or a request.
local ASK = {
	" lf ", " lfm ", " need ", " needs ", " needing ", " wtb ", " any ", " anyone ", " anybody ", " someone ", " somebody ", " who ", " can ",
	" pls ", " plz ", " please ", " looking for ", " cerco ", " serve ", " servirebbe ", " qualcuno ", " qualche ", " chi ", " per favore ",
	" mi fai ", " potresti ", " puoi ", " pst ", " pm ", " w me ", " whisper me ", " scrivimi ", " sussurrami ",
}
-- Enchanting named («enchanter», «enchant», «incantatore», «incantamento»).
local ENCH = { " ench", " incant" }
-- Another enchanter offering, whatever else the message says.
local SELLER = {
	" lfw", " lf work", " lfm work", " looking for work", " lf job", " wts ", " selling ", " for sale", " who needs", " who need ",
	" anyone need", " anybody need", " need any ench", " offro ", " vendo ", " in vendita", " cerco lavoro", " chi ha bisogno", " chi vuole", " chi necessita",
}
-- Offering, unless the message also asks.
local SOFT_SELLER = {
	" your mats", " ur mats", " your materials", " tuoi mat", " available", " disponibile", " services", " servizi",
	" tips appreciated", " tip appreciated", " mancia gradita", " free ench", " gratis",
}
-- Words only one of the two languages uses: the reply goes in the
-- language the request was written in.
local ITALIAN, ENGLISH = {}, {}
for _, w in ipairs({ "cerco", "serve", "servirebbe", "mi", "qualcuno", "qualche", "chi", "per", "favore", "ciao", "grazie", "incantatore", "incantamento",
	"incantamenti", "incantare", "incanta", "stivali", "bracciali", "polsi", "petto", "torso", "mantello", "guanti", "arma", "scudo", "agilita", "forza",
	"tempra", "vigore", "intelletto", "spirito", "statistiche", "vita", "salute", "difesa", "crociato", "sui", "sugli", "sul", "su", "un", "una", "il",
	"lo", "gli", "con", "ho", "miei", "materiali", "c", "e", "puoi", "potresti", "fai", "mani", "due" }) do ITALIAN[w] = true end
for _, w in ipairs({ "lf", "lfm", "need", "needs", "wtb", "any", "anyone", "anybody", "someone", "who", "can", "pls", "plz", "please", "looking", "for",
	"my", "the", "and", "on", "to", "enchanter", "enchant", "enchanting", "boots", "bracer", "bracers", "wrist", "chest", "cloak", "back", "gloves",
	"hands", "weapon", "shield", "agility", "strength", "stamina", "intellect", "spirit", "stats", "health", "defense", "crusader", "fiery", "hi",
	"hello", "thanks", "have", "mats", "i", "you", "is", "there" }) do ENGLISH[w] = true end

-- A recipe's rank in its name, where its description is not read yet:
-- the game's order Minor < Lesser < (none) < Greater < Superior < Major.
-- The Italian words are a guess, not read on the client.
local RANKS = { minor = 1, minore = 1, lesser = 2, inferiore = 2, greater = 4, superiore = 4, superior = 5, eccellente = 5, major = 6, maggiore = 6 }

local function any(s, list)
	for _, p in ipairs(list) do
		if s:find(p, 1, true) then return true end
	end
	return false
end

-- The slots, stats and numbers a folded text names, in their order.
local function events(s)
	local ev = {}
	for key, words in pairs(S.SLOTS) do
		for _, w in ipairs(words) do
			local init = 1
			while true do
				local a, b = s:find(" " .. w .. " ", init, true)
				if not a then break end
				ev[#ev + 1] = { kind = "slot", key = key, at = a + 1 }
				init = b
			end
		end
	end
	local tokens = {}
	for at, w in s:gmatch("()(%S+)") do tokens[#tokens + 1] = { at = at, w = w } end
	for i, t in ipairs(tokens) do
		local stat = STAT_OF[t.w]
		if stat then ev[#ev + 1] = { kind = "stat", key = stat, at = t.at } end
		-- A number right after a stat with no stat after it is that stat's
		-- («agilità +7», «agi 7»); otherwise the next stat's («+7 agi»,
		-- «crusader +7 agi»). A bare number counts only beside a stat.
		local before = tokens[i - 1] and STAT_OF[tokens[i - 1].w]
		local after = tokens[i + 1] and STAT_OF[tokens[i + 1].w]
		local plus = t.w:match("^%+(%d+)$")
		local bare = not plus and t.w:match("^(%d+)$")
		if plus or (bare and (before or after)) then
			ev[#ev + 1] = { kind = "num", n = tonumber(plus or bare), at = t.at, suffix = (before ~= nil and after == nil) or nil }
		end
	end
	table.sort(ev, function(x, y)
		if x.at ~= y.at then return x.at < y.at end
		return x.kind < y.kind
	end)
	return ev
end

-- The slot and stat pairs a request names, each with its number: «+7 agi
-- boots and crusader» is { boots, agility, 7 } and { weapon, crusader }.
local function pairsOf(ev)
	local out, slot, stat, n = {}, nil, nil, nil
	local function emit()
		local sl = slot or (stat and IMPLIED[stat])
		if sl and stat then out[#out + 1] = { slot = sl, stat = stat, n = n } end
		slot, stat, n = nil, nil, nil
	end
	for _, e in ipairs(ev) do
		if e.kind == "slot" then
			if slot and stat then emit() end
			if (slot == "weapon" and e.key == "twohand") or (slot == "twohand" and e.key == "weapon") then
				slot = "twohand"
			else
				slot = e.key
			end
		elseif e.kind == "stat" then
			if stat and (slot or IMPLIED[stat]) then emit() end
			stat = e.key
		elseif e.suffix and stat and n == nil then
			n = e.n
		else
			if stat then emit() end
			n = e.n
		end
	end
	emit()
	return out
end

-- What a chat message asks, read alone: { seller, generic, ask, ench,
-- lang ("it", "en" or nil), links = { { spell | item, name } }, asks = {
-- { slot, stat, n } } }. `whisper`: it was written to the player.
function S.Read(msg, whisper)
	if type(msg) ~= "string" then return nil end
	local out = { links = {}, asks = {} }
	local named, profession = 0, false
	for kind, data, shown in msg:gmatch("|H(%a+):([^|]*)|h(.-)|h") do
		local id = tonumber(data:match("^(%d+)"))
		shown = shown:gsub("^%[", ""):gsub("%]$", "")
		local taught = shown:match("^[^:]+:%s*(.+)$")
		if kind == "trade" or kind == "tradeskill" then
			-- Only its owner can link a profession: an enchanter showing theirs.
			profession = true
		elseif kind == "spell" or kind == "enchant" then
			out.links[#out.links + 1] = { spell = id, name = taught or shown }
			named = named + 1
		elseif kind == "item" and taught then
			-- «Formula: Enchant Boots - Minor Agility»: the recipe it teaches.
			out.links[#out.links + 1] = { item = id, name = taught }
			named = named + 1
		end
	end
	-- The words around the links (a link speaks for itself).
	local s = fold(S.Readable((msg:gsub("|H.-|h.-|h", " "))))
	out.generic = any(s, GENERIC)
	out.ask = out.generic or any(s, ASK)
	out.ench = any(s, ENCH)
	local asks = pairsOf(events(s))
	out.seller = profession or any(s, SELLER) or named >= 3 or (not out.ask and (any(s, SOFT_SELLER) or #asks >= 3))
	-- A whisper that names enchanting asks the player.
	if whisper and out.ench and not out.seller then out.generic = true end
	-- A slot and a stat ask when the message asks or is a question, names
	-- enchanting, or is a whisper («LF +7 agi boots», «+7 agi boots?»; not
	-- «these boots have +7 agi»).
	for _, a in ipairs(asks) do
		if out.ask or out.ench or whisper or msg:find("?", 1, true) then out.asks[#out.asks + 1] = a end
	end
	local it, en = 0, 0
	for w in s:gmatch("%S+") do
		if ITALIAN[w] then it = it + 1 end
		if ENGLISH[w] then en = en + 1 end
	end
	out.lang = (it > en and "it") or (en > it and "en") or nil
	return out
end

-- ---------------------------------------------------------- the recipes

-- The text of a spell as the client gives it; nil while it has none yet
-- (C_Spell.GetSpellDescription answers "" until SPELL_TEXT_UPDATE).
local asked = {}
local function description(spell)
	local get = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
	if type(get) ~= "function" then return nil end
	local ok, text = pcall(get, spell)
	if ok and type(text) == "string" and not ns.Secret(text) and text ~= "" then return text end
	if not asked[spell] and C_Spell and type(C_Spell.RequestLoadSpellData) == "function" then
		asked[spell] = true
		pcall(C_Spell.RequestLoadSpellData, spell)
	end
	return nil
end

local recipes = {}

-- The enchant a recipe makes, read from its name and description:
-- { spell, name, key (folded name), slot, stat, nums (every number its
-- texts say), bonus (the largest: the rank's figure), rank (by its name),
-- desc (its description was read), r = reagents }; nil for a recipe that
-- is no enchant the addon recorded.
function S.Recipe(spell)
	local r = recipes[spell]
	if r then return r end
	local rec = ns.db and type(ns.db.effects) == "table" and ns.db.effects[spell]
	if type(rec) ~= "table" then return nil end
	local name = clean(rec.name or ("#" .. tostring(spell)))
	local desc = description(spell)
	local key = fold(name)
	local slot, stat
	for _, e in ipairs(events(key)) do
		if e.kind == "slot" and (slot == nil or e.key == "twohand") then slot = e.key end
		if e.kind == "stat" and stat == nil then stat = e.key end
	end
	local nums, bonus = {}, nil
	if desc then
		local d = fold(desc)
		for _, e in ipairs(events(d)) do
			if e.kind == "slot" and slot == nil then slot = e.key end
			if e.kind == "stat" and stat == nil then stat = e.key end
		end
		for n in desc:gmatch("%d+") do
			n = tonumber(n)
			nums[n] = true
			if not bonus or n > bonus then bonus = n end
		end
	end
	slot = slot or (stat and IMPLIED[stat])
	local rank = 3
	for w in key:gmatch("%S+") do
		if RANKS[w] then rank = RANKS[w] end
	end
	r = { spell = spell, name = name, key = key, slot = slot, stat = stat, nums = nums, bonus = bonus, rank = rank, desc = desc ~= nil, r = type(rec.r) == "table" and rec.r or {} }
	-- Kept once its description is read; read again until then.
	if desc then recipes[spell] = r end
	return r
end

-- The description came: the recipe is read again.
function S.SpellText(spell)
	if spell then recipes[spell] = nil else recipes = {} end
	if S.frame and S.frame:IsShown() and ns.Debounce then ns.Debounce("services", 0.5, S.Refresh) end
end

-- The character's record, read without creating it.
local function charRecord()
	local db = ns.db
	local guid = UnitGUID and UnitGUID("player")
	local c = db and guid and type(db.characters) == "table" and db.characters[guid]
	return type(c) == "table" and c or nil
end

local function enchanting(prof)
	if prof == nil then return true end
	return ns.ProfessionSlug ~= nil and ns.ProfessionSlug(prof) == "enchanting"
end

-- The enchants this character knows.
function S.Known()
	local c = charRecord()
	local effects = ns.db and type(ns.db.effects) == "table" and ns.db.effects or {}
	local out = {}
	for spell in pairs(c and type(c.recipes) == "table" and c.recipes or {}) do
		local rec = effects[spell]
		if type(rec) == "table" and enchanting(rec.prof) then
			local r = S.Recipe(spell)
			if r then out[#out + 1] = r end
		end
	end
	table.sort(out, function(a, b) return a.spell < b.spell end)
	return out
end

-- Whether this character enchants: the profession, or an enchant known.
function S.Enchanter()
	local D = ns.Disenchant
	if D and D.Rank and D.Rank() ~= nil then return true end
	return #S.Known() > 0
end

-- Whether `a` is a higher rank than `b`: the figure its description says,
-- else its name's rank word, else the newer spell.
local function higher(a, b)
	local ab, bb = a.bonus or 0, b.bonus or 0
	if ab ~= bb then return ab > bb end
	if a.rank ~= b.rank then return a.rank > b.rank end
	return a.spell > b.spell
end

-- The known enchant an ask means ({ slot, stat, n }): the rank whose
-- description says the number, without a number the highest known. A
-- weapon's enchant fits a two-hander when it has none of its own. Second
-- value: true when the number could not be checked (descriptions not read
-- yet: the highest rank known among them). nil when none fits.
function S.Match(ask, known)
	known = known or S.Known()
	local exact, loose = {}, {}
	for _, r in ipairs(known) do
		if r.stat == ask.stat then
			if r.slot == ask.slot then
				exact[#exact + 1] = r
			elseif ask.slot == "twohand" and r.slot == "weapon" then
				loose[#loose + 1] = r
			end
		end
	end
	local list = #exact > 0 and exact or loose
	if #list == 0 then return nil end
	local pick, unsure
	if ask.n then
		for _, r in ipairs(list) do
			if r.nums[ask.n] and (not pick or higher(r, pick)) then pick = r end
		end
		if not pick then
			local unread = {}
			for _, r in ipairs(list) do
				if not r.desc then unread[#unread + 1] = r end
			end
			-- Every description read and none says it: a rank not known.
			if #unread == 0 then return nil end
			list, unsure = unread, true
		end
	end
	if not pick then
		for _, r in ipairs(list) do
			if not pick or higher(r, pick) then pick = r end
		end
	end
	return pick, unsure
end

-- The known enchant a text names (a link's, the trade window's): by its
-- name, else by its stat and number when only one fits.
function S.Named(text, known)
	if type(text) ~= "string" or text == "" then return nil end
	known = known or S.Known()
	local key = fold(text)
	for _, r in ipairs(known) do
		if r.key == key then return r end
	end
	-- Part of a name, or a name within the text: only when one fits.
	local part
	for _, r in ipairs(known) do
		if #key > 6 and (r.key:find(key, 1, true) or key:find(r.key, 1, true)) then
			if part then
				part = false
				break
			end
			part = r
		end
	end
	if part then return part end
	local stat, n
	for _, e in ipairs(events(key)) do
		if e.kind == "stat" and not stat then stat = e.key end
		if e.kind == "num" and not n then n = e.n end
	end
	if not (stat and n) then return nil end
	local found
	for _, r in ipairs(known) do
		if r.stat == stat and r.nums[n] then
			if found then return nil end
			found = r
		end
	end
	return found
end

-- The requests a read message makes this character able to answer: {
-- spell, unsure } for each enchant it asks for and is known, or one {
-- generic = true } for an ask with no enchant named. A message naming an
-- enchant not known gives none.
function S.Resolve(read, known)
	local out, seen = {}, {}
	if not read or read.seller then return out end
	known = known or S.Known()
	local function add(r, unsure)
		if r and not seen[r.spell] then
			seen[r.spell] = true
			out[#out + 1] = { spell = r.spell, unsure = unsure or nil }
		end
	end
	for _, l in ipairs(read.links) do
		local r
		for _, k in ipairs(known) do
			if l.spell and k.spell == l.spell then r = k end
		end
		add(r or S.Named(l.name, known))
	end
	for _, a in ipairs(read.asks) do add(S.Match(a, known)) end
	if #out == 0 and read.generic and #read.links == 0 and #read.asks == 0 then out[1] = { generic = true } end
	return out
end

-- -------------------------------------------------- materials and price

local function itemName(id)
	local name = ns.Items and ns.Items.Name and ns.Items.Name(id)
	return clean(name or ("#" .. tostring(id)))
end

local function count(id, bank)
	local get = C_Item and C_Item.GetItemCount
	if type(get) ~= "function" then return 0 end
	local ok, n = pcall(get, id, bank)
	return ok and tonumber(n) or 0
end

-- One cast's materials at today's prices, by the addon's one valuation
-- (Crafting.lua's C.WorthOf on Guard.lua's G.Ask: each reagent at the
-- cheaper of its value at this auction house and a merchant's price, the
-- prices the profession window shows): { cost (nil when one has no
-- price), parts = { { i, n, have, unit, name } }, missing = { { i, n, name,
-- value } }, missingCost, all (held: bags, bank, mail), away (some of it
-- outside the bags), noPrice = { names } }. The cost is what the set is
-- worth, held or not: the least to ask for the player's own materials.
function S.Materials(spell, memo)
	local r = S.Recipe(spell)
	local C, G = ns.CraftQueue, ns.Guard
	if not (r and #r.r > 0 and C and C.WorthOf) then return nil end
	memo = memo or {}
	local held = memo.held
	if not held then
		held = (ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings(true)) or function(id) return count(id, true) end
		memo.held = held
	end
	local list = {}
	for k, x in ipairs(r.r) do
		local id, n = tonumber(x[1]), tonumber(x[2]) or 1
		local m = id and memo[id]
		if id and not m then
			m = G and { G.Ask(id, memo) } or {}
			m.vendor = ns.VendorBuyPrice and ns.VendorBuyPrice(id) or false
			memo[id] = m
		end
		list[k] = { i = id, n = n, ask = m and m[2], buy = m and m.vendor or nil }
	end
	local bps = floor(((G and G.Cut and G.Cut()) or 0.05) * 10000 + 0.5)
	local w = C.WorthOf(nil, nil, bps, 0, nil, 1, #list, function(k)
		local x = list[k]
		return x.n, x.ask, x.buy, nil, 0, x.i
	end)
	local out = { cost = w.cost, parts = {}, missing = {}, missingCost = 0, all = true, away = false, noPrice = {} }
	for k, x in ipairs(list) do
		local unit = w.reagents[k] and w.reagents[k].unit
		local have = tonumber(held(x.i)) or 0
		local name = itemName(x.i)
		out.parts[k] = { i = x.i, n = x.n, have = have, unit = unit, name = name }
		if not unit then out.noPrice[#out.noPrice + 1] = name end
		local short = math.max(0, x.n - have)
		if short > 0 then
			out.all = false
			local value = unit and unit * short or nil
			out.missing[#out.missing + 1] = { i = x.i, n = short, name = name, value = value }
			out.missingCost = (out.missingCost and value) and (out.missingCost + value) or nil
		elseif count(x.i, false) < x.n then
			out.away = true
		end
	end
	return out
end

-- «hai tutto · valore 1g 20s», «mancano: 2 Polvere Strana (40s)».
function S.MaterialsText(m, lang)
	if not m then return TL(lang, "materiali non noti: apri una volta la finestra di Incantamento", "materials not known: open the Enchanting window once") end
	if m.all then
		local text = m.away and TL(lang, "hai tutto (in parte in banca o nella posta)", "you have it all (some in the bank or the mail)") or TL(lang, "hai tutto", "you have it all")
		if m.cost then text = text .. string.format(TL(lang, " · valore %s", " · worth %s"), ns.Coins(m.cost)) end
		return text
	end
	local parts = {}
	for _, x in ipairs(m.missing) do
		parts[#parts + 1] = string.format("%d %s (%s)", x.n, x.name, x.value and ns.Coins(x.value) or TL(lang, "senza prezzo", "no price"))
	end
	return TL(lang, "mancano: ", "missing: ") .. table.concat(parts, ", ")
end

-- The services this character logged.
function S.Services()
	local c = charRecord()
	return c and type(c.services) == "table" and c.services or {}
end

-- The median of the player's own tips, from three services with one on;
-- nil before.
function S.TipMedian()
	local tips = {}
	for _, e in ipairs(S.Services()) do
		local t = type(e) == "table" and tonumber(e.t)
		if t then tips[#tips + 1] = t end
	end
	if #tips < 3 then return nil end
	table.sort(tips)
	local mid = floor(#tips / 2)
	if #tips % 2 == 1 then return tips[mid + 1] end
	return floor((tips[mid] + tips[mid + 1]) / 2)
end

-- «mancia (di solito 50s)» once the player's own services say it, else
-- «mancia libera».
function S.TipText(lang)
	local m = S.TipMedian()
	if m and m > 0 then return string.format(TL(lang, "mancia (di solito %s)", "tip (usually %s)"), ns.Coins(m)) end
	return TL(lang, "mancia libera", "tip as you like")
end

-- The price by the project's rule, never a typed figure: with the client's
-- materials a tip; with the player's, at least what they are worth plus
-- the tip. `m`: S.Materials (nil for a generic ask: the first line only).
function S.PriceLines(m, lang)
	local out = { TL(lang, "Con i tuoi materiali: ", "With your materials: ") .. S.TipText(lang) }
	if m then
		if m.cost then
			out[2] = string.format(TL(lang, "Con i miei: almeno %s + mancia", "With mine: at least %s + tip"), ns.Coins(m.cost))
		else
			out[2] = string.format(TL(lang, "Con i miei: prezzo non noto di %s", "With mine: no price for %s"), table.concat(m.noPrice, ", "))
		end
	end
	return out
end

-- ------------------------------------------------------------- requests

local function shortName(who)
	return (tostring(who or ""):match("^([^%-]+)")) or tostring(who or "")
end

local function own(sender, guid)
	local me = UnitGUID and UnitGUID("player")
	if type(guid) == "string" and guid ~= "" and guid == me then return true end
	local name = UnitName and UnitName("player")
	return type(name) == "string" and shortName(sender) == name
end

-- Why chat is not read now: "chat" (the game locks it for addons), the
-- name of an addon restriction other than combat's, or nil. In combat the
-- game's secret values are left out one by one, as Sessions.lua does.
function S.Blocked()
	local C = C_ChatInfo
	if C and type(C.InChatMessagingLockdown) == "function" then
		local ok, locked = pcall(C.InChatMessagingLockdown)
		if not ok or ns.Secret(locked) or locked then return "chat" end
	end
	local R = C_RestrictedActions
	local types = Enum and Enum.AddOnRestrictionType
	if R and type(R.IsAddOnRestrictionActive) == "function" and type(types) == "table" then
		for name, kind in pairs(types) do
			if name ~= "Combat" then
				local ok, on = pcall(R.IsAddOnRestrictionActive, kind)
				if not ok or ns.Secret(on) or on then return tostring(name) end
			end
		end
	end
	return nil
end

-- A channel by the game's zone channel id (CHAT_MSG_CHANNEL's
-- zoneChannelID, never secret), as the classic client numbers them; the
-- list on Forever (Trade, General, LookingForGroup, a «Trade (Services)»
-- channel) is still to be confirmed on the client. Another channel goes by
-- its base name, as the game gives it.
local ZONE_CHANNELS = {
	[1] = { "Generale", "General" }, [2] = { "Commercio", "Trade" }, [26] = { "Cerca gruppo", "LookingForGroup" },
	[42] = { "Commercio (servizi)", "Trade (Services)" },
}
local EVENT_WHERE = { CHAT_MSG_WHISPER = { "sussurro", "whisper" }, CHAT_MSG_SAY = { "vicino", "say" }, CHAT_MSG_YELL = { "urlo", "yell" } }

local function where(event, zoneChannelID, channelBase, channelIndex)
	local e = EVENT_WHERE[event]
	if e then return T(e[1], e[2]) end
	local z = not ns.Secret(zoneChannelID) and tonumber(zoneChannelID)
	if z and ZONE_CHANNELS[z] then return T(ZONE_CHANNELS[z][1], ZONE_CHANNELS[z][2]) end
	if type(channelBase) == "string" and not ns.Secret(channelBase) and channelBase ~= "" then return cut(clean(channelBase), 24) end
	local i = not ns.Secret(channelIndex) and tonumber(channelIndex)
	return i and (T("canale ", "channel ") .. i) or T("canale", "channel")
end

-- The requests not expired, the newest first.
function S.Active()
	S.Expire()
	local out = {}
	for _, r in ipairs(S.list) do out[#out + 1] = r end
	table.sort(out, function(a, b)
		if a.last ~= b.last then return a.last > b.last end
		return a.n > b.n
	end)
	return out
end

function S.Count()
	return #S.Active()
end

function S.Expire(now)
	now = now or ns.Now()
	for i = #S.list, 1, -1 do
		if now - S.list[i].last > S.EXPIRE then table.remove(S.list, i) end
	end
end

local made = 0

-- Adds a request ({ who, name, key, text, spell | generic, lang, where });
-- second value: whether it is new (not the same ask seen a moment ago).
function S.Add(row, now)
	now = now or ns.Now()
	S.Expire(now)
	for i, r in ipairs(S.list) do
		if r.key == row.key then
			if now - r.last <= S.DEDUPE then
				r.last, r.text, r.where = now, row.text, row.where
				return r, false
			end
			table.remove(S.list, i)
			break
		end
	end
	-- A generic ask beside the same player's specific one adds nothing; a
	-- specific one takes the place of their generic one.
	for i = #S.list, 1, -1 do
		local r = S.list[i]
		if r.name == row.name then
			if row.generic and not r.generic and now - r.last <= S.DEDUPE then
				r.last = now
				return r, false
			elseif not row.generic and r.generic then
				table.remove(S.list, i)
			end
		end
	end
	made = made + 1
	row.n, row.at, row.last = made, now, now
	S.list[#S.list + 1] = row
	while #S.list > S.KEEP do table.remove(S.list, 1) end
	return row, true
end

function S.Dismiss(row)
	for i, r in ipairs(S.list) do
		if r == row then table.remove(S.list, i) break end
	end
	S.Refresh()
end

-- A player served: their requests leave the panel.
function S.Forget(name)
	name = shortName(name)
	for i = #S.list, 1, -1 do
		if S.list[i].name == name then table.remove(S.list, i) end
	end
	S.Refresh()
end

-- The newest request of a player (their specific ask before a generic one).
function S.RowOf(name)
	name = shortName(name)
	local best
	for _, r in ipairs(S.list) do
		if r.name == name and (not best or (best.generic and not r.generic) or (best.generic == r.generic and r.last > best.last)) then best = r end
	end
	return best
end

-- The index of the Trade channel the game numbers for this character, as
-- its own messages say (zone channel 2); nil until one was seen.
S.tradeIndex = nil

-- A chat message: a request this character can answer is listed. Returns
-- the requests added or refreshed (for the tests).
function S.OnChat(event, msg, sender, _, _, _, _, zoneChannelID, channelIndex, channelBase, _, _, guid)
	if event == "CHAT_MSG_CHANNEL" and not ns.Secret(zoneChannelID) and tonumber(zoneChannelID) == 2 and not ns.Secret(channelIndex) and tonumber(channelIndex) then
		S.tradeIndex = tonumber(channelIndex)
	end
	local why = S.Blocked()
	if why then
		S.skipped, S.skipWhy = S.skipped + 1, why
		return nil
	end
	if ns.Secret(msg) or ns.Secret(sender) or ns.Secret(guid) then
		S.secret = S.secret + 1
		return nil
	end
	if type(msg) ~= "string" or type(sender) ~= "string" or sender == "" or own(sender, guid) then return nil end
	if not S.Enchanter() then return nil end
	local read = S.Read(msg, event == "CHAT_MSG_WHISPER")
	local found = S.Resolve(read)
	if #found == 0 then return nil end
	local name, text, at = shortName(sender), S.Readable(msg), where(event, zoneChannelID, channelBase, channelIndex)
	local rows, fresh = {}, false
	for _, f in ipairs(found) do
		local row, new = S.Add({ who = clean(sender), name = name, key = name .. "|" .. tostring(f.spell or "generic"), text = text, spell = f.spell,
			generic = f.generic or nil, unsure = f.unsure, lang = read.lang, where = at })
		rows[#rows + 1] = row
		if new then fresh = true end
	end
	S.seen = S.seen + #rows
	if fresh then S.Notify() else S.Refresh() end
	return rows
end

-- ------------------------------------------------- the chat box, no send

-- Opens the chat box with `text` written in it, never sent: the player
-- presses Enter. The client's ChatFrameUtil (Forever's own UI source); the
-- old global only where the client still has it.
function S.OpenChat(text)
	text = cut(clean(text), 255)
	local U = ChatFrameUtil
	local open = (type(U) == "table" and type(U.OpenChat) == "function" and U.OpenChat) or (type(ChatFrame_OpenChat) == "function" and ChatFrame_OpenChat) or nil
	if not open then return false end
	return (pcall(open, text))
end

-- A whisper to `who` written in the chat box, never sent.
function S.OpenWhisper(who, text)
	who = clean(who)
	local U = ChatFrameUtil
	if type(U) == "table" and type(U.SendTellWithMessage) == "function" then
		return (pcall(U.SendTellWithMessage, who, cut(clean(text), 255)))
	end
	return S.OpenChat("/w " .. who .. " " .. cut(clean(text), 255 - #who - 4))
end

-- The whisper that answers a request, in its language: the enchant and
-- the two prices, or for a generic ask what they need.
function S.ReplyText(row, lang)
	lang = lang or row.lang
	local r = row.spell and S.Recipe(row.spell)
	local parts
	if r then
		parts = { string.format(TL(lang, "Ciao! Posso farti %s.", "Hi! I can do %s."), r.name) }
		for _, l in ipairs(S.PriceLines(S.Materials(row.spell), lang)) do parts[#parts + 1] = l .. "." end
		parts[#parts + 1] = TL(lang, "Aprimi lo scambio quando vuoi.", "Open a trade whenever you like.")
	else
		parts = { TL(lang, "Ciao! Sono un incantatore: cosa ti serve?", "Hi! I am an enchanter: what do you need?"), S.PriceLines(nil, lang)[1] .. "." }
	end
	return cut(clean(table.concat(parts, " ")), 240)
end

function S.Reply(row)
	if not row then return false end
	return S.OpenWhisper(row.who, S.ReplyText(row))
end

-- «Enchant Boots - Greater Agility» → «Boots Greater Agility».
function S.ShortName(name)
	local left, right = tostring(name or ""):match("^%S+%s+(.-)%s+%-%s+(.+)$")
	if left and right then return left .. " " .. right end
	return tostring(name or "")
end

-- The enchants for the ad: the highest rank of each slot and stat known,
-- the ones whose materials are worth most today first (the enchants
-- players pay most for; an enchant with a material of no price after).
function S.AdEntries()
	local best = {}
	for _, r in ipairs(S.Known()) do
		local key = (r.slot and r.stat) and (r.slot .. ":" .. r.stat) or ("#" .. r.spell)
		if not best[key] or higher(r, best[key]) then best[key] = r end
	end
	local memo, out = {}, {}
	for _, r in pairs(best) do
		local m = S.Materials(r.spell, memo)
		out[#out + 1] = { r = r, cost = m and m.cost or nil }
	end
	table.sort(out, function(a, b)
		if (a.cost ~= nil) ~= (b.cost ~= nil) then return a.cost ~= nil end
		if a.cost and b.cost and a.cost ~= b.cost then return a.cost > b.cost end
		return a.r.spell > b.r.spell
	end)
	return out
end

-- The ad's line: six enchants at most, short.
function S.AdText()
	local head = T("Incantatore disponibile: ", "Enchanter available: ")
	local tail = T(". Con i tuoi materiali: mancia. Sussurrami!", ". With your materials: a tip. Whisper me!")
	local room, names, used = 200 - #head - #tail, {}, 0
	for _, e in ipairs(S.AdEntries()) do
		local n = clean(S.ShortName(e.r.name))
		if #names >= 6 or used + #n + 2 > room then break end
		names[#names + 1] = n
		used = used + #n + 2
	end
	if #names == 0 then return T("Incantatore disponibile. Con i tuoi materiali: mancia. Sussurrami!", "Enchanter available. With your materials: a tip. Whisper me!") end
	return head .. table.concat(names, ", ") .. tail
end

-- The Trade channel's number: as the game numbered it in a message seen,
-- else as its list of channels says, else 2.
function S.TradeChannel()
	if S.tradeIndex then return S.tradeIndex end
	if type(GetChannelList) == "function" then
		local list = { pcall(GetChannelList) }
		if list[1] then
			for i = 2, #list - 1, 3 do
				local id, name = list[i], list[i + 1]
				if type(name) == "string" and not ns.Secret(name) then
					local low = name:lower()
					if low:find("^trade") or low:find("^commercio") then return tonumber(id) or 2 end
				end
			end
		end
	end
	return 2
end

function S.PrepareAd()
	return S.OpenChat("/" .. S.TradeChannel() .. " " .. S.AdText())
end

-- ------------------------------------------------------------ settings

local function settings() return ns.db and ns.db.settings or {} end

-- The panel opens by itself for a new request: the option, by default on
-- for a character with Enchanting.
function S.AutoOpen()
	local v = settings().enchOpen
	if v ~= nil then return v == true end
	return S.Enchanter()
end

-- Set to the automatic choice, the setting goes back to automatic.
function S.SetAutoOpen(on)
	if not ns.db then return end
	on = on and true or false
	if on == S.Enchanter() then ns.db.settings.enchOpen = nil else ns.db.settings.enchOpen = on end
end

function S.SoundOn()
	return settings().enchSound == true
end

-- A new request: the soft sound when chosen, the panel when the option
-- says (after combat, when it comes in one).
function S.Notify()
	if S.SoundOn() and PlaySound and SOUNDKIT then
		local id = SOUNDKIT.UI_BNET_TOAST or SOUNDKIT.TELL_MESSAGE
		if id then pcall(PlaySound, id) end
	end
	if not S.AutoOpen() then
		S.Refresh()
		return "off"
	end
	if ns.InCombat() then
		S.pendingOpen = true
		return "later"
	end
	S.Show()
	return "open"
end

-- ------------------------------------------------------------- the panel

-- The app's look, as the terminal's (Terminal.lua).
local GOLD = { 0.85, 0.72, 0.4 }
local CANVAS = { 0.055, 0.047, 0.039, 0.96 }
local EDGE = { 0.85, 0.72, 0.4, 0.45 }
local HAIRLINE = { 0.85, 0.72, 0.4, 0.18 }
local WHITE8 = "Interface\\Buttons\\WHITE8X8"
local BACKDROP = BackdropTemplateMixin and "BackdropTemplate" or nil
local GREEN, ORANGE, GREY = "|cff3fbf7f", "|cffff9933", "|cff9d9d9d"
local PW, ROW_H = 480, 66

local function label(parent, template, width, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
	if width then fs:SetWidth(width) end
	fs:SetJustifyH(justify or "LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	return fs
end

local function surface(f)
	if f.SetBackdrop then
		f:SetBackdrop({ bgFile = WHITE8, edgeFile = WHITE8, edgeSize = 1 })
		f:SetBackdropColor(CANVAS[1], CANVAS[2], CANVAS[3], CANVAS[4])
		f:SetBackdropBorderColor(EDGE[1], EDGE[2], EDGE[3], EDGE[4])
	else
		local t = f:CreateTexture(nil, "BACKGROUND")
		t:SetAllPoints(f)
		t:SetColorTexture(CANVAS[1], CANVAS[2], CANVAS[3], CANVAS[4])
	end
end

local function tooltip(owner, lines)
	if not (GameTooltip and lines and lines[1]) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	for i, line in ipairs(lines) do
		if i == 1 then GameTooltip:AddLine(tostring(line), GOLD[1], GOLD[2], GOLD[3]) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
	end
	GameTooltip:Show()
end

-- «adesso», «4 minuti fa» / «just now», «4 min ago».
function S.Age(at)
	local s = math.max(0, ns.Now() - (tonumber(at) or ns.Now()))
	if s < 60 then return T("adesso", "just now") end
	local m = floor(s / 60)
	if m == 1 then return T("1 minuto fa", "1 min ago") end
	return string.format(T("%d minuti fa", "%d min ago"), m)
end

-- What a request's row says: { head, ask, mats, price, tip = tooltip
-- lines }. `memo`: prices asked once for the whole list.
function S.Lines(row, memo)
	local r = row.spell and S.Recipe(row.spell)
	local m = r and S.Materials(row.spell, memo) or nil
	local out = { head = string.format("%s · %s · %s", row.name, S.Age(row.last), row.where) }
	local asked = cut(row.text, 56)
	if #asked < #row.text then asked = asked .. "…" end
	local enchant = r and (r.name .. (row.unsure and T(" (grado da verificare)", " (rank to check)") or "")) or T("generico", "generic")
	out.ask = string.format("«%s» · %s%s|r", asked, r and GREEN or GREY, enchant)
	if r then
		out.mats = (m and m.all and GREEN or ORANGE) .. T("Materiali: ", "Materials: ") .. "|r" .. S.MaterialsText(m)
	else
		out.mats = GREY .. T("Materiali: dipendono da cosa gli serve", "Materials: depend on what they need") .. "|r"
	end
	out.price = table.concat(S.PriceLines(m), " · ")
	local tip = { row.name .. " · " .. row.where, row.text }
	if r then
		tip[#tip + 1] = r.name
		for _, x in ipairs(m and m.parts or {}) do
			tip[#tip + 1] = string.format(T("%d %s: ne hai %d%s", "%d %s: you have %d%s"), x.n, x.name, x.have, x.unit and (" · " .. ns.Coins(x.unit * x.n)) or "")
		end
	end
	for _, l in ipairs(S.PriceLines(m)) do tip[#tip + 1] = l end
	tip[#tip + 1] = T("Rispondi: scrive la risposta nella chat; la mandi tu con Invio.", "Reply: writes the answer in the chat box; you send it with Enter.")
	out.tip = tip
	return out
end

local function buildRow(f, i)
	local b = CreateFrame("Button", nil, f)
	b:SetSize(PW - 24, ROW_H - 4)
	b:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -52 - (i - 1) * ROW_H)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(b)
	hl:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.06)
	b.head = label(b, "GameFontNormalSmall", PW - 150)
	b.head:SetPoint("TOPLEFT", b, "TOPLEFT", 4, -2)
	b.ask = label(b, "GameFontHighlightSmall", PW - 40)
	b.ask:SetPoint("TOPLEFT", b, "TOPLEFT", 4, -17)
	b.mats = label(b, "GameFontHighlightSmall", PW - 40)
	b.mats:SetPoint("TOPLEFT", b, "TOPLEFT", 4, -31)
	b.price = label(b, "GameFontDisableSmall", PW - 40)
	b.price:SetPoint("TOPLEFT", b, "TOPLEFT", 4, -45)
	b.reply = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
	b.reply:SetSize(84, 20)
	b.reply:SetPoint("TOPRIGHT", b, "TOPRIGHT", -26, 0)
	b.reply:SetText(T("Rispondi", "Reply"))
	b.reply:SetScript("OnClick", function() ns.Safe(S.Reply, b.row) end)
	b.reply:SetScript("OnEnter", function(self)
		tooltip(self, { T("Rispondi", "Reply"), T("Scrive nella chat un sussurro con l'incantamento e i due prezzi. Non parte nulla: lo mandi tu con Invio.",
			"Writes a whisper in the chat box with the enchant and the two prices. Nothing is sent: you send it with Enter.") })
	end)
	b.reply:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b.dismiss = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
	b.dismiss:SetSize(22, 20)
	b.dismiss:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
	b.dismiss:SetText("×")
	b.dismiss:SetScript("OnClick", function() if b.row then ns.Safe(S.Dismiss, b.row) end end)
	b:SetScript("OnEnter", function(self) tooltip(self, self.tip) end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	return b
end

function S.Build()
	if S.frame then return S.frame end
	local f = CreateFrame("Frame", "AzerothCapitalEnchanting", UIParent, BACKDROP)
	f:SetSize(PW, 96 + S.ROWS * ROW_H)
	f:SetFrameStrata("HIGH")
	surface(f)
	f:Hide()
	-- It moves and stays where it is put; it belongs to no game window.
	ns.Windows.Attach(f, "enchanting", nil, function(frame) frame:SetPoint("LEFT", UIParent, "LEFT", 40, 60) end)
	-- Escape closes it, as the game's own windows.
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalEnchanting") end
	f.title = label(f, "GameFontNormal", PW - 60)
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -10)
	f.title:SetText(ns.Upper(T("Richieste di incantamento", "Enchanting requests")))
	f.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 2, 2)
	f.sub = label(f, "GameFontDisableSmall", PW - 28)
	f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -28)
	local hair = f:CreateTexture(nil, "ARTWORK")
	hair:SetColorTexture(HAIRLINE[1], HAIRLINE[2], HAIRLINE[3], HAIRLINE[4])
	hair:SetSize(PW - 24, 1)
	hair:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -44)
	f.rows = {}
	for i = 1, S.ROWS do f.rows[i] = buildRow(f, i) end
	f.ad = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.ad:SetSize(180, 22)
	f.ad:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
	f.ad:SetText(T("Prepara annuncio", "Prepare an ad"))
	f.ad:SetScript("OnClick", function() ns.Safe(S.PrepareAd) end)
	f.ad:SetScript("OnEnter", function(self)
		tooltip(self, { T("Prepara annuncio", "Prepare an ad"), T("Scrive nella chat, per il canale Commercio, i tuoi incantamenti migliori (quelli con i materiali che valgono di più). Lo mandi tu con Invio.",
			"Writes in the chat box, for the Trade channel, your best enchants (those whose materials are worth most). You send it with Enter."), S.AdText() })
	end)
	f.ad:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	f.more = label(f, "GameFontDisableSmall", PW - 220, "RIGHT")
	f.more:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 16)
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f:SetScript("OnMouseWheel", function(_, delta) ns.Safe(S.Scroll, delta) end)
	f:SetScript("OnShow", function() ns.Safe(S.Refresh) end)
	S.frame = f
	return f
end

function S.Scroll(delta)
	S.offset = S.offset - (tonumber(delta) or 0)
	S.Refresh()
end

function S.Refresh()
	local f = S.frame
	if not (f and f:IsShown()) then return end
	local rows = S.Active()
	S.offset = math.max(0, math.min(S.offset, #rows - S.ROWS))
	local memo = {}
	if #rows == 0 then
		f.sub:SetText(T("Nessuna richiesta negli ultimi 15 minuti.", "No requests in the last 15 minutes."))
	else
		f.sub:SetText(string.format(T("%d richieste negli ultimi 15 minuti · la risposta la mandi tu", "%d requests in the last 15 minutes · you send the reply"), #rows))
	end
	for i, b in ipairs(f.rows) do
		local row = rows[S.offset + i]
		if row then
			local l = S.Lines(row, memo)
			b.row, b.tip = row, l.tip
			b.head:SetText(l.head)
			b.ask:SetText(l.ask)
			b.mats:SetText(l.mats)
			b.price:SetText(l.price)
			b.reply:Show()
			b.dismiss:Show()
			b:Show()
		elseif i == 1 then
			b.row, b.tip = nil, nil
			b.head:SetText("")
			b.ask:SetText(GREY .. (S.Enchanter() and T("Quando qualcuno in chat chiede un incantamento che sai fare, compare qui.", "When someone in chat asks for an enchant you can do, it shows here.")
				or T("Serve Incantamento: apri una volta la sua finestra e i tuoi incantamenti si registrano.", "Needs Enchanting: open its window once and your enchants are recorded.")) .. "|r")
			b.mats:SetText("")
			b.price:SetText("")
			b.reply:Hide()
			b.dismiss:Hide()
			b:Show()
		else
			b.row, b.tip = nil, nil
			b:Hide()
		end
	end
	if #rows > S.ROWS then
		f.more:SetText(string.format(T("%d-%d di %d · rotellina per scorrere", "%d-%d of %d · scroll with the wheel"), S.offset + 1, math.min(#rows, S.offset + S.ROWS), #rows))
	else
		f.more:SetText("")
	end
end

function S.Show()
	local f = S.Build()
	if not f:IsShown() then ns.Windows.Place("enchanting") end
	f:Show()
	S.Refresh()
	return f
end

function S.Toggle()
	if S.frame and S.frame:IsShown() then
		S.frame:Hide()
		return false
	end
	S.Show()
	return true
end

-- ------------------------------------------------------- the trade window

-- The trade open: { partner (memory only), snap = what the other player
-- put in, accept = { player, target }, cast = the enchant the player cast
-- during it }; the one just closed waits for the game to say how it ended.
S.trade, S.closed = nil, nil
local ENCHANT_SLOT = 7

local function num(v)
	if ns.Secret(v) then return nil end
	return tonumber(v)
end

local function itemOf(link)
	if type(link) ~= "string" or ns.Secret(link) then return nil end
	return tonumber(link:match("item:(%d+)"))
end

-- What the other player has put in the trade window now: { items = {
-- [itemID] = count } (slots 1-6), money (theirs less the player's), item
-- (an item in the slot that is not traded), ench (the enchantment it
-- carries, as the window says it) }.
function S.TradeRead()
	if type(GetTradeTargetItemInfo) ~= "function" then return nil end
	local slot = (type(TRADE_ENCHANT_SLOT) == "number" and TRADE_ENCHANT_SLOT) or ENCHANT_SLOT
	local snap = { items = {}, money = 0 }
	for i = 1, slot - 1 do
		local ok, _, _, n, _, _, _, id = pcall(GetTradeTargetItemInfo, i)
		if ok then
			id = num(id)
			if not id and type(GetTradeTargetItemLink) == "function" then
				local ok2, link = pcall(GetTradeTargetItemLink, i)
				id = ok2 and itemOf(link) or nil
			end
			n = num(n)
			if id and n and n > 0 then snap.items[id] = (snap.items[id] or 0) + n end
		end
	end
	local ok, name, _, _, _, _, ench = pcall(GetTradeTargetItemInfo, slot)
	if ok and type(name) == "string" and not ns.Secret(name) and name ~= "" then snap.item = true end
	if ok and type(ench) == "string" and not ns.Secret(ench) and ench ~= "" then snap.ench = cut(clean(ench), 80) end
	local got = type(GetTargetTradeMoney) == "function" and num(GetTargetTradeMoney()) or 0
	local gave = type(GetPlayerTradeMoney) == "function" and num(GetPlayerTradeMoney()) or 0
	snap.money = math.max(0, (got or 0) - (gave or 0))
	return snap
end

-- The line under the trade window, when the other player asked: what they
-- asked, the enchant, the materials they put in against the recipe's.
function S.TradeText()
	local t = S.trade
	local row = t and t.partner and S.RowOf(t.partner)
	if not row then return nil end
	local asked = cut(row.text, 60)
	if #asked < #row.text then asked = asked .. "…" end
	local parts = { string.format(T("%s ha chiesto: «%s»", "%s asked: «%s»"), row.name, asked) }
	local spell = t.cast or row.spell
	local r = spell and S.Recipe(spell)
	if not r then
		parts[#parts + 1] = T("generico", "generic")
		return table.concat(parts, " · ")
	end
	parts[#parts + 1] = r.name
	local got = t.snap and t.snap.items or {}
	local recv, miss = {}, {}
	for _, x in ipairs(r.r) do
		local id, need = tonumber(x[1]), tonumber(x[2]) or 1
		local have = math.min(need, got[id] or 0)
		if have > 0 then recv[#recv + 1] = string.format("%d/%d %s", have, need, itemName(id)) end
		if have < need then miss[#miss + 1] = string.format("%d %s", need - have, itemName(id)) end
	end
	if #miss == 0 then
		parts[#parts + 1] = GREEN .. T("materiali: tutti ricevuti", "materials: all received") .. "|r"
	else
		parts[#parts + 1] = string.format(T("materiali: ricevuti %s; mancano %s", "materials: received %s; still missing %s"),
			#recv > 0 and table.concat(recv, ", ") or T("nessuno", "none"), table.concat(miss, ", "))
	end
	return table.concat(parts, " · ")
end

function S.TradeRefresh()
	local text = S.TradeText()
	local f = S.tradeFrame
	if not text then
		if f then f:Hide() end
		return nil
	end
	if not f then
		f = CreateFrame("Frame", "AzerothCapitalTradeLine", UIParent, BACKDROP)
		f:SetSize(340, 40)
		f:SetFrameStrata("HIGH")
		surface(f)
		f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -6)
		f.text:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 6)
		f.text:SetJustifyH("LEFT")
		S.tradeFrame = f
	end
	-- Under the game's trade window when it is on screen.
	f:ClearAllPoints()
	local host = TradeFrame
	if type(host) == "table" and host.IsShown and host:IsShown() then
		f:SetPoint("TOPLEFT", host, "BOTTOMLEFT", 0, -2)
		local w = host.GetWidth and host:GetWidth()
		if type(w) == "number" and w > 100 then f:SetWidth(w) end
	else
		f:SetPoint("TOP", UIParent, "TOP", 0, -140)
	end
	f.text:SetText(text)
	f:Show()
	return text
end

function S.OnTradeShow()
	local partner
	if UnitName then
		local ok, n = pcall(UnitName, "NPC")
		if ok and type(n) == "string" and not ns.Secret(n) and n ~= "" then partner = n end
	end
	S.trade = { partner = partner, accept = { 0, 0 } }
	S.closed = nil
	S.trade.snap = S.TradeRead()
	S.TradeRefresh()
end

function S.OnTradeChanged()
	local t = S.trade
	if not t then return end
	t.snap = S.TradeRead() or t.snap
	S.TradeRefresh()
end

function S.OnTradeAccept(player, target)
	local t = S.trade
	if not t then return end
	t.accept = { num(player) or 0, num(target) or 0 }
	S.OnTradeChanged()
end

-- The enchant the player casts while the trade is open.
function S.OnCast(unit, spellID)
	local t = S.trade
	if not t or ns.Secret(unit) or unit ~= "player" or ns.Secret(spellID) then return end
	local id = tonumber(spellID)
	for _, r in ipairs(id and S.Known() or {}) do
		if r.spell == id then t.cast = id end
	end
end

-- How the game ends a trade, as it says it in UI_INFO_MESSAGE (or
-- UI_ERROR_MESSAGE): "complete", "cancelled", "failed" (another trade
-- error) or nil (another message). The
-- message's name comes from GetGameMessageInfo; the client's source does
-- not name the completion's, so the text of ERR_TRADE_COMPLETE counts too.
-- Not verified on the client: the names seen go to the self-test's note.
local function outcome(kind, msg)
	local name
	if type(GetGameMessageInfo) == "function" and kind ~= nil and not ns.Secret(kind) then
		local ok, n = pcall(GetGameMessageInfo, kind)
		if ok and type(n) == "string" and not ns.Secret(n) then name = n end
	end
	if ns.Secret(msg) then msg = nil end
	if name == "ERR_TRADE_COMPLETE" or (type(ERR_TRADE_COMPLETE) == "string" and msg == ERR_TRADE_COMPLETE) then return "complete", name end
	if name == "ERR_TRADE_CANCELLED" or (type(ERR_TRADE_CANCELLED) == "string" and msg == ERR_TRADE_CANCELLED) then return "cancelled", name end
	if name and name:find("^ERR_TRADE") then return "failed", name end
	return nil, name
end

-- The trade's money, materials and enchant as one service (no name): {
-- at, s = spell (when known), e = the enchant as the window said it, m =
-- money received, r = { [itemID] = count received }, mats = "client" |
-- "own" | "mixed" (whose materials one cast used), v = what the player's
-- own were worth, t = the tip }.
--
-- The tip is the money less what the player's own materials were worth,
-- approximated with the recipe's reagents: what the client handed over
-- counts against what one cast takes, the rest came from the player's
-- bags, at today's value (S.Materials: the one valuation). What the client
-- gave beyond one cast is not counted. An enchant the addon cannot tell
-- (no recipe) counts its money whole only when the client brought
-- materials; otherwise its tip is unknown.
function S.Service(spell, ench, money, items)
	items = items or {}
	local e = { at = ns.Now(), s = spell, e = ench, m = math.max(0, floor(tonumber(money) or 0)) }
	local got = false
	for id, n in pairs(items) do
		e.r = e.r or {}
		e.r[id] = n
		got = true
	end
	local r = spell and S.Recipe(spell)
	if r and #r.r > 0 then
		local m = S.Materials(spell)
		local mine, full, value = 0, 0, 0
		for k, x in ipairs(r.r) do
			local id, need = tonumber(x[1]), tonumber(x[2]) or 1
			local from = math.min(need, items[id] or 0)
			if from >= need then full = full + 1 end
			if from < need then
				mine = mine + 1
				local unit = m and m.parts[k] and m.parts[k].unit
				value = (value and unit) and (value + unit * (need - from)) or nil
			end
		end
		e.mats = (mine == 0 and "client") or ((full == 0 and not got) and "own") or "mixed"
		e.v = value
		e.t = value and (e.m - value) or nil
	else
		e.mats = got and "client" or "own"
		e.t = got and e.m or nil
	end
	return e
end

-- Keeps a service in the character's saved data (the last S.LOG).
function S.Log(e)
	local c = ns.Char()
	if not c then return nil end
	c.services = type(c.services) == "table" and c.services or {}
	c.services[#c.services + 1] = e
	while #c.services > S.LOG do table.remove(c.services, 1) end
	return e
end

-- A trade completed: a service when the item not traded carries an
-- enchantment (or got the enchant the player cast during the trade).
function S.Complete(t, how)
	if t.done then return nil end
	t.done = true
	S.completion = how
	local snap = t.snap
	if not snap then return nil end
	local known = S.Known()
	local named = snap.ench and S.Named(snap.ench, known)
	local spell = t.cast or (named and named.spell) or nil
	local ench = snap.ench
	if not ench and t.cast and snap.item then ench = S.Recipe(t.cast) and S.Recipe(t.cast).name end
	if not ench then return nil end
	local e = S.Log(S.Service(spell, ench, snap.money, snap.items))
	if t.partner then S.Forget(t.partner) end
	return e
end

function S.OnTradeClosed()
	local t = S.trade
	S.trade = nil
	if S.tradeFrame then S.tradeFrame:Hide() end
	if not t or t.done then return end
	local both = t.accept[1] == 1 and t.accept[2] == 1
	-- (A message that the trade failed may come before the window closes.)
	S.closed = { t = t, at = ns.Now(), failed = t.failed }
	if both then
		-- Not verified on the client: both accepts at 1, then TRADE_CLOSED,
		-- count as a completed trade a moment later, unless the game's own
		-- message has said it already (or said that it failed).
		local function decide()
			local c = S.closed
			if c and c.t == t and not c.failed then S.Complete(t, "accepts") end
		end
		if C_Timer and C_Timer.After then C_Timer.After(1, function() ns.Safe(decide) end) else decide() end
	end
end

function S.OnInfo(kind, msg)
	local t = S.trade or (S.closed and ns.Now() - S.closed.at <= 5 and S.closed.t) or nil
	if not t then return nil end
	local what, name = outcome(kind, msg)
	-- The names of the messages around a trade, for the self-test's note.
	if name and not S.infoNames[name] then
		local n = 0
		for _ in pairs(S.infoNames) do n = n + 1 end
		if n < 8 then S.infoNames[name] = true end
	end
	if not what or t.done then return what end
	if what == "complete" then
		S.Complete(t, "message")
	elseif S.closed and S.closed.t == t then
		-- After the window closed: it did not go through.
		S.closed.failed = true
	elseif what == "cancelled" then
		-- While it is open, only a cancel counts (a refused item, a full
		-- bag leave the window open and the accepts at 0).
		t.failed = true
	end
	return what
end

-- ----------------------------------------------------------- self-test

S.CHAT_EVENTS = { "CHAT_MSG_CHANNEL", "CHAT_MSG_WHISPER", "CHAT_MSG_SAY", "CHAT_MSG_YELL" }
S.TRADE_EVENTS = { "TRADE_SHOW", "TRADE_CLOSED", "TRADE_ACCEPT_UPDATE", "TRADE_TARGET_ITEM_CHANGED", "TRADE_MONEY_CHANGED" }

local function invalid(list)
	local valid = C_EventUtils and C_EventUtils.IsEventValid
	if type(valid) ~= "function" then return nil end
	for _, e in ipairs(list) do
		if not valid(e) then return e end
	end
	return nil
end

-- The self-test's rows: reading the chat (its events, the chat box, the
-- game's lockdown now) and the trade window's functions.
function S.SelftestRows()
	local out = {}
	local label = T("Richieste di incantamento: la chat", "Enchanting requests: the chat")
	local U = ChatFrameUtil
	local box = (type(U) == "table" and type(U.SendTellWithMessage) == "function" and type(U.OpenChat) == "function") or type(ChatFrame_OpenChat) == "function"
	local missing = invalid(S.CHAT_EVENTS) or (not box and "ChatFrameUtil.OpenChat") or nil
	if missing then
		out[#out + 1] = { n = label, ok = false, x = T("spento: manca ", "off: missing ") .. missing }
	else
		local why = S.Blocked()
		local x
		if why then
			x = string.format(T("in pausa ora: il gioco limita la chat agli addon (%s)", "paused now: the game restricts chat for addons (%s)"), why)
		elseif S.Enchanter() then
			x = string.format(T("legge canali, sussurri, vicino e urla; %d incantamenti che conosci", "reads channels, whispers, say and yell; %d enchants you know"), #S.Known())
		else
			x = T("pronto: legge la chat per chi ha Incantamento", "ready: reads the chat for a character with Enchanting")
		end
		out[#out + 1] = { n = label, ok = true, x = x }
	end
	label = T("Scambio: servizi di incantamento", "Trade: enchanting services")
	local fns = { "GetTradeTargetItemInfo", "GetTargetTradeMoney", "GetPlayerTradeMoney" }
	local lack
	for _, name in ipairs(fns) do
		if type(_G[name]) ~= "function" then lack = lack or name end
	end
	lack = lack or invalid(S.TRADE_EVENTS)
	if lack then
		out[#out + 1] = { n = label, ok = false, x = T("spento: manca ", "off: missing ") .. lack }
	else
		out[#out + 1] = { n = label, ok = true, x = string.format(T("%d servizi registrati", "%d services logged"), #S.Services()) }
	end
	return out
end

-- The self-test's technical note.
function S.Status()
	local names = {}
	for name in pairs(S.infoNames) do names[#names + 1] = name end
	table.sort(names)
	local median = S.TipMedian()
	return string.format("enchanting requests: %d this session, %d listed now; chat skipped %d%s, secret %d; %d enchants known; services logged %d%s; trade completion %s; trade messages seen: %s",
		S.seen, S.Count(), S.skipped, S.skipWhy and (" (" .. tostring(S.skipWhy) .. ")") or "", S.secret, #S.Known(), #S.Services(),
		median and (", median tip " .. ns.Coins(median)) or "", S.completion and ("read from " .. S.completion) or "not seen yet", #names > 0 and table.concat(names, ", ") or "none")
end

-- ---------------------------------------------------------------- events

for _, event in ipairs(S.CHAT_EVENTS) do
	ns.On(event, function(e, ...) S.OnChat(e, ...) end)
end
ns.On("PLAYER_REGEN_ENABLED", function()
	if not S.pendingOpen then return end
	S.pendingOpen = nil
	if S.Count() > 0 then S.Show() end
end)
ns.On("SPELL_TEXT_UPDATE", function(_, spellID) S.SpellText(tonumber(spellID)) end)
ns.On("TRADE_SHOW", function() S.OnTradeShow() end)
for _, event in ipairs({ "TRADE_UPDATE", "TRADE_TARGET_ITEM_CHANGED", "TRADE_PLAYER_ITEM_CHANGED", "TRADE_MONEY_CHANGED" }) do
	ns.On(event, function() S.OnTradeChanged() end)
end
ns.On("TRADE_ACCEPT_UPDATE", function(_, player, target) S.OnTradeAccept(player, target) end)
ns.On("TRADE_CLOSED", function() S.OnTradeClosed() end)
ns.On("UI_INFO_MESSAGE", function(_, kind, msg) S.OnInfo(kind, msg) end)
ns.On("UI_ERROR_MESSAGE", function(_, kind, msg) S.OnInfo(kind, msg) end)
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID) S.OnCast(unit, spellID) end)
-- The ages in the panel move on, the old requests go: every 20 seconds
-- while it is open.
ns.On("PLAYER_LOGIN", function()
	if not S.ticker and C_Timer and C_Timer.NewTicker then
		S.ticker = C_Timer.NewTicker(20, function()
			if S.frame and S.frame:IsShown() then ns.Safe(S.Refresh) end
		end)
	end
end)
