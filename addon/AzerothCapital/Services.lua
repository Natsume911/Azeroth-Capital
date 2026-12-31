-- Azeroth Capital — enchanting services: the requests in chat this
-- character can fulfil, in one panel, and a hand at the trade window.
--
--   Radar    the chat channels (Trade, General, LookingForGroup, any other),
--            whispers, say and yell are read for a request for an enchant,
--            in English, Italian, German, French and Spanish at once,
--            whatever the client's language (players mix them on the same
--            realm): a link to an enchant (its spell, its enchant link, or
--            the recipe item that teaches it), a generic ask («LF
--            enchanter», «cerco incantatore», «suche Verzauberer», «cherche
--            enchanteur», «busco encantador») or a slot and a stat with an
--            optional number («+7 agi boots», «tempra sui bracciali»,
--            «Stiefel +7 Bewegl», «bottes +7 agi», «botas +7 agilidad»;
--            Forever's necklace: «LF neck agi», «collana potere magico»).
--            Other enchanters' advertisements are no request (LFW, WTS,
--            «offro», «vendo», «biete», «vends», «ofrezco», a list of
--            enchants): they
--            are kept in this file's memory only, for the buyer's tab (who
--            offers what, the last 30 minutes, 50 sellers at most). The
--            player's own messages are left out. A request is matched with
--            the enchants this character knows (`characters[guid].recipes` and
--            `effects`, which the profession window records): a number
--            picks the rank whose description (C_Spell.GetSpellDescription)
--            says it, no number the highest rank known (several ranks
--            known and no number: the row says the choice instead of
--            guessing); a generic ask is kept as it is. Nothing is read
--            while the game locks chat for addons
--            (C_ChatInfo.InChatMessagingLockdown) or one of its addon
--            restrictions other than combat's is on (C_RestrictedActions,
--            as Sessions.lua); a value the game keeps secret is left out.
--            Chat text is a stranger's: read up to MAX_READ bytes, shown
--            only without the game's escape sequences, never a pattern or
--            a format.
--   Demand   while the character rests (a city, an inn: where services
--            are sold) and chat is readable, the minutes listened and the
--            asks seen are counted by hour and by week in the character's
--            record (`demand`): the asks for an enchant it knows (by
--            spell), for one it does not (by link or by slot, stat and
--            number), the generic ones and those it could not read; and,
--            for the asks counted, how far they went (a reply prepared, a
--            reply sent, a trade opened, a service done), each once. Counts
--            only: never a name, a GUID or a message's text.
--   Panel    «Richieste di incantamento»: a row a request in two lines,
--            who and what, then whether the materials are held and the
--            price by the project's rule, never a typed figure: with the
--            client's materials a tip, with the player's at least what they
--            are worth plus the tip; the tip is the median of the player's
--            own past tips from three services on; the player's own fee for
--            that enchant (`fees`) when one is set. «Invita» invites the
--            player who asked to the group (one click, never by itself;
--            when they join, a greeting for the group is written in the chat
--            box, «Saluta» writes it again). «Rispondi»
--            writes a short whisper in the chat box (the row is marked
--            «risposta preparata»; «risposta inviata» once the game says the
--            player whispered that player, then «scambio aperto» and
--            «servizio fatto»); «×» takes the row away; a right click opens
--            the rest (what a generic ask was for, the fee). «Prepara
--            annuncio» writes a line for the Trade channel: the player
--            presses Enter. Its footer counts the last hour's asks for
--            enchants the character does not know and, in one grey line,
--            the session's requests, replies sent, trades and services (the
--            services logged in its tooltip). It opens by itself for a new
--            request when the option is on (by default for a character with
--            Enchanting), never in combat (after it); a request the
--            character can fulfil brings a short message in the middle of
--            the screen and a soft sound (both on by default with
--            Enchanting), at most once in 20 seconds, never in combat (after
--            it) and not while the panel shows the requests.
--   Terminal the terminal's Services tab (Terminal.lua) shows the same rows
--            (S.NewRow, S.FillRow: one drawing, one Reply, one menu), the
--            week's counts from the demand (S.Week) and the services logged
--            (S.ServiceSummary); it is told when the requests change
--            (S.OnChange) and every 20 seconds.
--   Buyer    the panel's second tab, «Cerco un incantamento», for anyone:
--            an enchant picked by slot among those the account's
--            characters recorded (`effects`) and the app's, what one cast's
--            materials cost today and what the player holds, the price by
--            the same rule, the enchanters seen offering it this session
--            (a whisper to each written in the chat box) and a request for
--            the Trade channel written in the chat box.
--   Trade    with a player who asked, one line under the trade window: what
--            they asked and the materials they put in against the recipe's,
--            and a warning when the money offered is below what the
--            player's own materials still needed are worth. A completed
--            trade whose enchant slot carries an enchantment is logged as a
--            service of the character (`services`): when, the enchant, the
--            money, the materials received, whose materials they were, what
--            the player's own were worth today and what they were bought
--            for (the addon's own purchase records), the items given as a
--            tip and their value, and the tip. A customer trades several
--            times with the same player: the materials before, the payment
--            or an item after. The completed trades are kept per partner in
--            this file's memory, and a service gathers its partner's trades
--            of the 20 minutes before it; for 10 minutes after it, a later
--            trade with that partner updates the service in place. A trade
--            counts as completed on the game's own message; else, both
--            accepts then the window closing, on the money: the player's
--            gold moved by what the window showed. A trade that moved no
--            money has no such evidence: its service is logged as presumed
--            (`presumed`, «da confermare»), apart from the totals until the
--            player confirms it. A right click on a service in the
--            terminal confirms it, corrects it («the materials were the
--            client's») or takes it off the log (and tells the app). Never
--            the other player's name.
--
-- The addon never sends a chat message, never trades and never casts: each
-- of those stays the player's own key press or click. The requests, the
-- sellers seen, the trades with each partner and the names of who wrote
-- them live in this file's memory only (a whisper needs the name), never
-- in the saved variables; requests go after 15 minutes, sellers after 30,
-- trades after 60. A fee the player types is the player's own price: never
-- market data, never a statistic.

local _, ns = ...
local S = { list = {}, offset = 0 }
ns.Services = S

local function T(it, en) return ns.T(it, en) end
-- A text in the language of the request ("it", "en", or the addon's own
-- when the request is in it), else the addon's.
local function TL(lang, it, en)
	if lang == "it" then return it end
	if lang == "en" then return en end
	return ns.T(it, en)
end
-- What other players read (a reply, the Trade advert, a request, a
-- whisper) is in English, the language of Forever's channels and item
-- names, whatever the addon's own language; in Italian only to someone
-- who wrote in Italian, and in German, French or Spanish only to someone
-- who wrote in it while the addon speaks it too (its catalogue is the one
-- in memory).
local function OUT(lang)
	if lang == "it" then return "it" end
	if lang and lang ~= "en" and lang == ns.Language() then return lang end
	return "en"
end
local floor = math.floor
-- The colours the panel and the trade line write with.
local GREEN, ORANGE, GREY = "|cff3cc48f", "|cfff0a04b", "|cffb3a998"
-- The app's gold (the panel's titles, the alert).
local GOLD = { 0.85, 0.72, 0.4 }

-- The same ask of the same player within DEDUPE seconds is one request; a
-- request goes EXPIRE seconds after it was last seen; KEEP requests at
-- most in memory; LOG services kept per character (the player's own
-- record, kept beyond 30 days); ROWS shown at once.
S.DEDUPE, S.EXPIRE, S.KEEP, S.LOG, S.ROWS = 300, 900, 30, 200, 8
-- A chat message is read up to MAX_READ bytes and MAX_LINKS links: what a
-- stranger writes costs the addon a bounded time.
S.MAX_READ, S.MAX_LINKS = 512, 6
-- The demand (`demand` in the character's record): a listening tick of
-- about TICK seconds; buckets by HOUR and by WEEK (UTC epoch seconds),
-- kept KEEP_H and KEEP_W; at most KEYS keys in a bucket's tables, the rest
-- counted under OTHER.
S.TICK, S.HOUR, S.WEEK = 60, 3600, 604800
S.KEEP_H, S.KEEP_W = 30 * 86400, 400 * 86400
S.KEYS, S.OTHER = 60, "other:0:0"

-- Other enchanters' adverts: kept SELLER_KEEP seconds after they were last
-- seen, SELLER_MAX sellers and SELLER_OFFERS enchants each at most; the
-- buyer's tab shows SELLER_SHOW. An alert at most once in ALERT_GAP
-- seconds.
S.SELLER_KEEP, S.SELLER_MAX, S.SELLER_OFFERS, S.SELLER_SHOW = 1800, 50, 24, 5
S.ALERT_GAP = 20

-- What this session saw, for the self-test's note: requests recognised,
-- chat messages skipped under the game's lockdown or restrictions (and
-- why, last), messages with a secret value, the trade's info messages, the
-- seconds listened, the asks counted in the demand, the channels by the
-- game's zone channel id, the whispers the game said the player sent.
S.seen, S.skipped, S.secret = 0, 0, 0
S.infoNames = {}
S.listened = 0
S.counted = { k = 0, x = 0, g = 0, u = 0 }
S.channels = {}
S.informs = 0
-- The session's path of a request (each row once): n requests listed, p
-- replies prepared, s replies sent, o trades opened, c services done.
S.funnel = { n = 0, p = 0, s = 0, o = 0, c = 0 }
-- The sellers seen (memory only): { name, who, at, last, lang, offers }.
S.sellers = {}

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
-- control character. Every "|" goes: what is left can open no link, show
-- no picture and change no colour.
local function clean(s)
	return (tostring(s or ""):gsub("|", ""):gsub("%c", " "))
end

-- A text without what the game would draw in it: links as their shown
-- text, no colours, pictures, name tokens or line breaks.
function S.Bare(s)
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:|]*:", ""):gsub("|r", ""):gsub("|n", " ")
	s = s:gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", " "):gsub("|A.-|a", " "):gsub("|K.-|k", " ")
	return clean(s)
end
-- A chat message as it reads, on one line, up to MAX_READ bytes.
function S.Readable(msg)
	local s = S.Bare(cut(tostring(msg or ""), S.MAX_READ)):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	return cut(s, 255)
end

-- Folded for matching: lower case, accents off, digits apart from the
-- words they touch ("7agi"), punctuation as spaces, one space between
-- words and around the whole («c'è» reads " c e "). German, French and
-- Spanish letters fold too («Stärke» reads " starke ", «ß» "ss», «ñ» "n").
local FOLD = {
	{ "à", "a" }, { "á", "a" }, { "è", "e" }, { "é", "e" }, { "ì", "i" }, { "í", "i" }, { "ò", "o" }, { "ó", "o" }, { "ù", "u" }, { "ú", "u" },
	{ "À", "a" }, { "Á", "a" }, { "È", "e" }, { "É", "e" }, { "Ì", "i" }, { "Í", "i" }, { "Ò", "o" }, { "Ó", "o" }, { "Ù", "u" }, { "Ú", "u" },
	{ "ä", "a" }, { "ö", "o" }, { "ü", "u" }, { "Ä", "a" }, { "Ö", "o" }, { "Ü", "u" }, { "ß", "ss" },
	{ "â", "a" }, { "ê", "e" }, { "î", "i" }, { "ô", "o" }, { "û", "u" }, { "ë", "e" }, { "ï", "i" }, { "ÿ", "y" }, { "ç", "c" },
	{ "Â", "a" }, { "Ê", "e" }, { "Î", "i" }, { "Ô", "o" }, { "Û", "u" }, { "Ë", "e" }, { "Ï", "i" }, { "Ç", "c" },
	{ "œ", "oe" }, { "Œ", "oe" }, { "æ", "ae" }, { "Æ", "ae" }, { "ñ", "n" }, { "Ñ", "n" },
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
-- recipes' names and descriptions are read with the same words, in the
-- client's language. Each list holds English, Italian, German, French and
-- Spanish, with the short forms players write (German «Bewegl», «Ausdi»,
-- «VZ»; French «endu», «carac», «pds»; Spanish «agi»). The German,
-- French and Spanish words of the recipes' names are the game's as far as
-- known, not yet read on those clients.

S.SLOTS = {
	boots = { "boots", "boot", "feet", "stivali", "stivale", "stiefel", "schuhe", "bottes", "botas", "bota" },
	bracer = { "bracer", "bracers", "wrist", "wrists", "bracciali", "bracciale", "polsi", "polso", "armschiene", "armschienen", "handgelenk",
		"handgelenke", "brassards", "brassard", "bracelets", "bracelet", "poignets", "brazales", "brazal", "munequeras", "munecas" },
	chest = { "chest", "petto", "torso", "pettorale", "brust", "torse", "plastron", "pecho", "peto", "pechera" },
	cloak = { "cloak", "back", "cape", "mantello", "mantella", "umhang", "mantel", "rucken", "ruecken", "capa" },
	gloves = { "gloves", "glove", "hands", "guanti", "guanto", "handschuhe", "handschuh", "hande", "haende", "gants", "gant", "guantes", "guante" },
	weapon = { "weapon", "wep", "weap", "1h", "one hand", "arma", "armi", "waffe", "einhand", "einhandwaffe", "arme", "armes" },
	twohand = { "2h", "2 hand", "two hand", "twohand", "2 hander", "due mani", "zweihand", "zweihander", "zweihandwaffe", "2m", "2 mains", "deux mains",
		"2 manos", "dos manos" },
	shield = { "shield", "scudo", "schild", "bouclier", "escudo" },
	-- Forever's own slot: five enchants, learned at 210 from a vendor's
	-- formula (per guides, to be confirmed on the client).
	necklace = { "neck", "necklace", "amulet", "collana", "collanina", "ciondolo", "amuleto", "hals", "halskette", "kette", "amulett", "collier",
		"amulette", "collar", "colgante" },
}
-- A stat's words of two or more («spell power», «potere magico») read as one.
S.STATS = {
	agility = { "agi", "agility", "agilita", "beweglichkeit", "bewegl", "beweg", "agilite", "agilidad" },
	strength = { "str", "strength", "forza", "starke", "staerke", "force", "fuerza" },
	stamina = { "stam", "stamina", "tempra", "vigore", "ausdauer", "ausdi", "ausd", "endurance", "endu", "aguante" },
	intellect = { "int", "intellect", "intel", "intelletto", "intelligenz", "intelli", "intelligence", "intelecto" },
	spirit = { "spi", "spirit", "spirito", "willenskraft", "wille", "wk", "esprit", "espiritu" },
	stats = { "stats", "stat", "statistiche", "caratteristiche", "werte", "alle werte", "carac", "caracs", "caracteristiques", "estadisticas" },
	health = { "health", "hp", "vita", "salute", "gesundheit", "leben", "vie", "sante", "pv", "points de vie", "salud", "vida" },
	mana = { "mana" },
	defense = { "defense", "def", "difesa", "verteidigung", "defensa" },
	crusader = { "crusader", "crociato", "kreuzfahrer", "croise", "cruzado" },
	fiery = { "fiery", "infuocata", "infuocato", "feurig", "feurige", "flamboyante", "ignea", "armardente" },
	spellpower = { "spell power", "spellpower", "sp", "potere magico", "danno magico", "spell dmg", "spell damage", "spelldamage", "zaubermacht", "zauberschaden", "zm",
		"puissance des sorts", "pds", "degats des sorts", "poder con hechizos", "poder de hechizos", "dano con hechizos" },
	healing = { "healing", "healing power", "heal", "cure", "guarigione", "potere curativo", "heilung", "heilkraft", "soins", "soin",
		"puissance des soins", "sanacion", "curacion", "poder de sanacion" },
	deflection = { "deflection", "deflect", "deviazione", "ablenkung", "abwehr", "deviation", "desvio", "desviacion" },
}
-- A stat that names its slot too.
local IMPLIED = { crusader = "weapon", fiery = "weapon" }
-- A stat whose enchants give another: Deflection gives Defense. «neck def»
-- is Enchant Necklace - Deflection, and a Deflection whose name the words
-- miss (read as Defense from its description) fits «deflection».
local GIVES = { deflection = "defense" }
-- Short words group chat uses too («need heal», «LF sp», «cherche soins
-- pour BRD»): they ask for an enchant only beside the necklace, a word of
-- enchanting or in a whisper (not «need heal, back in 5»).
local WEAK = { heal = true, sp = true, zm = true, pds = true, soin = true, soins = true }
local function sameStat(a, b)
	return a ~= nil and (a == b or GIVES[a] == b or GIVES[b] == a)
end

local STAT_OF = {}
for key, words in pairs(S.STATS) do
	for _, w in ipairs(words) do STAT_OF[w] = key end
end
-- The stats' words of more than one word, each as its words, the longest
-- first.
local PHRASES = {}
for w in pairs(STAT_OF) do
	if w:find(" ", 1, true) then
		local parts = {}
		for part in w:gmatch("%S+") do parts[#parts + 1] = part end
		PHRASES[#PHRASES + 1] = parts
	end
end
table.sort(PHRASES, function(a, b)
	if #a ~= #b then return #a > #b end
	return table.concat(a, " ") < table.concat(b, " ")
end)

-- The slots and stats as the demand's keys write them ("boots:agi:7").
S.X_SLOT = { boots = "boots", bracer = "bracer", chest = "chest", cloak = "cloak", gloves = "gloves", weapon = "weapon", twohand = "2h", shield = "shield",
	necklace = "necklace" }
S.X_STAT = { agility = "agi", strength = "str", stamina = "stam", intellect = "int", spirit = "spi", stats = "stats", health = "health", mana = "mana",
	defense = "def", crusader = "crusader", fiery = "fiery", spellpower = "sp", healing = "heal", deflection = "deflect" }
-- And as the player reads them.
local SLOT_LABEL = {
	boots = { "Stivali", "Boots" }, bracer = { "Bracciali", "Bracers" }, chest = { "Petto", "Chest" }, cloak = { "Mantello", "Cloak" },
	gloves = { "Guanti", "Gloves" }, weapon = { "Arma", "Weapon" }, twohand = { "Arma a due mani", "Two-hander" }, shield = { "Scudo", "Shield" },
	necklace = { "Collana", "Necklace" }, other = { "Altro", "Other" },
}
-- Short, for the buyer's slot buttons.
local SLOT_SHORT = {
	boots = { "Stivali", "Boots" }, bracer = { "Bracciali", "Bracers" }, chest = { "Petto", "Chest" }, cloak = { "Mantello", "Cloak" },
	gloves = { "Guanti", "Gloves" }, weapon = { "Arma", "Weapon" }, twohand = { "2 mani", "2H" }, shield = { "Scudo", "Shield" },
	necklace = { "Collana", "Necklace" }, other = { "Altro", "Other" },
}
local STAT_LABEL = {
	agility = { "Agilità", "Agility" }, strength = { "Forza", "Strength" }, stamina = { "Tempra", "Stamina" }, intellect = { "Intelletto", "Intellect" },
	spirit = { "Spirito", "Spirit" }, stats = { "Statistiche", "Stats" }, health = { "Vita", "Health" }, mana = { "Mana", "Mana" },
	defense = { "Difesa", "Defense" }, crusader = { "Crociato", "Crusader" }, fiery = { "Infuocata", "Fiery" },
	spellpower = { "Potere magico", "Spell Power" }, healing = { "Potere curativo", "Healing Power" }, deflection = { "Deviazione", "Deflection" },
}
S.SLOT_ORDER = { "boots", "bracer", "chest", "cloak", "gloves", "necklace", "weapon", "twohand", "shield", "other" }
local SLOT_RANK = {}
for i, slot in ipairs(S.SLOT_ORDER) do SLOT_RANK[slot] = i end
-- The stats as the classification offers them.
S.STAT_ORDER = { "agility", "strength", "stamina", "intellect", "spirit", "stats", "health", "mana", "spellpower", "healing", "defense", "deflection",
	"crusader", "fiery" }
local function label2(t, key)
	local l = t[key or ""]
	return l and ns.T(l[1], l[2]) or tostring(key or "?")
end
S.SlotLabel = function(slot) return label2(SLOT_LABEL, slot) end
S.StatLabel = function(stat) return label2(STAT_LABEL, stat) end

-- Asking for an enchanter (a request with no enchant named).
local GENERIC = {
	" lf ench", " lfm ench", " lf an ench", " lf a ench", " looking for ench", " looking for an ench", " looking for a ench",
	" need ench", " need an ench", " need a ench", " needs ench", " needing ench", " need some ench",
	" wtb ench", " wtb an ench", " wtb a ench", " any ench", " anyone ench", " anybody ench", " is there an ench", " is there any ench",
	" can someone ench", " can anyone ench", " can somebody ench", " someone to ench", " someone who can ench", " who can ench",
	" cerco incant", " cerco un incant", " cerco ench", " cerco un ench", " serve incant", " serve un incant", " serve ench", " serve un ench",
	" servirebbe un incant", " servirebbe incant", " c e un incant", " ce un incant", " c e qualche incant", " qualche incant",
	" qualcuno incant", " qualcuno che incant", " qualcuno mi incant", " qualcuno puo incant", " chi incant", " chi mi incant", " chi puo incant", " chi sa incant",
	-- German («suche Verzauberer», «VZ gesucht», «jemand VZ da?»).
	" suche verzaub", " suche einen verzaub", " suche nen verzaub", " suche ne verzaub", " suche eine verzaub", " suche vz", " suche einen vz",
	" suche nen vz", " brauche verzaub", " brauche einen verzaub", " brauche nen verzaub", " brauche ne verzaub", " brauche eine verzaub",
	" brauche vz", " brauche einen vz", " brauche nen vz", " brauch verzaub", " brauch vz", " benotige verzaub", " benotige einen verzaub",
	" verzauberer gesucht", " vz gesucht", " verzauberer da", " vz da ", " verzauberer online", " vz online", " ist ein verzaub", " ist ein vz",
	" gibt es einen verzaub", " gibts einen verzaub", " gibts nen verzaub", " gibt es einen vz", " gibts nen vz", " gibts einen vz",
	" jemand verzaub", " jemand vz", " jemand der verzaub", " kann jemand verzaub", " kann mir jemand verzaub", " wer kann verzaub",
	" wer kann mir verzaub", " lf vz", " lf verzaub",
	-- French («cherche enchanteur», «besoin d'un enchant», «un enchanteur dispo ?»).
	" cherche ench", " cherche un ench", " recherche ench", " recherche un ench", " besoin d un ench", " besoin dun ench", " besoin d ench",
	" besoin ench", " besoin de ench", " un ench dispo", " un enchanteur dispo", " un enchanteur svp", " quelqu un pour ench", " quelqu un pour m ench",
	" quelqu un peut ench", " quelqu un peut m ench", " qui peut ench", " qui peut m ench", " qui pourrait ench", " qui pourrait m ench",
	" y a un ench", " ya un ench", " il y a un ench",
	-- Spanish («busco encantador», «¿algún encantador?»).
	" busco encant", " busco un encant", " busco algun encant", " busco ench", " busco un ench", " necesito encant", " necesito un encant",
	" necesito algun encant", " necesito ench", " necesito un ench", " hay algun encant", " hay encant", " hay un encant", " algun encant",
	" alguien encant", " alguien que encante", " alguien que me encante", " alguien puede encantar", " alguien me puede encantar",
	" quien puede encantar", " quien me puede encantar", " se busca encant", " lf encant",
}
-- Words of a question or a request. (Whose words they are, a customer's or
-- an advert's, is READ's to say.)
local ASK = {
	" lf ", " lfm ", " need ", " needs ", " needing ", " wtb ", " any ", " anyone ", " anybody ", " someone ", " somebody ", " who ", " can ",
	" pls ", " plz ", " please ", " looking for ", " cerco ", " serve ", " servirebbe ", " qualcuno ", " qualche ", " chi ", " per favore ",
	" mi fai ", " potresti ", " puoi ", " pst ", " pm ", " w me ", " whisper me ", " scrivimi ", " sussurrami ",
	" suche ", " brauche ", " brauch ", " benotige ", " jemand ", " wer ", " bitte ", " gesucht ", " gibt es ", " gibts ", " kann mir ",
	" cherche ", " recherche ", " besoin ", " quelqu un ", " qui peut ", " qui pourrait ", " svp ", " stp ", " s il vous plait ", " s il te plait ",
	" pourrais ", " pouvez ", " peux ", " y a ",
	" busco ", " necesito ", " alguien ", " algun ", " quien ", " puedes ", " podria ", " por favor ", " porfa ", " porfavor ",
	" susurrame ", " me haces ",
}
-- Enchanting named («enchanter», «enchant», «incantatore», «incantamento»,
-- «Verzauberer», «VZ», «enchanteur», «encantador»). Not «me encanta» (I
-- love it), not a French bid («enchère»: those words go first).
local ENCH = { " ench", " incant", " verzaub", " vz ", " vzler", " encantador", " encantamiento", " encantar " }
local NOT_ENCH = " encher%a*"
-- Another enchanter offering, whatever else the message says.
local SELLER = {
	" lfw", " lf work", " lfm work", " looking for work", " lf job", " wts ", " selling ", " for sale", " who needs", " who need ",
	" anyone need", " anybody need", " need any ench", " offro ", " vendo ", " in vendita", " cerco lavoro", " chi ha bisogno", " chi vuole", " chi necessita",
	" biete ", " bietet ", " verkaufe ", " zu verkaufen", " vk ", " wer braucht", " wer will ", " wer mochte", " suche arbeit", " sucht arbeit",
	" suche auftr", " mache verzaub", " mache vz", " mache alle",
	" vends ", " a vendre", " vds ", " qui a besoin", " fais tous", " fais les ench",
	" fais vos ench", " cherche du travail", " cherche travail",
	" ofrezco ", " se ofrece", " busco trabajo", " quien necesita", " alguien necesita", " quien quiere", " en venta", " a la venta",
	" hago ench", " hago encant", " hago todos",
}
-- Offering, unless the message also asks.
local SOFT_SELLER = {
	" your mats", " ur mats", " your materials", " tuoi mat", " propose ", " available", " disponibile", " services", " servizi",
	" tips appreciated", " tip appreciated", " mancia gradita", " free ench", " gratis",
	" eure mats", " euren mats", " deine mats", " deinen mats", " eure mat ", " mit euren", " verfugbar", " trinkgeld willkommen",
	" trinkgeld gern", " kostenlos", " umsonst",
	" vos compos", " tes compos", " vos mats", " tes mats", " vos composants", " dispo", " pourboire apprecie", " pourboire bienvenu", " gratuit",
	" tus mats", " tus materiales", " vuestros mat", " sus materiales", " servicios", " propina bienvenida", " propinas bienvenidas",
	" propina apreciada",
}
local READ = {}
-- What an enchanter's advert says too, and says nothing of who wrote it:
-- how to answer («pst», «scrivimi») and politeness. Any other word of ASK
-- is a customer's.
READ.CONTACT = {}
for _, w in ipairs({ " pst ", " pm ", " w me ", " whisper me ", " scrivimi ", " sussurrami ", " bitte ", " svp ", " stp ", " s il vous plait ",
	" s il te plait ", " por favor ", " porfa ", " porfavor ", " susurrame ", " can ", " pls ", " plz ", " please ", " per favore " }) do READ.CONTACT[w] = true end
READ.CUSTOMER = { " can you ", " can u ", " can anyone ", " can anybody ", " can someone ", " can somebody ", " could " }
for _, w in ipairs(ASK) do
	if not READ.CONTACT[w] then READ.CUSTOMER[#READ.CUSTOMER + 1] = w end
end
-- A customer beyond doubt: whatever else the message says.
READ.LOOKING = { " lf ", " looking for ", " wtb ", " cerco ", " suche ", " cherche ", " recherche ", " busco " }
READ.POLITE = { " pls ", " plz ", " please ", " per favore ", " bitte ", " svp ", " stp ", " s il vous plait ", " s il te plait ", " por favor ", " porfa ",
	" porfavor " }
-- What an enchanter says of the work, beside SOFT_SELLER's words.
READ.OFFER = {
	" i can ", " i do ", " doing ", " all enchants", " all ench ", " tips welcome", " tip welcome", " leveling ench", " levelling ench", " lvling ench",
	" lvl ench", " skill up ench", " for skillups", " for skill ups", " mats tuoi", " materiali tuoi", " materiali vostri", " vostri mat", " tutti gli incant",
	" faccio ", " alle verzaub", " alle vz ", " euer mat", " tous les ench", " toutes les ench", " je fais ", " vuestros material", " hago ",
	" todos los encant", " ofrezco",
}
-- That there is one: an advert's word, or, with a question mark, a
-- customer's («enchanter available?»).
READ.THERE = {}
for _, w in ipairs({ " available", " disponibile", " disponibili", " verfugbar", " dispo", " online ", " around ", " can do ", " can enchant " }) do READ.THERE[#READ.THERE + 1] = w end
-- An offer though it asks: «need enchants? I can do…», «if you need».
READ.STILL = {
	" need your mat", " bring mats", " bring your", " if you need", " if u need", " if anyone need", " if someone need", " i can do ", " i can ench",
	" se vi serv", " se ti serv", " se avete bisogno", " se qualcuno ha bisogno", " wenn ihr", " falls ihr", " falls jemand", " si vous avez besoin",
	" si besoin", " si necesit", " si alguien necesit", " to anyone ", " for anyone ", " for everyone ",
}
-- Who sells, looked for: «LF someone selling Crusader».
READ.WHO_SELLS = { "someone", "anyone", "anybody", "somebody", "who", "enchanter" }
-- Goods, trainers and creatures with enchanting's word in their name: they
-- are taken out before the message is read. (Lua patterns on folded text;
-- each ends before the space that follows it.)
READ.THINGS = {
	" ench%a* mats?%f[ ]", " ench%a* materials?%f[ ]", " ench%a* dusts?%f[ ]", " ench%a* essences?%f[ ]", " ench%a* shards?%f[ ]", " ench%a* trainers?%f[ ]",
	" ench%a* rods?%f[ ]", " ench%a* suppl%a+", " ench%a* vendors?%f[ ]", " ench%a* formulas?%f[ ]", " ench%a* recipes?%f[ ]", " mats? for ench%a*",
	" enchanted %a*ium%a*", " enchanted leathers?%f[ ]", " enchanted bars?%f[ ]", " enchanted scales?%f[ ]", " enchanted water%f[ ]", " enchantress%f[ ]",
	" materiali %a+ incant%a*", " mats? %a+ incant%a*", " materiali incant%a*", " istruttore %a+ incant%a*", " maestro %a+ incant%a*", " trainer %a+ incant%a*",
	" polvere %a+ per incant%a*", " verzauberungsma%a+", " verzauberungszub%a+", " verzauberkunstl%a+", " verzauberkunsttr%a+", " vz mats?%f[ ]",
	" vz lehrer%f[ ]", " verzauber%a* mats?%f[ ]", " verzauber%a* lehrer%f[ ]", " verzaubertes %a+", " compos? d ench%a*", " compos? pour ench%a*",
	" mats? d ench%a*", " compos? ench%a*", " maitre des ench%a*", " maitre ench%a*", " lingots? %a+ %a+ enchantes?%f[ ]", " cuir enchante%f[ ]",
	" materiales de encant%a*", " materiales para encant%a*", " mats? de encant%a*", " encant%a* mats?%f[ ]", " instructor de encant%a*", " maestro de encant%a*",
	" cuero encantado%f[ ]", " torio encantado%f[ ]",
}
-- Crusaders that are no enchant: a town's men, a paladin's spell, a quest.
READ.CRUSADERS = { " scarlet crusader%a*", " crusader strike%f[ ]", " crusader aura%f[ ]", " crusader quests?%f[ ]", " kill crusader %a+", " crusader bearin%f[ ]",
	" crusader lord %a+", " argent crusader%a*" }
-- A group looked for: a slot and a stat there are its members' («LF tank
-- with def for shield quest»), unless a number says how much.
READ.GROUP = { " tank ", " tanks ", " dps ", " healer ", " healers ", " heiler ", " sanador ", " lfm ", " quest ", " kill ", " dungeon " }
-- Gear looked for, not the enchant on one's own.
READ.GEAR = { " or better ", " no ench", " o meglio ", " senza incant", " oder besser ", " ou mieux ", " o mejor " }
-- Talk about an enchant.
READ.TALK = { " worth it ", " proc for ", " what does ", " ne vale la pena ", " lohnt ", " vale la pena ", " vaut le coup " }

-- Words only one language uses: the reply goes in the language the
-- request was written in (German, French and Spanish only when the addon
-- speaks it too: OUT).
local ITALIAN, ENGLISH, GERMAN, FRENCH, SPANISH = {}, {}, {}, {}, {}
for _, w in ipairs({ "cerco", "serve", "servirebbe", "mi", "qualcuno", "qualche", "chi", "per", "favore", "ciao", "grazie", "incantatore", "incantamento",
	"incantamenti", "incantare", "incanta", "stivali", "bracciali", "polsi", "petto", "torso", "mantello", "guanti", "arma", "scudo", "agilita", "forza",
	"tempra", "vigore", "intelletto", "spirito", "statistiche", "vita", "salute", "difesa", "crociato", "sui", "sugli", "sul", "su", "un", "una", "il",
	"lo", "gli", "con", "ho", "miei", "materiali", "c", "e", "puoi", "potresti", "fai", "mani", "due", "collana", "ciondolo", "amuleto", "guarigione",
	"deviazione" }) do ITALIAN[w] = true end
for _, w in ipairs({ "lf", "lfm", "need", "needs", "wtb", "any", "anyone", "anybody", "someone", "who", "can", "pls", "plz", "please", "looking", "for",
	"my", "the", "and", "on", "to", "enchanter", "enchant", "enchanting", "boots", "bracer", "bracers", "wrist", "chest", "cloak", "back", "gloves",
	"hands", "weapon", "shield", "agility", "strength", "stamina", "intellect", "spirit", "stats", "health", "defense", "crusader", "fiery", "hi",
	"hello", "thanks", "have", "mats", "i", "you", "is", "there", "neck", "necklace", "amulet", "healing", "deflection" }) do ENGLISH[w] = true end
for _, w in ipairs({ "ich", "suche", "such", "brauche", "brauch", "benotige", "jemand", "wer", "bitte", "danke", "hallo", "moin", "gesucht",
	"verzauberer", "verzauberung", "verzauberungen", "verzaubern", "vz", "stiefel", "armschienen", "brust", "umhang", "handschuhe", "waffe",
	"zweihand", "schild", "halskette", "kette", "beweglichkeit", "bewegl", "starke", "ausdauer", "intelligenz", "willenskraft", "werte",
	"gesundheit", "leben", "verteidigung", "kreuzfahrer", "zaubermacht", "heilung", "fur", "mit", "und", "auf", "meine", "meinen", "einen",
	"nen", "der", "das", "gibt", "gibts", "kann", "habe", "trinkgeld" }) do GERMAN[w] = true end
for _, w in ipairs({ "je", "cherche", "recherche", "besoin", "quelqu", "svp", "stp", "merci", "bonjour", "salut", "enchanteur", "enchantement",
	"enchantements", "bottes", "brassards", "torse", "plastron", "gants", "arme", "bouclier", "collier", "agilite", "endu", "esprit",
	"carac", "vie", "sante", "croise", "puissance", "sorts", "soins", "pour", "mes", "les", "des", "une", "sur", "avec", "compos",
	"pourboire", "dispo", "peux", "pouvez" }) do FRENCH[w] = true end
for _, w in ipairs({ "busco", "necesito", "alguien", "algun", "quien", "puede", "puedes", "hola", "gracias", "encantador", "encantamiento",
	"encantar", "encante", "botas", "brazales", "pecho", "capa", "guantes", "escudo", "agilidad", "fuerza", "aguante", "intelecto",
	"espiritu", "estadisticas", "salud", "vida", "defensa", "cruzado", "hechizos", "sanacion", "el", "los", "las", "mis", "tengo", "materiales",
	"propina", "hay", "porfa" }) do SPANISH[w] = true end

-- A recipe's rank in its name, where its description is not read yet:
-- the game's order Minor < Lesser < (none) < Greater < Superior < Major.
-- The Italian words are a guess, not read on the client.
local RANKS = { minor = 1, minore = 1, lesser = 2, inferiore = 2, greater = 4, superiore = 4, superior = 5, eccellente = 5, massimo = 5, massima = 5, massimi = 5, major = 6, maggiore = 6 }
-- On a German, French or Spanish client the names say it in its words
-- (a guess as well): kept beside the English and Italian ones, the
-- client's own winning (Spanish «superior» is Greater there).
local CLIENT_RANKS = {
	de = { schwache = 1, schwacher = 1, schwaches = 1, geringe = 2, geringer = 2, geringes = 2, grosse = 4, grosser = 4, grosses = 4,
		uberragende = 5, uberragender = 5, uberragendes = 5, erhebliche = 6, erheblicher = 6, erhebliches = 6 },
	fr = { mineure = 1, mineur = 1, inferieure = 2, inferieur = 2, superieure = 4, superieur = 4, excellente = 5, excellent = 5, majeure = 6, majeur = 6 },
	es = { menor = 1, inferior = 2, superior = 4, excelente = 5, sublime = 6, suprema = 6, supremo = 6 },
}
for w, r in pairs(CLIENT_RANKS[ns.ClientLanguage and ns.ClientLanguage() or "en"] or {}) do RANKS[w] = r end

-- The words of a recipe's name that are not its rank: the slots', the
-- stats' and enchanting's.
local VOCAB, VOCAB_SLOT = {}, {}
for _, words in pairs(S.SLOTS) do
	for _, w in ipairs(words) do
		for part in w:gmatch("%S+") do VOCAB[part] = true end
		if not w:find(" ", 1, true) then VOCAB_SLOT[w] = true end
	end
end
for w in pairs(STAT_OF) do
	for part in w:gmatch("%S+") do VOCAB[part] = true end
end
for _, w in ipairs({ "enchant", "enchanting", "incanta", "incantare", "incantamento", "weapon", "2h", "verzaubern", "enchantement", "d",
	"encantar", "encantamiento" }) do VOCAB[w] = true end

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
	-- The words, a stat's words of more than one as one («spell power»).
	local words, tokens, at = {}, {}, 1
	for pos, w in s:gmatch("()(%S+)") do words[#words + 1] = { at = pos, w = w } end
	while at <= #words do
		local phrase
		for _, p in ipairs(PHRASES) do
			local ok = true
			for k = 1, #p do
				if not words[at + k - 1] or words[at + k - 1].w ~= p[k] then
					ok = false
					break
				end
			end
			if ok then
				phrase = p
				break
			end
		end
		if phrase then
			tokens[#tokens + 1] = { at = words[at].at, w = table.concat(phrase, " ") }
			at = at + #phrase
		else
			tokens[#tokens + 1] = words[at]
			at = at + 1
		end
	end
	for i, t in ipairs(tokens) do
		local stat = STAT_OF[t.w]
		if stat then ev[#ev + 1] = { kind = "stat", key = stat, at = t.at, weak = WEAK[t.w] } end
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
-- Second value: the pairs whose stat is a WEAK word, as keys.
local function pairsOf(ev)
	local out, weak, slot, stat, n, soft = {}, {}, nil, nil, nil, nil
	local function emit()
		local sl = slot or (stat and IMPLIED[stat])
		if sl and stat then
			out[#out + 1] = { slot = sl, stat = stat, n = n }
			if soft then weak[out[#out]] = true end
		end
		slot, stat, n, soft = nil, nil, nil, nil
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
			stat, soft = e.key, e.weak
		elseif e.suffix and stat and n == nil then
			n = e.n
		else
			if stat then emit() end
			n = e.n
		end
	end
	emit()
	return out, weak
end

-- A message folded, without the things that only look like enchanting
-- (READ.THINGS, looked for within a clause: «LF enchanter, mats ready» asks
-- for no mats), and with the short words of it written whole.
function READ.Words(raw)
	local s = " "
	for clause in raw:gmatch("[^,;:%.!%?]+") do
		local c = fold(clause):gsub(" chanter", " enchanter")
		-- («LF enchanter mats ready», with no comma: the person, not goods.)
		c = c:gsub("( ench%a*ers?) mat", "%1 , mat"):gsub("( ench%a*eurs?) mat", "%1 , mat")
		for _, p in ipairs(READ.THINGS) do c = c:gsub(p, "") end
		for _, p in ipairs(READ.CRUSADERS) do c = c:gsub(p, "") end
		c = c:gsub(" , ", " ")
		if c ~= " " and c ~= "  " then s = s .. c:gsub("^ ", "") end
	end
	-- «9 sta bracers»: stamina beside a number, or in an English request
	-- (in Italian it is a verb).
	s = s:gsub("(%d) sta ", "%1 stam ")
	if s:find(" lf ", 1, true) or s:find(" wtb ", 1, true) or s:find(" need ", 1, true) then s = s:gsub(" sta ", " stam ") end
	return s
end

-- Whose words a message's are: { customer, looking (beyond doubt), there
-- (says one is available), seller }. `offers`: it asks others whether they
-- need an enchant.
function READ.Whose(s, question, offers)
	local out = { looking = any(s, READ.LOOKING), customer = any(s, READ.CUSTOMER), there = any(s, READ.THERE) }
	for _, w in ipairs(READ.WHO_SELLS) do
		if s:find(" " .. w .. " selling ", 1, true) or s:find(" " .. w .. " is selling ", 1, true) then
			out.customer, s = true, (s:gsub(" selling ", " "))
		end
	end
	if any(s, SELLER) then
		out.seller = true
	elseif out.looking then
		out.seller = false
	elseif offers or any(s, READ.STILL) then
		out.seller = true
	elseif out.customer then
		out.seller = false
	else
		-- «available», in a question, is the customer's.
		local soft = any(s, READ.OFFER) or (out.there and not question)
		for _, w in ipairs(soft and {} or SOFT_SELLER) do
			if s:find(w, 1, true) and not (question and READ.IS_THERE[w]) then
				soft = true
				break
			end
		end
		out.seller = soft
	end
	return out
end
READ.IS_THERE = { [" available"] = true, [" disponibile"] = true, [" verfugbar"] = true, [" dispo"] = true }

-- «enchanter?», «enchanter pls»: an enchanter named in a few words, asked
-- for.
READ.ENCHANTER = { " enchanter ", " enchanters ", " incantatore ", " incantatori ", " verzauberer ", " enchanteur ", " enchanteurs ", " encantador " }
function READ.Short(s, question)
	if not (question or any(s, READ.POLITE)) or not any(s, READ.ENCHANTER) then return false end
	return select(2, s:gsub("%S+", "")) <= 3
end

-- Gear, by what lies between its slot and its stat: «boots of agility»,
-- «weapon with crusader», «leather chest with stam».
function READ.Worn(s)
	if s:find(" lvl %d") or s:find(" level %d") then return true end
	local buys = s:find(" wtb ", 1, true) or s:find(" need ", 1, true)
	if not buys then return false end
	for _, words in pairs(S.SLOTS) do
		for _, w in ipairs(words) do
			local rest = s:match(" " .. w .. " of (%a+)") or s:match(" " .. w .. " with (%a+)") or s:match(" " .. w .. " with %+?%d+ (%a+)")
			if rest and STAT_OF[rest] then return true end
		end
	end
	return false
end

-- The enchants whose name is no stat («Lifestealing», «Icy Chill»), as the
-- game calls them in the other languages (Blizzard's item names, folded and
-- without their rank) and as an English request does. A client in one of
-- these languages reads the English request too.
READ.NAMED = {
	lifestealing = { "rubavita", "lebensdiebstahl", "vol de vie", "robo de vida" },
	["icy chill"] = { "toccogelido", "eisiger hauch", "frisson glacial", "escalofrio gelido" },
	unholy = { "unheilige", "impie", "profana" },
	demonslaying = { "cacciatore di demoni", "damonentoten", "tueur de demon", "matanza de demonios" },
	beastslayer = { "cacciatore di bestie", "wildtiertoter", "tueur de bete", "bestiacida" },
	["elemental slayer"] = { "cacciatore di elementali", "elementartoter", "tueur d elementaire", "mataelementales" },
	["winters might"] = { "vigore dell inverno", "wintermacht", "puissance de l hiver", "poderio del invierno" },
	striking = { "aggressione", "schlagen", "frappe", "golpes" },
	impact = { "impatto", "einschlag", "impacto" },
	mining = { "estrazione", "bergbau", "minage", "mineria" },
	["advanced mining"] = { "estrazione avanzata", "hochentwickelter bergbau", "minage avance", "mineria avanzada" },
	herbalism = { "erbalismo", "krauterkunde", "herboristerie", "herboristeria" },
	["advanced herbalism"] = { "erbalismo avanzato", "hochentwickelte krauterkunde", "herboristerie avancee", "herboristeria avanzada" },
	fishing = { "pesca", "angeln", "peche" },
	skinning = { "scuoiatura", "kurschnerei", "depecage", "desuello" },
	["riding skill"] = { "competenza in equitazione", "reitfertigkeit", "equitation", "equitacion" },
	resistance = { "resistenza", "widerstand", "resistencia" },
	["shadow resistance"] = { "resistenza all ombra", "schattenwiderstand", "resistance aux tenebres", "resistencia a las sombras" },
	["frost resistance"] = { "resistenza al gelo", "frostwiderstand", "resistance au givre", "resistencia a escarcha" },
	block = { "blocken", "blocage", "bloqueo" },
	protection = { "protezione", "schutz", "proteccion" },
}
READ.ENGLISH_NAME = {}
for name, list in pairs(READ.NAMED) do
	READ.ENGLISH_NAME[name] = name
	for _, w in ipairs(list) do READ.ENGLISH_NAME[w] = name end
end
-- What players write for one of them.
READ.ALSO = { ["life stealing"] = "lifestealing", ["life steal"] = "lifestealing", lifesteal = "lifestealing", ["demon slaying"] = "demonslaying",
	demonslayer = "demonslaying", ["demon slayer"] = "demonslaying", ["beast slayer"] = "beastslayer", beastslaying = "beastslayer",
	["beast slaying"] = "beastslayer", ["elemental slaying"] = "elemental slayer", ["fire res"] = "fire resistance", ["frost res"] = "frost resistance",
	["nature res"] = "nature resistance", ["shadow res"] = "shadow resistance", ["all res"] = "resistance", ["all resist"] = "resistance",
	["all resistance"] = "resistance", ["all resistances"] = "resistance", ["mount speed"] = "riding skill", riding = "riding skill",
	offhand = "off hand", oh = "off hand" }
-- Names that are common words too: without a word of enchanting they are no
-- request («need recovery», «LF striking gear»).
READ.PLAIN = { striking = true, impact = true, insight = true, recovery = true, revelation = true, dismantle = true }
READ.WITH = { " with ", " of ", " con ", " mit ", " avec ", " di ", " de " }

-- A recipe's name read as a name: what is left of its right part without
-- the rank and the slot («Enchant Weapon - Lesser Beastslayer»:
-- «beastslayer»), when it says no stat; with a slot the addon does not know
-- («Off-Hand»), that slot's words too. Returns { own, en, place } or nil.
function READ.Name(name, slot)
	local right = name:match("%s%-%s(.+)$") or name:match("%((.-)%)%s*$") or name:match(":%s+(.+)$")
	if not right then return nil end
	local function bare(text)
		local words = {}
		for w in fold(text):gmatch("%S+") do
			if not RANKS[w] and not VOCAB_SLOT[w] then words[#words + 1] = w end
		end
		return (table.concat(words, " "):gsub(" s ", "s "))
	end
	local own = bare(right)
	if own == "" then return nil end
	local en, stat = READ.ENGLISH_NAME[own], false
	for _, e in ipairs(events(fold(right))) do stat = stat or e.kind == "stat" end
	if en or not stat then return { own = own, en = en } end
	if slot then return nil end
	local place = bare(name:sub(1, #name - #right)):gsub("^%a+%s?", "", 1)
	return place ~= "" and { own = own, place = place } or nil
end

-- The enchants known that a message asks for by their name (READ.Name),
-- where it names an enchanter or enchanting, is a whisper, or asks for a
-- weapon's by a name that is nothing else: a list of { recipe, alts }.
function READ.ByName(read, known)
	local out, s = {}, read.words
	-- («Enchanter here, lifestealing, icy chill, pst» asks for nothing.)
	if not s or read.other or not (read.customer or read.question or read.whisper or read.generic) then return out end
	local open = read.generic or read.ench or read.whisper
	if not open and read.group then return out end
	s = s:gsub(" s ", "s ")
	for short, name in pairs(READ.ALSO) do
		if s:find(" " .. short .. " ", 1, true) and not s:find(" " .. name .. " ", 1, true) then s = s:gsub(" " .. short .. " ", " " .. name .. " ", 1) end
	end
	local close = s:gsub(" ", "")
	local function said(name)
		if not name then return false end
		if not s:find(" " .. name .. " ", 1, true) and not (#name >= 10 and close:find((name:gsub(" ", "")), 1, true)) then return false end
		if open then return true end
		if #name < 6 or READ.PLAIN[name] then return false end
		for _, w in ipairs(READ.WITH) do
			if s:find(w .. name .. " ", 1, true) then return false end
		end
		return true
	end
	local groups, order = {}, {}
	for _, r in ipairs(known) do
		local n = r.named
		local name = n and ((said(n.own) and n.own) or (said(n.en) and n.en)) or nil
		if name and not open and r.slot ~= "weapon" then name = nil end
		if name and n.place then
			if not s:find(" " .. n.place .. " ", 1, true) then name = nil end
		elseif name and r.slot and next(read.slots) and not read.slots[r.slot] and not (r.slot == "weapon" and read.slots.twohand)
			and not (r.slot == "twohand" and read.slots.weapon) then
			name = nil
		end
		if name then
			local key = name .. "|" .. (n.place or r.slot or "")
			if not groups[key] then
				groups[key] = { name = name, list = {} }
				order[#order + 1] = key
			end
			table.insert(groups[key].list, r)
		end
	end
	for _, key in ipairs(order) do
		local g, inside = groups[key], false
		-- («Fire resistance» is not «resistance».)
		for _, other in pairs(groups) do
			if #other.name > #g.name and (" " .. other.name .. " "):find(" " .. g.name .. " ", 1, true) then inside = true end
		end
		if not inside then
			local list, ranked = g.list, {}
			for w in s:gmatch("%S+") do
				for _, r in ipairs(list) do
					if RANKS[w] and r.rank == RANKS[w] then ranked[#ranked + 1] = r end
				end
			end
			if #ranked > 0 then list = ranked end
			out[#out + 1] = list
		end
	end
	return out
end

-- The language of a folded text: the one with the most of its own words,
-- when one has more than every other; nil otherwise.
function S.LanguageOf(s)
	local count = { it = 0, en = 0, de = 0, fr = 0, es = 0 }
	for w in s:gmatch("%S+") do
		if ITALIAN[w] then count.it = count.it + 1 end
		if ENGLISH[w] then count.en = count.en + 1 end
		if GERMAN[w] then count.de = count.de + 1 end
		if FRENCH[w] then count.fr = count.fr + 1 end
		if SPANISH[w] then count.es = count.es + 1 end
	end
	local best, top, tie = nil, 0, false
	for _, l in ipairs({ "it", "en", "de", "fr", "es" }) do
		if count[l] > top then
			best, top, tie = l, count[l], false
		elseif count[l] == top and top > 0 then
			tie = true
		end
	end
	return (not tie) and best or nil
end

-- What a chat message asks, read alone: { seller, generic, ask, ench,
-- lang ("it", "en", "de", "fr", "es" or nil), links = { { spell | item, name } }, asks = {
-- { slot, stat, n } }, pairs (every slot and stat it names, asked or not:
-- an advert's), hint (a slot, a stat or a number that made no ask),
-- question, whisper, and for READ.ByName: words (the message folded), slots
-- (those it names), looking (a customer beyond doubt), customer, group,
-- other }.
-- `whisper`: it was written to the player. The
-- first MAX_READ bytes and MAX_LINKS links are read; a link's name is
-- plain text.
function S.Read(msg, whisper)
	if type(msg) ~= "string" then return nil end
	msg = cut(msg, S.MAX_READ)
	local out = { links = {}, asks = {}, whisper = whisper and true or nil, question = msg:find("?", 1, true) ~= nil }
	local named, profession, seen = 0, false, 0
	for kind, data, shown in msg:gmatch("|H(%a+):([^|]*)|h(.-)|h") do
		seen = seen + 1
		if seen > S.MAX_LINKS then break end
		local id = tonumber(data:match("^(%d+)"))
		if id and (id < 1 or id > 2147483647) then id = nil end
		shown = S.Readable(shown):gsub("^%[", ""):gsub("%]$", ""):gsub("^%s+", ""):gsub("%s+$", "")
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
	local raw = S.Readable((msg:gsub("|H.-|h.-|h", " ")))
	local s = READ.Words(raw)
	out.ench = any((s:gsub(NOT_ENCH, " ")), ENCH)
	-- (An advert's «need enchants?»: the question is its own.)
	local offers = raw:lower():find("need%a*%s+a?n?y?%s*enchants?%s*%?") ~= nil or raw:lower():find("enchants? needed%s*%?") ~= nil
	local who = READ.Whose(s, out.question, offers)
	out.generic = any(s, GENERIC) or (out.ench and who.there and out.question) or READ.Short(s, out.question)
	out.ask = out.generic or any(s, ASK)
	local ev = events(s)
	local asks, weak = pairsOf(ev)
	out.pairs = asks
	out.hint = #ev > 0 and #asks == 0
	out.words, out.looking, out.customer, out.slots = s, who.looking, who.looking or who.customer, {}
	for _, e in ipairs(ev) do
		if e.kind == "slot" then out.slots[e.key] = true end
	end
	out.seller = profession or who.seller or (named >= 3 and not who.looking)
		or (#asks >= 3 and not who.customer and not any(s, READ.POLITE))
	-- A whisper that names enchanting asks the player.
	if whisper and out.ench and not out.seller then out.generic = true end
	-- A slot and a stat ask when the message asks or is a question, names
	-- enchanting, or is a whisper («LF +7 agi boots», «+7 agi boots?»; not
	-- «these boots have +7 agi»); not a group's, gear's or a remark's.
	local group = not out.ench and not whisper and (any(s, READ.GROUP) or s:find(" lf %d* ?m ") ~= nil)
	local other = not whisper and (any(s, READ.TALK) or any(s, READ.GEAR) or (not out.ench and READ.Worn(s)))
	out.group, out.other = group, other
	for _, a in ipairs(asks) do
		if (out.ask or out.ench or whisper or out.question)
			and not other and not (group and not a.n)
			and not (weak[a] and a.slot ~= "necklace" and not out.ench and not whisper) then
			out.asks[#out.asks + 1] = a
		end
	end
	out.lang = S.LanguageOf(s)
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
-- Recipes read before the client gave their description, by spell ({ rec,
-- r }: the catalogue's record read, the recipe): read again they would
-- say the same, so they are kept too, until a spell's text comes (the
-- client loads several at once: any of them drops them all).
local unread = {}

-- The enchant a recipe makes, read from its name and description:
-- { spell, name, key (folded name), slot, stat, nums (every number its
-- texts say), bonus (the largest: the rank's figure), rank (by its name),
-- named (READ.Name), desc (its description was read), r = reagents }; nil for a recipe that
-- is no enchant the addon recorded.
function S.Recipe(spell)
	local r = recipes[spell]
	if r then return r end
	local rec = ns.db and type(ns.db.effects) == "table" and ns.db.effects[spell]
	if type(rec) ~= "table" then return nil end
	local u = unread[spell]
	if u and u.rec == rec then return u.r end
	local name = clean(rec.name or ("#" .. tostring(spell)))
	local desc = description(spell)
	local key = fold(name)
	local slot, stat
	for _, e in ipairs(events(key)) do
		if e.kind == "slot" and (slot == nil or e.key == "twohand") then slot = e.key end
		if e.kind == "stat" and stat == nil then stat = e.key end
	end
	-- An enchant called by a name of its own has no stat: «Vigore
	-- dell'Inverno» is no Stamina, and a description's «heals» no Healing.
	local named = READ.Name(name, slot)
	local own = named ~= nil and (named.en or READ.ENGLISH_NAME[named.own]) ~= nil
	if own then stat = nil end
	local nums, bonus = {}, nil
	if desc then
		local d = fold(desc)
		for _, e in ipairs(events(d)) do
			if e.kind == "slot" and slot == nil and not (named and named.place) then slot = e.key end
			if e.kind == "stat" and stat == nil and not own then stat = e.key end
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
	r = { spell = spell, name = name, key = key, slot = slot, stat = stat, nums = nums, bonus = bonus, rank = rank, named = named, desc = desc ~= nil, r = type(rec.r) == "table" and rec.r or {} }
	-- Kept for good once its description is read; until then, until a
	-- spell's text comes.
	if desc then recipes[spell] = r else unread[spell] = { rec = rec, r = r } end
	return r
end

-- The description came: the recipe is read again.
function S.SpellText(spell)
	if spell then recipes[spell] = nil else recipes = {} end
	unread = {}
	S.ForgetKnown()
	-- The buyer's list is made again when it holds that spell.
	if not spell or (ns.db and type(ns.db.effects) == "table" and ns.db.effects[spell]) then S.catalogue = nil end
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

-- The enchants known and whether the character enchants are asked for
-- every chat message, and working them out reads every recipe the
-- character knows: they are kept (`kept`) until what they come from
-- changes. The events that announce a change drop them (a profession
-- window read, a recipe learned, a skill line, a spell's text: see the
-- events at the end), and so does any change of the tables they are read
-- from: another character, another recipe list or catalogue, a recipe
-- more or less.
local kept -- { list, enchanter, c, recipes, effects, n }

-- Drops what is kept: worked out again when next asked.
function S.ForgetKnown()
	kept = nil
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- What is kept, worked out again when it no longer holds.
local function current()
	local c = charRecord()
	local recipes = c and type(c.recipes) == "table" and c.recipes or nil
	local effects = ns.db and type(ns.db.effects) == "table" and ns.db.effects or nil
	local n = recipes and count(recipes) or 0
	local k = kept
	if k and k.c == c and k.recipes == recipes and k.effects == effects and k.n == n then return k end
	local list, catalogue = {}, effects or {}
	for spell in pairs(recipes or {}) do
		local rec = catalogue[spell]
		if type(rec) == "table" and enchanting(rec.prof) then
			local r = S.Recipe(spell)
			if r then list[#list + 1] = r end
		end
	end
	table.sort(list, function(a, b) return a.spell < b.spell end)
	k = { list = list, c = c, recipes = recipes, effects = effects, n = n }
	kept = k
	return k
end

-- The enchants this character knows, by spell. The list is shared: a
-- caller that reorders or changes it makes its own copy.
function S.Known()
	return current().list
end

-- Whether the character of what is kept (`k`) enchants: the profession,
-- or an enchant known. Kept with it.
local function enchants(k)
	if k.enchanter == nil then
		local D = ns.Disenchant
		k.enchanter = (D and D.Rank and D.Rank() ~= nil) or #k.list > 0
	end
	return k.enchanter
end

-- Whether this character enchants: the profession, or an enchant known
-- (`list`: the enchants known, when the caller worked them out).
function S.Enchanter(list)
	if list then
		local D = ns.Disenchant
		if D and D.Rank and D.Rank() ~= nil then return true end
		return #list > 0
	end
	return enchants(current())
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
-- weapon's enchant fits a two-hander when it has none of its own; a
-- Deflection fits Defense («neck def»). Second
-- value: true when the number could not be checked (descriptions not read
-- yet: the highest rank known among them). Third: without a number and
-- two ranks or more known, all of them, the lowest first (the row says
-- the choice rather than guess it). nil when none fits.
function S.Match(ask, known)
	known = known or S.Known()
	local exact, loose = {}, {}
	for _, r in ipairs(known) do
		if sameStat(r.stat, ask.stat) then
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
	local alts
	if not ask.n and #list >= 2 then
		alts = {}
		for i, r in ipairs(list) do alts[i] = r end
		table.sort(alts, function(a, b) return higher(b, a) end)
	end
	return pick, unsure, alts
end

-- A rank as its recipe's name says it, the words that are not the slot's
-- or the stat's («Enchant Boots - Minor Agility»: «minor»; none: «base»),
-- with the figure its description gives: «minor +1».
function S.RankLabel(r)
	local name = tostring(r.name or "")
	-- After the dash; a French name says it in brackets («Enchantement de
	-- bottes (agilité mineure)»), a Spanish one after a colon.
	local right = name:match("%s%-%s(.+)$") or name:match("%((.-)%)%s*$") or name:match(":%s+(.+)$") or name
	local words = {}
	for w in right:gmatch("%S+") do
		local keep = false
		for part in fold(w):gmatch("%S+") do
			if not VOCAB[part] then keep = true end
		end
		if keep then words[#words + 1] = w end
	end
	local text = #words > 0 and clean(table.concat(words, " ")):lower() or T("base", "base")
	if r.bonus then text = text .. " +" .. r.bonus end
	return text
end

-- «a», «a o b», «a, b o c» / «a or b».
local function orList(list)
	if #list <= 1 then return list[1] or "" end
	return table.concat(list, ", ", 1, #list - 1) .. T(" o ", " or ") .. list[#list]
end

-- The choice an ask with no number leaves: «Stivali: Agilità (minor +1 o
-- greater +7?)».
function S.AltText(alts)
	local top = alts[#alts]
	local labels = {}
	for i, r in ipairs(alts) do labels[i] = S.RankLabel(r) end
	return string.format("%s: %s (%s?)", S.SlotLabel(top.slot), S.StatLabel(top.stat), orList(labels))
end

-- The slot and the stat a folded name says: its first slot (a two-hander
-- first), its first stat, the slot a stat names by itself.
local function slotStat(key)
	local slot, stat
	for _, e in ipairs(events(key)) do
		if e.kind == "slot" and (slot == nil or e.key == "twohand") then slot = e.key end
		if e.kind == "stat" and stat == nil then stat = e.key end
	end
	return slot or (stat and IMPLIED[stat]), stat
end

-- An ask's key in the demand: «boots:agi:7», «weapon:crusader:0» (a
-- number past 1000 is no rank: 0).
function S.AskKey(a)
	local slot, stat = S.X_SLOT[a.slot or ""], S.X_STAT[a.stat or ""]
	if not (slot and stat) then return S.OTHER end
	local n = tonumber(a.n)
	n = (n and n >= 0 and n <= 1000) and floor(n) or 0
	return string.format("%s:%s:%d", slot, stat, n)
end

-- And as the player reads it: «Stivali: Agilità +9», «Crociato».
function S.AskLabel(a)
	local text = (IMPLIED[a.stat] == a.slot) and S.StatLabel(a.stat) or (S.SlotLabel(a.slot) .. ": " .. S.StatLabel(a.stat))
	local n = tonumber(a.n)
	if n and n > 0 and n <= 1000 then text = text .. " +" .. floor(n) end
	return text
end

-- The enchant a recipe's name (as the client writes it) is, among those
-- the account's characters recorded: its spell, or nil.
local function effectByName(name)
	local key = fold(name)
	local effects = ns.db and type(ns.db.effects) == "table" and ns.db.effects or {}
	for spell, rec in pairs(effects) do
		if type(rec) == "table" and type(spell) == "number" and fold(clean(rec.name)) == key then return spell end
	end
	return nil
end

-- A link to an enchant the character does not know: its key in the
-- demand («spell:20011»; a recipe item's enchant by its spell when an
-- account's character recorded it, else by its slot and stat,
-- «bracer:stam:0»), its label and, for the latter, the ask it makes. nil
-- when nothing in it can be read.
function S.LinkKey(l)
	local spell = l.spell or (l.name and effectByName(l.name))
	if spell then
		local rec = ns.db and type(ns.db.effects) == "table" and ns.db.effects[spell]
		local name = type(rec) == "table" and rec.name or l.name or ("#" .. spell)
		return "spell:" .. floor(spell), cut(S.ShortName(clean(name)), 40)
	end
	local slot, stat = slotStat(fold(l.name))
	if not (slot and stat) then return nil end
	local a = { slot = slot, stat = stat }
	return S.AskKey(a), S.AskLabel(a), a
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
		if sameStat(r.stat, stat) and r.nums[n] then
			if found then return nil end
			found = r
		end
	end
	return found
end

-- What a read message asks of this character: { rows = { { spell, unsure,
-- alts } for each enchant it asks for and is known, or one { generic =
-- true } for an ask with no enchant named }, unknown = { { key, label }
-- for each enchant asked that is not known }, kind = "specific" (an
-- enchant named, known or not) | "generic" | "unread" (it asks for an
-- enchanter, by the generic words or by naming enchanting, but its
-- enchant could not be read: a slot, a stat or a link with no enchant
-- made of it) | nil (no ask; an advertisement) }.
function S.Classify(read, known)
	local out = { rows = {}, unknown = {} }
	if not read or read.seller then return out end
	known = known or S.Known()
	local seen, missed, unread = {}, {}, false
	local function add(r, unsure, alts)
		if r and not seen[r.spell] then
			seen[r.spell] = true
			out.rows[#out.rows + 1] = { spell = r.spell, unsure = unsure or nil, alts = alts }
		end
	end
	local function miss(key, label, ask)
		if key and not missed[key] then
			missed[key] = true
			out.unknown[#out.unknown + 1] = { key = key, label = label, ask = ask }
		end
	end
	for _, l in ipairs(read.links) do
		local r
		for _, k in ipairs(known) do
			if l.spell and k.spell == l.spell then r = k end
		end
		r = r or S.Named(l.name, known)
		if r then
			add(r)
		else
			local key, label, ask = S.LinkKey(l)
			if key then miss(key, label, ask) else unread = true end
		end
	end
	for _, a in ipairs(read.asks) do
		local r, unsure, alts = S.Match(a, known)
		if r then add(r, unsure, alts) else miss(S.AskKey(a), S.AskLabel(a), a) end
	end
	-- The highest rank known, all of them told when there is a choice.
	for _, list in ipairs(READ.ByName(read, known)) do
		table.sort(list, function(a, b) return a.spell ~= b.spell and higher(b, a) end)
		add(list[#list], nil, #list >= 2 and list or nil)
	end
	if #out.rows > 0 or #out.unknown > 0 then
		out.kind = "specific"
	elseif read.generic and #read.links == 0 and #read.asks == 0 then
		out.rows[1] = { generic = true }
		-- «LF enchanter for boots»: a generic ask in the panel, an ask not
		-- read in the demand.
		out.kind = read.hint and "unread" or "generic"
	elseif unread or read.generic or (read.ench and (read.ask or read.question or read.whisper)) then
		out.kind = "unread"
		-- «WTB lifestealing enchant», not read or not known: the player reads
		-- it and answers, rather than never see it.
		if read.ench and read.looking and #read.links == 0 then out.rows[1] = { generic = true } end
	end
	return out
end

-- The requests a read message makes this character able to answer (the
-- rows of S.Classify).
function S.Resolve(read, known)
	return S.Classify(read, known).rows
end

-- -------------------------------------------------- materials and price

local function itemName(id)
	local name = ns.Items and ns.Items.Name and ns.Items.Name(id)
	return clean(name or ("#" .. tostring(id)))
end

local function itemCount(id, bank)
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
-- `reagents`: another profession's recipe, as { { item, qty }… }
-- (Artisans.lua), in place of the enchant's own.
function S.Materials(spell, memo, reagents)
	local r = type(reagents) == "table" and { r = reagents } or S.Recipe(spell)
	local C, G = ns.CraftQueue, ns.Guard
	if not (r and #r.r > 0 and C and C.WorthOf) then return nil end
	memo = memo or {}
	local held = memo.held
	if not held then
		held = (ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings(true)) or function(id) return itemCount(id, true) end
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
	-- An essence: the other one of its tier split or combined, when that
	-- costs less (the same prices).
	if C.Convert then
		C.Convert(w, function(id)
			local m = memo[id]
			if not m then
				m = G and { G.Ask(id, memo) } or {}
				m.vendor = ns.VendorBuyPrice and ns.VendorBuyPrice(id) or false
				memo[id] = m
			end
			return m[2]
		end, bps)
	end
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
		elseif itemCount(x.i, false) < x.n then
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
-- nil before. A service logged as presumed counts once confirmed.
function S.TipMedian()
	local tips = {}
	for _, e in ipairs(S.Services()) do
		local t = type(e) == "table" and not e.presumed and tonumber(e.t)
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

-- ------------------------------------------------------ the player's fee
-- `fees = { [spellID] = copper }` in the character's record: the price the
-- player chose for an enchant it knows. It is the player's own: shown as
-- theirs, never a market figure or a statistic (the tips and their median
-- come from the services' money only).

-- The fee set for an enchant, in copper; nil when none.
function S.Fee(spell)
	local c = charRecord()
	local v = spell and c and type(c.fees) == "table" and tonumber(c.fees[spell]) or nil
	if not v or v ~= v or v <= 0 then return nil end
	return floor(v)
end

-- Sets the fee of an enchant (copper); 0 or nil clears it. Returns true
-- when the table changed.
function S.SetFee(spell, copper)
	spell = tonumber(spell)
	if not spell or spell <= 0 then return false end
	copper = floor(tonumber(copper) or 0)
	if copper <= 0 then
		local c = charRecord()
		if not (c and type(c.fees) == "table" and c.fees[spell]) then return false end
		c.fees[spell] = nil
		if next(c.fees) == nil then c.fees = nil end
	else
		local c = ns.Char()
		if not c then return false end
		c.fees = type(c.fees) == "table" and c.fees or {}
		c.fees[spell] = copper
	end
	S.Refresh()
	return true
end

-- An amount as the player types it: «3g», «2g 50s», «75s», «1g50s20c», a
-- bare number of gold («3», «2,5»). "" and «0» are 0 (no fee); nil when it
-- cannot be read or passes a million gold.
function S.ParseMoney(text)
	local s = tostring(text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" then return 0 end
	local bare = s:match("^(%d+[%.,]?%d*)$")
	if bare then
		local v = tonumber((bare:gsub(",", ".")))
		if not v or v > 1000000 then return nil end
		return floor(v * 10000 + 0.5)
	end
	local total, units = 0, { g = 10000, s = 100, c = 1 }
	local left = s:gsub("(%d+)%s*([gsc])", function(n, u)
		total = total + tonumber(n) * units[u]
		return " "
	end)
	if left:find("%S") or total > 1000000 * 10000 then return nil end
	return total
end

-- The price by the project's rule, never a typed figure: with the client's
-- materials a tip; with the player's, at least what they are worth plus
-- the tip. `m`: S.Materials (nil for a generic ask: the first line only).
-- With the player's own fee for the enchant (`fee`, copper): that fee,
-- said as theirs, and what their materials are worth.
function S.PriceLines(m, lang, fee)
	if fee then
		local out = { string.format(TL(lang, "La mia tariffa: %s (+ materiali se sono miei)", "My fee: %s (+ materials if mine)"), ns.Coins(fee)) }
		if m and m.cost then out[2] = string.format(TL(lang, "I miei materiali valgono %s", "My materials are worth %s"), ns.Coins(m.cost)) end
		return out
	end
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

-- The row's warning when the player's fee is below what their materials
-- for one cast are worth today; nil otherwise.
function S.FeeWarning(fee, m)
	if not (fee and m and m.cost and fee < m.cost) then return nil end
	return string.format(T("sotto il valore dei tuoi materiali (%s)", "below your materials' value (%s)"), ns.Coins(m.cost))
end

-- What the player paid for a unit of an item, on average: the addon's own
-- purchase records of this character (Queue.Record, the same ns.Paid that
-- the tooltips' «Pagate …» line reads) and the app's figure for older
-- units; nil when no purchase is known.
function S.PaidUnit(id)
	if not (id and ns.Paid) then return nil end
	local ok, p = pcall(ns.Paid, id, 1e9)
	local unit = ok and type(p) == "table" and tonumber(p.unit) or nil
	return (unit and unit > 0) and unit or nil
end

-- ------------------------------------------------------------- requests

local function shortName(who)
	return clean((tostring(who or ""):match("^([^%-]+)")) or tostring(who or ""))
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
				-- The same player's ask, now told: not one more request.
				row.replaced = true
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

-- Whether two names are the same player's: without the realm, and by the
-- first name alone when one of the two has no surname (the game gives a
-- player's name whole in the chat, in two parts for a unit).
function S.Same(a, b)
	if type(a) ~= "string" or type(b) ~= "string" then return false end
	a, b = shortName(a), shortName(b)
	if a == b then return true end
	local first, other = a:match("^(%S+) "), b:match("^(%S+) ")
	return not (first and other) and (first or a) == (other or b)
end

-- A unit's name, with its surname; nil when the game does not say it.
function S.UnitName(unit)
	if not UnitName then return nil end
	local ok, first, surname = pcall(UnitName, unit)
	if not ok or type(first) ~= "string" or ns.Secret(first) or first == "" then return nil end
	if type(surname) == "string" and not ns.Secret(surname) and surname ~= "" then return first .. " " .. surname end
	return first
end

-- The newest request of a player (their specific ask before a generic one).
function S.RowOf(name)
	local best
	for _, r in ipairs(S.list) do
		if S.Same(r.name, name) and (not best or (best.generic and not r.generic) or (best.generic == r.generic and r.last > best.last)) then best = r end
	end
	return best
end

-- The requests the character can fulfil now (an enchant it knows, the
-- service not done yet), the newest first: the terminal's Today line.
function S.ToFulfil()
	local out = {}
	for _, r in ipairs(S.Active()) do
		if r.spell and not r.served then out[#out + 1] = r end
	end
	return out
end

-- --------------------------------------------------- a request's path
-- Each row goes, at most once each: "p" a reply prepared (Rispondi wrote
-- it in the chat box: the Enter is the player's, never counted as sent),
-- "s" a reply sent (the game's CHAT_MSG_WHISPER_INFORM: the player
-- whispered that player), "o" a trade opened with them, "c" a service
-- done for them. The session counts each row once; the demand counts an
-- ask once, in the hour and the week the ask was counted in, and only an
-- ask that was counted (`row.ask`, from S.Tally).
S.STEP = { p = "prepared", s = "sent", o = "traded", c = "served" }

function S.Mark(row, step, now)
	local flag = S.STEP[step]
	if not (row and flag) or row[flag] then return false end
	row[flag] = true
	S.funnel[step] = S.funnel[step] + 1
	local a = row.ask
	if type(a) == "table" and not a.gone and not a[step] and a.h and a.w then
		a[step] = true
		S.Demand(step, nil, 1, now or ns.Now(), a.h, a.w)
	end
	return true
end

-- The furthest step of a row, as the row says it; nil before a reply.
-- (Each pair written out, so that it is a translation key.)
function S.StepText(row)
	if row.served then return T("servizio fatto", "service done") end
	if row.traded then return T("scambio aperto", "trade opened") end
	if row.joined then return T("nel gruppo", "in your group") end
	if row.invited then return T("invitato", "invited") end
	if row.sent then return T("risposta inviata", "reply sent") end
	if row.prepared then return T("risposta preparata", "reply prepared") end
	return nil
end

-- The game says the player whispered `target` (CHAT_MSG_WHISPER_INFORM:
-- text, then the player whispered): the rows of that player, with or
-- without their realm as the rows' dedupe compares names, are marked
-- «risposta inviata». The text is not read. Returns the rows marked.
function S.OnWhisperSent(_, target)
	S.informs = S.informs + 1
	if S.Blocked() or ns.Secret(target) or type(target) ~= "string" or target == "" then return 0 end
	local name, n, now = shortName(target), 0, ns.Now()
	for _, r in ipairs(S.Active()) do
		if r.name == name and S.Mark(r, "s", now) then n = n + 1 end
	end
	if n > 0 then S.Refresh() end
	return n
end

-- The footer's line: «Questa sessione: 12 richieste > 5 risposte inviate >
-- 2 scambi > 2 servizi»; nil before the first request or service.
function S.FunnelText()
	local f = S.funnel
	if f.n == 0 and f.c == 0 then return nil end
	local function part(n, it1, itn, en1, enn)
		if n == 1 then return "1 " .. T(it1, en1) end
		return n .. " " .. T(itn, enn)
	end
	return T("Questa sessione: ", "This session: ") .. table.concat({
		part(f.n, "richiesta", "richieste", "request", "requests"),
		part(f.s, "risposta inviata", "risposte inviate", "reply sent", "replies sent"),
		part(f.o, "scambio", "scambi", "trade", "trades"),
		part(f.c, "servizio", "servizi", "service", "services"),
	}, " > ")
end

-- ------------------------------------------------------------ the demand
-- In the character's record, counts only (docs/ADDON.md, «demand»):
--   demand = { v = 1, h = { [hourStart] = bucket }, w = { [weekStart] = bucket } }
--   bucket = { l = seconds listened, g = generic asks, u = asks not read,
--              k = { [spellID] = asks for an enchant the character knows },
--              x = { [key] = asks for one it does not know },
--              p, s, o, c = of the asks counted in this bucket, those whose
--              reply was prepared, sent, a trade opened, a service done
--              (each ask once; absent while 0) }
-- hourStart = floor(t / 3600) * 3600, weekStart = floor(t / 604800) *
-- 604800, t the game's UTC epoch seconds (ns.Now); hours kept 30 days,
-- weeks 400. x's keys: "spell:<id>" for a link, else "<slot>:<stat>:<n>"
-- (S.X_SLOT, S.X_STAT, the number or 0); past KEYS keys, "other:0:0".

-- The demand table of the character, created when `create`; nil for a
-- table of another version of the schema, which is left as it is.
function S.DemandTable(create)
	local c = charRecord() or (create and ns.Char()) or nil
	if not c then return nil end
	local d = c.demand
	if type(d) ~= "table" then
		if not create then return nil end
		d = { v = 1, h = {}, w = {} }
		c.demand = d
	end
	if d.v == nil then d.v = 1 end
	if d.v ~= 1 then return nil end
	if type(d.h) ~= "table" then d.h = {} end
	if type(d.w) ~= "table" then d.w = {} end
	return d
end

-- The hour and the week `now` falls in.
function S.Starts(now)
	return floor(now / S.HOUR) * S.HOUR, floor(now / S.WEEK) * S.WEEK
end

-- Removes the hours older than 30 days and the weeks older than 400: at
-- login, and when writing (once an hour). Returns how many went.
function S.Prune(now, d, force)
	d = d or S.DemandTable(false)
	if not d then return 0 end
	now = now or ns.Now()
	local hour, week = S.Starts(now)
	if not force and S.prunedAt == hour and S.prunedFor == d then return 0 end
	S.prunedAt, S.prunedFor = hour, d
	local gone = 0
	for start in pairs(d.h) do
		if type(start) ~= "number" or start < hour - S.KEEP_H then
			d.h[start] = nil
			gone = gone + 1
		end
	end
	for start in pairs(d.w) do
		if type(start) ~= "number" or start < week - S.KEEP_W then
			d.w[start] = nil
			gone = gone + 1
		end
	end
	return gone
end

local function bucketAt(set, start, create)
	local b = set[start]
	if type(b) ~= "table" then
		if not create then return nil end
		b = {}
		set[start] = b
	end
	b.l, b.g, b.u = floor(tonumber(b.l) or 0), floor(tonumber(b.g) or 0), floor(tonumber(b.u) or 0)
	if type(b.k) ~= "table" then b.k = {} end
	if type(b.x) ~= "table" then b.x = {} end
	for f in pairs(S.STEP) do
		local v = floor(tonumber(b[f]) or 0)
		b[f] = v > 0 and v or nil
	end
	return b
end

local function keys(t, skip)
	local n = 0
	for k in pairs(t) do
		if k ~= skip then n = n + 1 end
	end
	return n
end

-- One more ask in a bucket's k or x: a new key past KEYS goes to OTHER
-- (x keeps a place for it).
local function addKey(b, field, key)
	local t = b[field]
	if t[key] == nil then
		local room = field == "x" and (S.KEYS - 1) or S.KEYS
		if keys(t, field == "x" and S.OTHER or nil) >= room then t, key = b.x, S.OTHER end
	end
	t[key] = floor(tonumber(t[key]) or 0) + 1
end

-- Adds to the buckets of `now` (or of the hour and week given): `field`
-- "l" (`n` seconds), "g" or "u" (`n` asks, negative to take one back),
-- "k" or "x" (one ask for `key`), "p", "s", "o" or "c" (a step of an ask
-- counted, absent while 0). Returns the hour and the week written.
function S.Demand(field, key, n, now, hour, week)
	now = now or ns.Now()
	local h0, w0 = S.Starts(now)
	hour, week = hour or h0, week or w0
	local d = S.DemandTable(n > 0)
	if not d then return hour, week end
	S.Prune(now, d)
	for _, pair in ipairs({ { d.h, hour }, { d.w, week } }) do
		local b = bucketAt(pair[1], pair[2], n > 0)
		if b then
			if field == "k" or field == "x" then
				addKey(b, field, key)
			else
				local v = math.max(0, floor(tonumber(b[field]) or 0) + floor(n))
				if S.STEP[field] and v == 0 then v = nil end
				b[field] = v
			end
		end
	end
	return hour, week
end

-- Whether the player rests (a city, an inn), as the game says it.
local function resting()
	if type(IsResting) ~= "function" then return false end
	local ok, r = pcall(IsResting)
	return ok and not ns.Secret(r) and r == true
end

-- Whether the asks heard now count: resting, chat readable.
function S.Listening()
	return resting() and S.Blocked() == nil
end

-- A listening tick (about every TICK seconds): the seconds since the last
-- one, while an enchanter rests and chat is readable. Returns them.
function S.ListenTick(now)
	now = now or ns.Now()
	local last = S.lastTick
	S.lastTick = now
	local dt = last and (now - last) or S.TICK
	-- A tick held up (a loading screen) counts one tick and one more.
	dt = floor(math.min(dt, S.TICK * 2))
	if dt <= 0 or not S.Listening() or not S.Enchanter() then return 0 end
	S.listened = S.listened + dt
	S.Demand("l", nil, dt, now)
	return dt
end

-- Each player's asks counted lately (memory only): their last message,
-- each specific ask's record by key ("k:<spell>", "x:<key>"), the generic
-- and the unread ask counted, the last specific. A record { seen | at, h, w
-- (the hour and week it was counted in), field, key, p, s, o, c } is what a
-- row's path is counted against (`row.ask`).
local senders = {}

local function counted(field, n)
	S.counted[field] = math.max(0, S.counted[field] + n)
end

-- Counts a classified message in the demand, once per ask: the same
-- player's same ask within DEDUPE seconds of the last counts once, as the
-- panel's row; a specific ask takes the place of the same player's
-- generic or unread one (taken back), and a generic or unread ask beside
-- their specific one adds nothing. Returns the fields counted and the
-- asks' records by row ("k:<spell>", or "generic").
function S.Tally(name, cls, now)
	if not (cls and cls.kind) then return nil end
	-- A table of another version of the schema: nothing is counted.
	if not S.DemandTable(true) then return nil end
	now = now or ns.Now()
	for n, p in pairs(senders) do
		if now - p.last > S.DEDUPE then senders[n] = nil end
	end
	local p = senders[name]
	if not p then
		p = { asks = {} }
		senders[name] = p
	end
	p.last = now
	local out, recs = {}, {}
	-- An ask's record: a new one unless the same was seen within DEDUPE.
	local function once(key)
		local rec = p.asks[key]
		if rec and now - rec.seen <= S.DEDUPE then
			rec.seen = now
			return false, rec
		end
		rec = { seen = now }
		p.asks[key] = rec
		return true, rec
	end
	if cls.kind == "specific" then
		local before
		for _, field in ipairs({ "g", "u" }) do
			local e = p[field]
			if e and not e.gone and not e.moved and now - e.at <= S.DEDUPE then
				S.Demand(field, nil, -1, now, e.h, e.w)
				counted(field, -1)
				e.gone = true
				before = before or e
			end
		end
		for _, f in ipairs(cls.rows) do
			if f.spell then
				local new, rec = once("k:" .. f.spell)
				if new then
					rec.field, rec.key = "k", f.spell
					rec.h, rec.w = S.Demand("k", f.spell, 1, now)
					counted("k", 1)
					out[#out + 1] = "k"
					-- The steps of the generic ask it replaces stay where they
					-- were counted, and are not counted again.
					for step in pairs(before and S.STEP or {}) do rec[step] = before[step] end
				end
				recs["k:" .. f.spell] = rec
			end
		end
		for _, u in ipairs(cls.unknown) do
			local new, rec = once("x:" .. u.key)
			if new then
				rec.field, rec.key = "x", u.key
				rec.h, rec.w = S.Demand("x", u.key, 1, now)
				counted("x", 1)
				out[#out + 1] = "x"
			end
		end
		p.specific = now
		return out, recs
	end
	local field = cls.kind == "generic" and "g" or "u"
	if p.specific and now - p.specific <= S.DEDUPE then return out, recs end
	local e = p[field]
	if e and now - e.at <= S.DEDUPE then
		e.at = now
		recs.generic = e
		return out, recs
	end
	local h, w = S.Demand(field, nil, 1, now)
	e = { at = now, h = h, w = w, field = field }
	p[field] = e
	counted(field, 1)
	out[1] = field
	recs.generic = e
	return out, recs
end

-- The asks for enchants not known seen in the last hour (memory only, for
-- the panel's footer): { at, who, key, label, ask }, the same player's
-- same ask once within DEDUPE seconds.
S.unknownSeen = {}

local function noteUnknown(name, list, now)
	local log = S.unknownSeen
	for i = #log, 1, -1 do
		if now - log[i].at > 3600 then table.remove(log, i) end
	end
	for _, u in ipairs(list) do
		local same
		for _, e in ipairs(log) do
			if e.who == name and e.key == u.key and now - e.last <= S.DEDUPE then same = e end
		end
		if same then
			same.last = now
		elseif #log < 200 then
			log[#log + 1] = { at = now, last = now, who = name, key = u.key, label = clean(u.label), ask = u.ask }
		end
	end
end

-- The footer: «Ultima ora: 4 richieste che non sai fare (Crociato ×2,
-- Stivali: Agilità +9, …)»; nil when none.
function S.UnknownText(now)
	now = now or ns.Now()
	local groups, order, n = {}, {}, 0
	for _, e in ipairs(S.unknownSeen) do
		if now - e.at <= 3600 then
			n = n + 1
			local g = groups[e.key]
			if not g then
				-- Said in the addon's language of now when it is words.
				g = { label = e.ask and S.AskLabel(e.ask) or e.label, n = 0, first = #order }
				groups[e.key] = g
				order[#order + 1] = g
			end
			g.n = g.n + 1
		end
	end
	if n == 0 then return nil end
	table.sort(order, function(a, b)
		if a.n ~= b.n then return a.n > b.n end
		return a.first < b.first
	end)
	local parts = {}
	for i, g in ipairs(order) do
		if i > 3 then
			parts[#parts + 1] = "…"
			break
		end
		parts[#parts + 1] = g.n > 1 and (g.label .. " ×" .. g.n) or g.label
	end
	local list = table.concat(parts, ", ")
	if n == 1 then return string.format(T("Ultima ora: 1 richiesta che non sai fare (%s)", "Last hour: 1 request you cannot do (%s)"), list) end
	return string.format(T("Ultima ora: %d richieste che non sai fare (%s)", "Last hour: %d requests you cannot do (%s)"), n, list)
end

-- ---------------------------------------------------- the week, counted
-- The terminal's Services tab reads the week's bucket (`demand.w`) as it
-- is: the time listened, the asks counted and the enchants asked most,
-- counts only, no verdict (the app gives one). The current week, or the
-- previous one while the current is nearly empty (fewer than WEEK_FEW asks
-- and under an hour listened) and the previous counted more; TOP enchants.
S.TOP, S.WEEK_FEW = 5, 5

-- «6 h 20 min», «2 h», «45 min».
function S.Duration(seconds)
	local m = floor(math.max(0, tonumber(seconds) or 0) / 60)
	if m < 60 then return m .. " min" end
	if m % 60 == 0 then return floor(m / 60) .. " h" end
	return string.format("%d h %d min", floor(m / 60), m % 60)
end

-- A demand key of `x` as an ask: «boots:agi:7» is { slot = "boots", stat =
-- "agility", n = 7 }; nil for a link's key or OTHER.
local X_SLOT_OF, X_STAT_OF = {}, {}
for k, v in pairs(S.X_SLOT) do X_SLOT_OF[v] = k end
for k, v in pairs(S.X_STAT) do X_STAT_OF[v] = k end
function S.KeyAsk(key)
	local slot, stat, n = tostring(key or ""):match("^(%w+):(%w+):(%d+)$")
	slot, stat = X_SLOT_OF[slot or ""], X_STAT_OF[stat or ""]
	if not (slot and stat) then return nil end
	n = tonumber(n)
	return { slot = slot, stat = stat, n = (n and n > 0) and n or nil }
end

-- An enchant by its spell, short («Boots Greater Agility»), as an
-- account's character recorded it; «#20011» otherwise.
local function spellLabel(spell)
	local rec = ns.db and type(ns.db.effects) == "table" and ns.db.effects[spell]
	local name = type(rec) == "table" and type(rec.name) == "string" and rec.name ~= "" and rec.name or nil
	if not name and tonumber(spell) then
		local n = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(tonumber(spell)))
			or (GetSpellInfo and (GetSpellInfo(tonumber(spell))))
		if type(n) == "string" and n ~= "" then name = n end
	end
	return name and cut(S.ShortName(clean(name)), 40) or ("#" .. tostring(spell))
end

-- A week's bucket as saved, read without writing: { l, g, u, k = {}, x =
-- {} } with 0 for what is absent or not a count.
local function readBucket(b)
	local out = { l = 0, g = 0, u = 0, k = {}, x = {} }
	if type(b) ~= "table" then return out end
	for _, f in ipairs({ "l", "g", "u" }) do
		local v = tonumber(b[f])
		out[f] = (v and v > 0) and floor(v) or 0
	end
	for _, f in ipairs({ "k", "x" }) do
		for key, v in pairs(type(b[f]) == "table" and b[f] or {}) do
			v = tonumber(v)
			if v and v > 0 then out[f][key] = floor(v) end
		end
	end
	return out
end

-- One week: { start, l (seconds listened), n (asks counted), k (for
-- enchants the character knows), x (for those it does not), g (generic), u
-- (not read), top = { { label, n, known, spell } } the TOP enchants asked
-- most: `known` is whether the character knows it now (a link's spell
-- among its enchants, words by the rank they name, as a request is
-- matched), `spell` the enchant it knows for it }.
local function weekAt(d, start, known)
	local b = readBucket(d and d.w[start])
	local w = { start = start, l = b.l, g = b.g, u = b.u, k = 0, x = 0, top = {} }
	local mine = {}
	for _, r in ipairs(known) do mine[r.spell] = true end
	local list = {}
	for spell, n in pairs(b.k) do
		w.k = w.k + n
		if tonumber(spell) then list[#list + 1] = { key = "k:" .. spell, label = spellLabel(tonumber(spell)), n = n, known = true, spell = tonumber(spell) } end
	end
	for key, n in pairs(b.x) do
		w.x = w.x + n
		local id = tonumber(tostring(key):match("^spell:(%d+)$"))
		local a = not id and S.KeyAsk(key)
		if id then
			list[#list + 1] = { key = "x:" .. key, label = spellLabel(id), n = n, known = mine[id] == true, spell = mine[id] and id or nil }
		elseif a then
			local r, unsure = S.Match(a, known)
			local sure = r ~= nil and not unsure
			list[#list + 1] = { key = "x:" .. key, label = S.AskLabel(a), n = n, known = sure, spell = sure and r.spell or nil }
		end
	end
	w.n = w.k + w.x + w.g + w.u
	table.sort(list, function(p, q)
		if p.n ~= q.n then return p.n > q.n end
		if p.known ~= q.known then return p.known end
		if p.label ~= q.label then return p.label < q.label end
		return p.key < q.key
	end)
	for i = 1, math.min(#list, S.TOP) do w.top[i] = list[i] end
	return w
end

-- The week the tab shows: the current one, or the previous while the
-- current is nearly empty (`previous` = true; `current` = the current
-- week's, to say why). It counts nothing and creates no demand table.
function S.Week(now)
	now = now or ns.Now()
	local d = S.DemandTable(false)
	local known = S.Known()
	local _, start = S.Starts(now)
	local cur = weekAt(d, start, known)
	if cur.n < S.WEEK_FEW and cur.l < S.HOUR then
		local prev = weekAt(d, start - S.WEEK, known)
		if prev.n > cur.n then
			prev.previous, prev.current = true, cur
			return prev
		end
	end
	return cur
end

-- How often an enchant was asked for in chat in the last 30 days, heard by
-- the account's characters of this side of this realm: { n (asks: a floor,
-- what was said while one of them listened), l (seconds listened) }. Asks
-- by a link count for its spell; those by a slot and a stat for the
-- enchant they mean among the ones recorded (S.Match: the number asked,
-- without one the highest rank). Counted once a minute for every enchant:
-- a tooltip asks each time it is drawn, a list for each of its formulas.
S.ASKED, S.RARELY, S.HEARD_ENOUGH = 10, 2, 20 * 3600 -- the app's thresholds (capital-core services.rs): asked for, rarely, in how long
local askedKept
local function askedAll(now)
	local db = ns.db
	local out = { db = db, at = now, l = 0, n = {} }
	local chars = db and type(db.characters) == "table" and db.characters or {}
	local here = UnitGUID and chars[UnitGUID("player")] or nil
	if type(here) ~= "table" then return out end
	local words = {}
	local from = floor(now / S.HOUR) * S.HOUR - S.KEEP_H
	for _, c in pairs(chars) do
		local d = type(c) == "table" and type(c.demand) == "table" and c.demand.v == 1 and c.demand or nil
		if d and type(d.h) == "table" and (c.faction or here.faction) == here.faction and (c.region or here.region) == here.region and (c.ruleset or here.ruleset) == here.ruleset then
			for start, b in pairs(d.h) do
				if type(start) == "number" and start >= from then
					local r = readBucket(b)
					out.l = out.l + r.l
					for id, n in pairs(r.k) do
						id = tonumber(id)
						if id then out.n[id] = (out.n[id] or 0) + n end
					end
					for key, n in pairs(r.x) do words[key] = (words[key] or 0) + n end
				end
			end
		end
	end
	local every
	for key, n in pairs(words) do
		local id = tonumber(key:match("^spell:(%d+)$"))
		local ask = not id and S.KeyAsk(key) or nil
		if ask then
			if not every then
				every = {}
				for spell, rec in pairs(type(db.effects) == "table" and db.effects or {}) do
					local r = type(rec) == "table" and enchanting(rec.prof) and S.Recipe(spell) or nil
					if r then every[#every + 1] = r end
				end
				table.sort(every, function(a, b) return a.spell < b.spell end)
			end
			local r, unsure = S.Match(ask, every)
			id = r and not unsure and r.spell or nil
		end
		if id then out.n[id] = (out.n[id] or 0) + n end
	end
	return out
end

function S.AskedFor(spell, now)
	now = now or ns.Now()
	local k = askedKept
	if not k or k.db ~= ns.db or now < k.at or now - k.at >= 60 then
		k = askedAll(now)
		askedKept = k
	end
	return { n = k.n[spell] or 0, l = k.l }
end

-- -------------------------------------------- a generic ask, told after
-- Once the player has talked to them, a generic row («cerca un
-- incantatore») can say what it was for: an enchant the character knows,
-- or one it cannot make (a slot and a stat). Once per row: the row shows
-- it, and the ask's count moves, in the hour and the week it was counted
-- in, from g (or u, an ask not read) to k[spellID] (or x["slot:stat:0"]).
-- An ask that was not counted (not resting) moves nothing.

-- The enchants known, to choose from: by slot and stat, the highest rank
-- first.
function S.KnownChoices()
	local list = {}
	for i, r in ipairs(S.Known()) do list[i] = r end
	table.sort(list, function(a, b)
		local ra, rb = SLOT_RANK[a.slot or "other"] or 99, SLOT_RANK[b.slot or "other"] or 99
		if ra ~= rb then return ra < rb end
		local sa, sb = a.stat and S.StatLabel(a.stat) or "~", b.stat and S.StatLabel(b.stat) or "~"
		if sa ~= sb then return sa < sb end
		return a.spell ~= b.spell and higher(a, b)
	end)
	return list
end

-- `choice`: { spell } (an enchant known) or { slot, stat } (one not
-- known). Returns true when the row was told now.
function S.ClassifyRow(row, choice, now)
	if not (row and row.generic) or row.classified or type(choice) ~= "table" then return false end
	now = now or ns.Now()
	local field, key, ask
	if choice.spell then
		local known
		for _, r in ipairs(S.Known()) do
			if r.spell == choice.spell then known = r end
		end
		if not known then return false end
		field, key = "k", choice.spell
	else
		if not (S.X_SLOT[choice.slot or ""] and S.X_STAT[choice.stat or ""]) then return false end
		ask = { slot = choice.slot, stat = choice.stat }
		field, key = "x", S.AskKey(ask)
	end
	local a = row.ask
	if type(a) == "table" and not a.gone and not a.moved and a.h and a.w and (a.field == "g" or a.field == "u") then
		S.Demand(a.field, nil, -1, now, a.h, a.w)
		counted(a.field, -1)
		S.Demand(field, key, 1, now, a.h, a.w)
		counted(field, 1)
		a.field, a.key, a.moved, a.seen = field, key, true, now
		-- The same ask from them a moment later is this one.
		local p = senders[row.name]
		if p then p.asks[field .. ":" .. key] = a end
	end
	row.classified = true
	if field == "k" then
		row.spell, row.generic, row.unsure, row.alts = key, nil, nil, nil
		row.key = row.name .. "|" .. key
	else
		row.unknownAsk = ask
		noteUnknown(row.name, { { key = key, label = S.AskLabel(ask), ask = ask } }, now)
	end
	S.Refresh()
	return true
end

-- The index of the Trade channel the game numbers for this character, as
-- its own messages say (zone channel 2); nil until one was seen.
S.tradeIndex = nil

-- A channel message: its zone channel id and base name, never secret (the
-- self-test's note lists them: which ids Forever's channels have).
function S.NoteChannel(zoneChannelID, channelBase, channelIndex)
	local z = not ns.Secret(zoneChannelID) and tonumber(zoneChannelID)
	if not z then return end
	if z == 2 and not ns.Secret(channelIndex) and tonumber(channelIndex) then S.tradeIndex = tonumber(channelIndex) end
	if z <= 0 or S.channels[z] then return end
	local n = 0
	for _ in pairs(S.channels) do n = n + 1 end
	if n >= 12 then return end
	S.channels[z] = (type(channelBase) == "string" and not ns.Secret(channelBase) and channelBase ~= "") and cut(clean(channelBase), 24) or "?"
end

-- ---------------------------------------------------- other enchanters
-- Their adverts are no request; the buyer's tab shows who offers what. In
-- this file's memory only, never saved: the seller's name (a whisper needs
-- it), when, the language and the enchants the advert names.

-- An advert's enchants: { key, spell, name (folded), slot, stat, n }: a
-- link's spell (a recipe item's by the spell your characters recorded under
-- the name it teaches, else that name), and each slot and stat it names,
-- with its number. SELLER_OFFERS at most.
function S.Offers(read)
	local out, seen = {}, {}
	local function add(o)
		if o.key and not seen[o.key] and #out < S.SELLER_OFFERS then
			seen[o.key] = true
			out[#out + 1] = o
		end
	end
	for _, l in ipairs(read and read.links or {}) do
		local name = (type(l.name) == "string" and l.name ~= "") and cut(fold(l.name), 80) or nil
		local spell = l.spell or (l.name and effectByName(l.name))
		if spell then
			add({ key = "spell:" .. floor(spell), spell = spell, name = name })
		elseif name then
			add({ key = "name:" .. name, name = name })
		end
	end
	for _, a in ipairs(read and read.pairs or {}) do
		add({ key = S.AskKey(a), slot = a.slot, stat = a.stat, n = a.n })
	end
	return out
end

-- The sellers not seen for SELLER_KEEP seconds go.
function S.ExpireSellers(now)
	now = now or ns.Now()
	for i = #S.sellers, 1, -1 do
		if now - S.sellers[i].last > S.SELLER_KEEP then table.remove(S.sellers, i) end
	end
end

-- An advert: its seller kept with the enchants it names (a seller already
-- kept is refreshed and adds them; a new one naming none is not kept).
-- SELLER_MAX sellers at most, the one seen longest ago leaves.
function S.NoteSeller(sender, read, now)
	now = now or ns.Now()
	S.ExpireSellers(now)
	local name = shortName(sender)
	if name == "" then return nil end
	local offers = S.Offers(read)
	local s
	for _, x in ipairs(S.sellers) do
		if x.name == name then s = x end
	end
	if not s then
		if #offers == 0 then return nil end
		s = { name = name, at = now, offers = {} }
		S.sellers[#S.sellers + 1] = s
		while #S.sellers > S.SELLER_MAX do
			local old = 1
			for i, x in ipairs(S.sellers) do
				if x.last and x.last < (S.sellers[old].last or now) then old = i end
			end
			table.remove(S.sellers, old)
		end
	end
	s.who, s.last, s.lang = clean(sender), now, read.lang or s.lang
	local have = {}
	for _, o in ipairs(s.offers) do have[o.key] = true end
	for _, o in ipairs(offers) do
		if not have[o.key] and #s.offers < S.SELLER_OFFERS then
			have[o.key] = true
			s.offers[#s.offers + 1] = o
		end
	end
	if S.frame and S.frame:IsShown() and S.Mode() == "buyer" then S.Refresh() end
	return s
end

-- Whether an advert's enchant is the catalogue's entry `e`: the same
-- spell, the same name, or the same slot and stat (its number, when the
-- advert gives one, among those the entry's description says).
local function fits(o, e)
	if o.spell and o.spell == e.spell then return true end
	if o.name and o.name == (e.r and e.r.key or fold(e.name)) then return true end
	if o.slot and o.stat and o.slot == e.slot and sameStat(o.stat, e.stat) then
		if not o.n or o.n == 0 then return true end
		return e.r ~= nil and e.r.nums[o.n] == true
	end
	return false
end

-- The sellers seen offering `e` this session, the last seen first.
function S.SellersFor(e, now)
	now = now or ns.Now()
	S.ExpireSellers(now)
	local out = {}
	if not e then return out end
	for _, s in ipairs(S.sellers) do
		for _, o in ipairs(s.offers) do
			if fits(o, e) then
				out[#out + 1] = s
				break
			end
		end
	end
	table.sort(out, function(a, b)
		if a.last ~= b.last then return a.last > b.last end
		return a.name < b.name
	end)
	return out
end

-- «Offerto da 3 incantatori in questa sessione: Aldo (5 minuti fa), …»;
-- none: «Offerto da: nessuno in questa sessione».
function S.OfferText(e, list)
	list = list or S.SellersFor(e)
	if #list == 0 then return T("Offerto da: nessuno in questa sessione", "Offered by: no one this session") end
	local names = {}
	for i, s in ipairs(list) do
		if i > S.SELLER_SHOW then
			names[#names + 1] = "…"
			break
		end
		names[i] = string.format("%s (%s)", clean(s.name), S.Age(s.last))
	end
	local head = #list == 1 and T("Offerto da 1 incantatore in questa sessione: ", "Offered by 1 enchanter this session: ")
		or string.format(T("Offerto da %d incantatori in questa sessione: ", "Offered by %d enchanters this session: "), #list)
	return head .. table.concat(names, ", ")
end

-- ------------------------------------------------------------- the chat

-- A cheap look before reading, for a character without Enchanting (only
-- adverts are kept for it): a link, or enchanting named.
local function mayAdvertise(msg)
	if msg:find("|H", 1, true) then return true end
	local low = msg:lower()
	return low:find("nch", 1, true) ~= nil or low:find("ncant", 1, true) ~= nil
end

-- A chat message: a request this character can answer is listed, and the
-- ask counted in the demand while it rests; an advert is kept for the
-- buyer's tab (any character). Returns the requests added or refreshed
-- (for the tests).
function S.OnChat(event, msg, sender, _, _, _, _, zoneChannelID, channelIndex, channelBase, _, _, guid)
	if event == "CHAT_MSG_CHANNEL" then
		-- (The network's own channel is not for people: nobody sees it.)
		if ns.Network and ns.Network.OwnChannel(channelBase) then return nil end
		S.NoteChannel(zoneChannelID, channelBase, channelIndex)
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
	msg = cut(msg, S.MAX_READ)
	-- The cheap tests first (the flag is kept with the enchants known, see
	-- S.Known): a character without Enchanting reads only what may be an
	-- advert, and never needs the enchants.
	local k = current()
	local enchanter = enchants(k)
	if not enchanter and not mayAdvertise(msg) then return nil end
	local known = enchanter and k.list or {}
	local now = ns.Now()
	local read = S.Read(msg, event == "CHAT_MSG_WHISPER")
	if read.seller then
		S.NoteSeller(sender, read, now)
		return nil
	end
	if not enchanter then return nil end
	local cls = S.Classify(read, known)
	local name = shortName(sender)
	local recs
	if cls.kind and S.Listening() then recs = select(2, S.Tally(name, cls, now)) end
	if #cls.unknown > 0 then noteUnknown(name, cls.unknown, now) end
	local found = cls.rows
	if #found == 0 then
		if #cls.unknown > 0 then S.Refresh() end
		return nil
	end
	local text, at = S.Readable(msg), where(event, zoneChannelID, channelBase, channelIndex)
	local rows, fresh = {}, {}
	for _, f in ipairs(found) do
		local row, new = S.Add({ who = clean(sender), name = name, key = name .. "|" .. tostring(f.spell or "generic"), text = text, spell = f.spell,
			generic = f.generic or nil, unsure = f.unsure, alts = f.alts, lang = read.lang, where = at })
		if not new and row.spell == f.spell then row.alts = f.alts end
		-- The ask counted for this row: its path is counted against it.
		local rec = recs and ((row.spell and recs["k:" .. row.spell]) or (row.generic and not row.classified and recs.generic)) or nil
		if rec then row.ask = rec end
		rows[#rows + 1] = row
		if new then
			fresh[#fresh + 1] = row
			if not row.replaced then S.funnel.n = S.funnel.n + 1 end
		end
	end
	S.seen = S.seen + #rows
	if #fresh > 0 then S.Notify(fresh) else S.Refresh() end
	return rows
end

-- ------------------------------------------------- the chat box, no send

-- In a battleground or during a raid boss the game refuses a message an
-- addon wrote in the chat box, even with the player's own Enter: there the
-- same line is given to copy, and pasted by hand it goes. Returns whether
-- it was given.
local function toCopy(line)
	if S.Blocked() ~= "chat" or not (ns.Items and ns.Items.Copy) then return false end
	ns.Print(T("Qui il gioco blocca i messaggi scritti da un addon: copia il testo e incollalo tu nella chat.", "Here the game blocks messages written by an addon: copy the text and paste it in the chat yourself."))
	return ns.Items.Copy(line, T("Da incollare nella chat", "To paste in the chat")) ~= false
end

-- Opens the chat box with `text` written in it, never sent: the player
-- presses Enter. The client's ChatFrameUtil (Forever's own UI source); the
-- old global only where the client still has it.
function S.OpenChat(text)
	text = cut(clean(text), 255)
	if toCopy(text) then return true end
	local U = ChatFrameUtil
	local open = (type(U) == "table" and type(U.OpenChat) == "function" and U.OpenChat) or (type(ChatFrame_OpenChat) == "function" and ChatFrame_OpenChat) or nil
	if not open then return false end
	return (pcall(open, text))
end

-- A whisper to `who` written in the chat box, never sent.
function S.OpenWhisper(who, text)
	who = clean(who)
	local U = ChatFrameUtil
	if type(U) == "table" and type(U.SendTellWithMessage) == "function" and S.Blocked() ~= "chat" then
		return (pcall(U.SendTellWithMessage, who, cut(clean(text), 255)))
	end
	return S.OpenChat("/w " .. who .. " " .. cut(clean(text), 255 - #who - 4))
end

-- The whisper that answers a request, in its language: the enchant and
-- the two prices (or the player's own fee for it), or for a generic ask
-- what they need. An ask that left the rank open names the highest known
-- and says so.
function S.ReplyText(row, lang)
	lang = OUT(lang or row.lang)
	local r = row.spell and S.Recipe(row.spell)
	local parts
	if r then
		if row.alts then
			parts = { string.format(TL(lang, "Ciao! Posso farti %s (o un grado più basso: dimmi quale).", "Hi! I can do %s (or a lower rank: tell me which)."), r.name) }
		else
			parts = { string.format(TL(lang, "Ciao! Posso farti %s.", "Hi! I can do %s."), r.name) }
		end
		for _, l in ipairs(S.PriceLines(S.Materials(row.spell), lang, S.Fee(row.spell))) do parts[#parts + 1] = l .. "." end
		parts[#parts + 1] = TL(lang, "Aprimi lo scambio quando vuoi.", "Open a trade whenever you like.")
	else
		parts = { TL(lang, "Ciao! Sono un incantatore: cosa ti serve?", "Hi! I am an enchanter: what do you need?"), S.PriceLines(nil, lang)[1] .. "." }
	end
	return cut(clean(table.concat(parts, " ")), 240)
end

-- Writes the reply in the chat box; the row is marked «risposta
-- preparata» (the click that wrote it: whether the player pressed Enter
-- only the game's CHAT_MSG_WHISPER_INFORM says, S.OnWhisperSent).
function S.Reply(row)
	if not row then return false end
	local ok = S.OpenWhisper(row.who, S.ReplyText(row))
	if ok then S.Mark(row, "p") end
	S.Refresh()
	return ok
end

-- ------------------------------------------------------------ the invite
-- «Invita»: one click invites the player who asked into the group, never
-- by itself, and only on a request the character can answer (an enchant
-- it knows, or an ask for an enchanter: the only rows there are; not one
-- marked as for an enchant it cannot make, not one served). When they
-- join, the greeting for the group is written in the chat box and the
-- player sends it with Enter: at once if the player stands still, out of
-- combat and is not already typing (the chat box would take the keys of
-- someone moving), otherwise the row's button, now «Saluta», writes it and
-- a short message says they joined. Nothing is counted in the demand.

-- Whether a row may be invited.
function S.CanInvite(row)
	if type(row) ~= "table" or row.served or row.unknownAsk then return false end
	return row.spell ~= nil or row.generic == true
end

local function call(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, v = pcall(fn, ...)
	if ok then return v end
	return nil
end

-- Whether the player who asked is in the player's group now (by the name
-- with and without the realm; a name the game keeps secret is not).
function S.InGroup(row)
	if type(row) ~= "table" or not call(IsInGroup) then return false end
	for _, who in ipairs({ row.who, row.name }) do
		if type(who) == "string" and who ~= "" and not ns.Secret(who) then
			if call(UnitInParty, who) or call(UnitInRaid, who) then return true end
		end
	end
	return false
end

-- Whether the player can invite now: alone, or leading the group (or
-- assisting a raid) with room in it. Returns ok, why.
function S.InviteRoom()
	if not call(IsInGroup) then return true end
	local raid = call(IsInRaid) and true or false
	if not (call(UnitIsGroupLeader, "player") or (raid and call(UnitIsGroupAssistant, "player"))) then
		return false, T("Non guidi il gruppo: invita chi lo guida.", "You do not lead the group: the leader invites.")
	end
	if (tonumber(call(GetNumGroupMembers)) or 0) >= (raid and 40 or 5) then
		return false, T("Il gruppo è pieno.", "The group is full.")
	end
	return true
end

-- Invites the player who asked (the game's C_PartyInfo.InviteUnit, the
-- old InviteUnit on a client without it); the row says «invitato».
function S.Invite(row)
	if not S.CanInvite(row) then return false end
	if S.InGroup(row) then return S.Greet(row) end
	if not S.InviteRoom() then return false end
	local P = C_PartyInfo
	local fn = (type(P) == "table" and type(P.InviteUnit) == "function" and P.InviteUnit) or InviteUnit
	if type(fn) ~= "function" or not pcall(fn, row.who) then return false end
	row.invited = true
	S.Refresh()
	return true
end

-- Where the player is, as the game names it: «Trade District, Stormwind
-- City»; nil when the game does not say.
function S.Place()
	local zone = call(GetRealZoneText) or call(GetZoneText)
	if type(zone) ~= "string" or zone == "" then return nil end
	local sub = call(GetSubZoneText)
	if type(sub) == "string" and sub ~= "" and sub ~= zone then return sub .. ", " .. zone end
	return zone
end

-- The greeting for the group once they joined, in the request's language
-- (as the reply): the enchant and its price, where the player is and how
-- the trade goes; for a generic ask, what they need and where.
function S.GreetText(row, lang)
	lang = OUT(lang or row.lang)
	local r = row.spell and S.Recipe(row.spell)
	local parts
	if r then
		parts = { string.format(TL(lang, "Ciao, benvenuto! %s.", "Hi, welcome! %s."), r.name) }
		for _, l in ipairs(S.PriceLines(S.Materials(row.spell), lang, S.Fee(row.spell))) do parts[#parts + 1] = l .. "." end
	else
		parts = { TL(lang, "Ciao, benvenuto! Che incantamento ti serve?", "Hi, welcome! Which enchant do you need?") }
	end
	local place = S.Place()
	if place then parts[#parts + 1] = string.format(TL(lang, "Sono a %s.", "I'm at %s."), place) end
	if r then
		parts[#parts + 1] = TL(lang, "Quando sei vicino aprimi lo scambio e metti l'oggetto nell'ultimo spazio in basso.",
			"When you're close, open a trade and put the item in the bottom slot.")
	end
	return cut(clean(table.concat(parts, " ")), 240)
end

-- Writes the greeting in the chat box, to the group (to the raid in a
-- raid); the player sends it with Enter.
function S.Greet(row)
	if type(row) ~= "table" then return false end
	local ok = S.OpenChat((call(IsInRaid) and "/ra " or "/p ") .. S.GreetText(row))
	if ok then row.greeted = true end
	S.Refresh()
	return ok
end

-- Whether the chat box may open by itself now: out of combat, standing
-- still, no chat box already open.
function S.MayOpenChat()
	if ns.InCombat() or S.Blocked() == "chat" then return false end
	local speed = call(GetUnitSpeed, "player")
	if type(speed) == "number" and speed > 0 then return false end
	local U = ChatFrameUtil
	local active = call(type(U) == "table" and U.GetActiveWindow or nil) or call(ChatEdit_GetActiveWindow)
	return active == nil
end

-- The group changed (GROUP_ROSTER_UPDATE): a player invited from a row who
-- joined gets the greeting written, or the row's «Saluta» and a message.
-- Returns the rows that joined.
function S.OnRoster()
	local joined = {}
	for _, r in ipairs(S.Active()) do
		if r.invited and not r.joined and S.InGroup(r) then
			r.joined = true
			joined[#joined + 1] = r
		end
	end
	if #joined == 0 then return joined end
	local first = joined[1]
	if S.MayOpenChat() then
		S.Greet(first)
	else
		S.alertWay = S.ShowAlert(string.format(T("%s è nel gruppo: «Saluta» scrive il messaggio per il gruppo.", "%s joined your group: «Greet» writes the message for the group."), clean(first.name)))
		S.Refresh()
	end
	return joined
end

-- «Enchant Boots - Greater Agility» → «Boots Greater Agility»; on a
-- German, French or Spanish client «Stiefel verzaubern - Große
-- Beweglichkeit» → «Stiefel Große Beweglichkeit», «Enchantement de bottes
-- (agilité supérieure)» → «bottes agilité supérieure», «Encantar botas:
-- agilidad superior» → «botas agilidad superior».
function S.ShortName(name)
	name = tostring(name or "")
	local left, right = name:match("^(.-)%s+[Vv]erzaubern%s+%-%s+(.+)$")
	if not left then left, right = name:match("^Enchantement%s+d['e]%s*(.-)%s*%((.-)%)%s*$") end
	if not left then left, right = name:match("^Encantar%s+(.-)%s*[:%-]%s+(.+)$") end
	if not left then left, right = name:match("^%S+%s+(.-)%s+%-%s+(.+)$") end
	if left and right then return left .. " " .. right end
	return name
end

-- The enchants for the ad: the highest rank of each slot and stat known,
-- the ones whose materials are worth most today first (the enchants
-- players pay most for; an enchant with a material of no price after),
-- each with the player's fee when one is set.
function S.AdEntries()
	local best = {}
	for _, r in ipairs(S.Known()) do
		local key = (r.slot and r.stat) and (r.slot .. ":" .. r.stat) or ("#" .. r.spell)
		if not best[key] or higher(r, best[key]) then best[key] = r end
	end
	local memo, out = {}, {}
	for _, r in pairs(best) do
		local m = S.Materials(r.spell, memo)
		out[#out + 1] = { r = r, cost = m and m.cost or nil, fee = S.Fee(r.spell) }
	end
	table.sort(out, function(a, b)
		if (a.cost ~= nil) ~= (b.cost ~= nil) then return a.cost ~= nil end
		if a.cost and b.cost and a.cost ~= b.cost then return a.cost > b.cost end
		return a.r.spell > b.r.spell
	end)
	return out
end

-- The ad's line: six enchants at most, short; an enchant with the
-- player's fee says it («Weapon Crusader (tariffa 3g)») and the end says
-- whose fees they are.
function S.AdText()
	local head = "Enchanter available: "
	local tails = {
		none = ". With your materials: a tip. Whisper me!",
		all = ". My fees + materials if mine. Whisper me!",
		some = ". My fees + materials if mine; others: a tip. Whisper me!",
	}
	local function tail(n, fees) return (fees == 0 and tails.none) or (fees == n and tails.all) or tails.some end
	local names, fees = {}, 0
	for _, e in ipairs(S.AdEntries()) do
		if #names >= 6 then break end
		local n = clean(S.ShortName(e.r.name)) .. (e.fee and string.format(" (fee %s)", ns.Coins(e.fee)) or "")
		local f = fees + (e.fee and 1 or 0)
		local list = table.concat(names, ", ") .. (#names > 0 and ", " or "") .. n
		if #head + #list + #tail(#names + 1, f) > 200 then break end
		names[#names + 1] = n
		fees = f
	end
	if #names == 0 then return "Enchanter available. With your materials: a tip. Whisper me!" end
	return head .. table.concat(names, ", ") .. tail(#names, fees)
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

-- ------------------------------------------------------------- the buyer
-- «Cerco un incantamento»: for any character, an enchant to ask for.

local NONE = {}

-- The enchants to pick from: those the account's characters recorded in
-- the Enchanting window (`effects`, learned or not, with one cast's
-- materials) and the enchanting recipes of the app's export (AppData's
-- `recipes`, by the item that teaches them: a name, no materials), each
-- name once. { key, spell | item, name, slot ("other" when its name says
-- none), stat, r (S.Recipe, for an effect), app, known (this character
-- knows it) }, by slot (S.SLOT_ORDER), the recorded ones first, then by
-- stat, the highest rank first. The world catalogue lists no enchant's
-- materials: it adds none.
function S.Catalogue()
	local db = ns.db
	local effects = db and type(db.effects) == "table" and db.effects or NONE
	local d = ns.AppData and ns.AppData()
	local recipes = type(d) == "table" and type(d.recipes) == "table" and d.recipes or NONE
	local c = charRecord()
	local mine = c and type(c.recipes) == "table" and c.recipes or {}
	local n, m = 0, 0
	for _ in pairs(effects) do n = n + 1 end
	for _ in pairs(mine) do m = m + 1 end
	local stamp = table.concat({ tostring(effects), n, tostring(recipes), m, ns.Language() }, ":")
	if S.catalogue and S.catalogueStamp == stamp then return S.catalogue end
	local out, names = {}, {}
	for spell, rec in pairs(effects) do
		if type(spell) == "number" and type(rec) == "table" and enchanting(rec.prof) then
			local r = S.Recipe(spell)
			if r and #r.r > 0 and not names[r.key] then
				names[r.key] = true
				out[#out + 1] = { key = "spell:" .. spell, spell = spell, name = r.name, slot = r.slot or "other", stat = r.stat, r = r, known = mine[spell] == true }
			end
		end
	end
	for item, a in pairs(recipes) do
		if type(item) == "number" and type(a) == "table" and a.f == "enchanting" and (tonumber(a.o) or 0) == 0 and type(a.n) == "string" then
			local name = cut(clean(a.n), 80)
			local key = fold(name)
			if not names[key] then
				names[key] = true
				local slot, stat = slotStat(key)
				out[#out + 1] = { key = "item:" .. item, item = item, name = name, slot = slot or "other", stat = stat, app = true }
			end
		end
	end
	table.sort(out, function(a, b)
		if a.slot ~= b.slot then return (SLOT_RANK[a.slot] or 99) < (SLOT_RANK[b.slot] or 99) end
		if (a.app or false) ~= (b.app or false) then return not a.app end
		local sa, sb = a.stat and S.StatLabel(a.stat) or "~", b.stat and S.StatLabel(b.stat) or "~"
		if sa ~= sb then return sa < sb end
		if a.r and b.r then return a.r.spell ~= b.r.spell and higher(a.r, b.r) end
		return a.name < b.name
	end)
	S.catalogue, S.catalogueStamp = out, stamp
	return out
end

-- What the buyer's tab holds: the slot picked and the enchant picked.
S.buyer = { offset = 0 }

-- What the tab shows: { slots (those with an enchant, in order), slot,
-- entries (that slot's), sel (the enchant picked, else the first) }.
function S.BuyerView()
	local b = S.buyer
	local cat = S.Catalogue()
	local present, slots = {}, {}
	for _, e in ipairs(cat) do present[e.slot] = true end
	for _, s in ipairs(S.SLOT_ORDER) do
		if present[s] then slots[#slots + 1] = s end
	end
	if not present[b.slot or ""] then b.slot, b.offset = slots[1], 0 end
	local entries, sel = {}, nil
	for _, e in ipairs(cat) do
		if e.slot == b.slot then
			entries[#entries + 1] = e
			if e.key == b.key then sel = e end
		end
	end
	sel = sel or entries[1]
	b.key = sel and sel.key or nil
	return { slots = slots, slot = b.slot, entries = entries, sel = sel }
end

function S.BuyerSlot(slot)
	S.buyer.slot, S.buyer.key, S.buyer.offset = slot, nil, 0
	S.Refresh()
end

function S.BuyerPick(key)
	S.buyer.key = key
	S.Refresh()
end

-- The request for the Trade channel, in Italian on an Italian client and
-- in English otherwise: «LF enchanter: <enchant>, I have the mats, tip»;
-- without all the materials, «…, can pay mats + tip»; materials not known,
-- «…, tip».
function S.RequestText(e, m)
	local lang = "en"
	local name = cut(clean(e and e.name or ""), 120)
	local fmt
	if m and m.all then
		fmt = TL(lang, "Cerco incantatore: %s, ho i materiali, mancia", "LF enchanter: %s, I have the mats, tip")
	elseif m then
		fmt = TL(lang, "Cerco incantatore: %s, pago materiali + mancia", "LF enchanter: %s, can pay mats + tip")
	else
		fmt = TL(lang, "Cerco incantatore: %s, mancia", "LF enchanter: %s, tip")
	end
	return string.format(fmt, name)
end

-- What the tab says of an enchant: { name, mats (one cast's materials and
-- what they are worth today, the one valuation), have (what the player
-- holds, or misses), tip («Con i tuoi materiali: mancia», with the median
-- of the player's own services when there is one), theirs (with the
-- enchanter's materials: at least what they are worth + the tip), request,
-- m (S.Materials) }.
function S.BuyerLines(e, memo)
	local out = { name = e.name }
	local m = e.spell and S.Materials(e.spell, memo) or nil
	out.m = m
	if m then
		local parts = {}
		for _, x in ipairs(m.parts) do parts[#parts + 1] = string.format(T("%d %s (ne hai %d)", "%d %s (you have %d)"), x.n, x.name, x.have) end
		out.mats = T("Materiali: ", "Materials: ") .. table.concat(parts, ", ") .. (m.cost and string.format(T(" · valore %s", " · worth %s"), ns.Coins(m.cost)) or "")
		if m.all then
			out.have = GREEN .. (m.away and T("Hai tutti i materiali (in parte in banca o nella posta)", "You have all the materials (some in the bank or the mail)")
				or T("Hai tutti i materiali", "You have all the materials")) .. "|r"
		else
			out.have = ORANGE .. S.MaterialsText(m) .. "|r"
		end
		if m.cost then
			out.theirs = string.format(T("Con i materiali dell'incantatore: almeno %s + mancia", "With the enchanter's materials: at least %s + tip"), ns.Coins(m.cost))
		else
			out.theirs = string.format(T("Con i materiali dell'incantatore: prezzo non noto di %s", "With the enchanter's materials: no price for %s"), table.concat(m.noPrice, ", "))
		end
	else
		out.mats = GREY .. T("Materiali non noti: la ricetta viene dall'app; un tuo incantatore la registra aprendo la finestra di Incantamento.",
			"Materials not known: the recipe comes from the app; an enchanter of yours records it by opening the Enchanting window.") .. "|r"
		out.have = ""
	end
	local median = S.TipMedian()
	out.tip = T("Con i tuoi materiali: mancia", "With your materials: a tip") .. ((median and median > 0) and string.format(T(" (di solito %s)", " (usually %s)"), ns.Coins(median)) or "")
	out.request = S.RequestText(e, m)
	return out
end

-- «Prepara richiesta»: the request written in the chat box on the Trade
-- channel (as the ad), never sent.
function S.PrepareRequest(e)
	e = e or S.BuyerView().sel
	if not e then return false end
	local m = e.spell and S.Materials(e.spell) or nil
	return S.OpenChat("/" .. S.TradeChannel() .. " " .. S.RequestText(e, m))
end

-- The whisper to an enchanter seen offering the enchant, in the language
-- of their advert (else the client's), as polite as the Trade request:
-- «Ciao! Mi faresti <enchant>? Ho i materiali, mancia.»; without all the
-- materials «… Pago materiali + mancia.», materials not known «… Mancia.».
function S.SellerText(e, m, lang)
	lang = OUT(lang)
	local name = cut(clean(e and e.name or ""), 120)
	local fmt
	if m and m.all then
		fmt = TL(lang, "Ciao! Mi faresti %s? Ho i materiali, mancia.", "Hi! Could you do %s? I have the mats, tip.")
	elseif m then
		fmt = TL(lang, "Ciao! Mi faresti %s? Pago materiali + mancia.", "Hi! Could you do %s? I can pay mats + tip.")
	else
		fmt = TL(lang, "Ciao! Mi faresti %s? Mancia.", "Hi! Could you do %s? Tip.")
	end
	return string.format(fmt, name)
end

-- «Scrivigli»: the whisper to the i-th seller shown for the enchant picked,
-- written in the chat box (ChatFrameUtil.SendTellWithMessage), never sent.
function S.WriteSeller(i)
	local e = S.BuyerView().sel
	local s = e and S.SellersFor(e)[tonumber(i) or 0]
	if not s then return false end
	local m = e.spell and S.Materials(e.spell) or nil
	return S.OpenWhisper(s.who, S.SellerText(e, m, s.lang))
end

-- «Dove trovare i materiali»: the first material missing (else the first)
-- in the addon's item view: its page at the open auction house, else its
-- name to copy (Items.lua).
function S.FindMaterials(e)
	e = e or S.BuyerView().sel
	local m = e and e.spell and S.Materials(e.spell)
	local x = m and (m.missing[1] or m.parts[1])
	if not (x and x.i and ns.Items and ns.Items.Click) then return false end
	return ns.Items.Click(x.i, x.name, "RightButton")
end

-- The button's tooltip: each material, what is held, and where the world
-- catalogue says it is sold or drops (when it is there).
function S.WhereLines(e)
	local lines = { T("Dove trovare i materiali", "Where to find the materials") }
	local m = e and e.spell and S.Materials(e.spell)
	if not m then
		lines[2] = T("Materiali non noti.", "Materials not known.")
		return lines
	end
	local W = ns.World
	for _, x in ipairs(m.parts) do
		lines[#lines + 1] = string.format(T("%d %s: ne hai %d%s", "%d %s: you have %d%s"), x.n, x.name, x.have, x.unit and (" · " .. ns.Coins(x.unit * x.n)) or "")
		local ok, more = false, nil
		if W and W.ItemLines then ok, more = pcall(W.ItemLines, x.i) end
		for i = 2, #(ok and type(more) == "table" and more or {}) do lines[#lines + 1] = "  " .. tostring(more[i]) end
	end
	lines[#lines + 1] = T("Clic: il primo che ti manca all'asta aperta, o il suo nome da copiare.", "Click: the first one you lack at the open auction house, or its name to copy.")
	return lines
end

-- ------------------------------------------------------------ settings

local function settings() return ns.db and ns.db.settings or {} end

-- A switch that is automatic until the player sets it: nil follows the
-- character (on with Enchanting); set to the automatic choice, it goes
-- back to nil.
local function auto(key)
	local v = settings()[key]
	if v ~= nil then return v == true end
	return S.Enchanter()
end
local function setAuto(key, on)
	if not ns.db then return end
	on = on and true or false
	if on == S.Enchanter() then ns.db.settings[key] = nil else ns.db.settings[key] = on end
end

-- The panel opens by itself for a new request (`enchOpen`), the message in
-- the middle of the screen (`enchAlert`) and the sound (`enchSound`): each
-- on by default for a character with Enchanting, off otherwise.
function S.AutoOpen() return auto("enchOpen") end
function S.SetAutoOpen(on) setAuto("enchOpen", on) end
function S.AlertOn() return auto("enchAlert") end
function S.SetAlert(on) setAuto("enchAlert", on) end
function S.SoundOn() return auto("enchSound") end
function S.SetSound(on) setAuto("enchSound", on) end

-- Whether the panel shows the requests now: a new one is in front of the
-- player, no alert needed.
function S.Focused()
	return S.frame ~= nil and S.frame:IsShown() and S.Mode() == "requests"
end

-- The alert's text, the whole thing at a glance: «Crociato: Buyer lo cerca
-- · hai i materiali» / «Crusader: Buyer is looking for it · you have the
-- mats»; nil for a row with no enchant known.
function S.AlertText(row)
	local r = row and row.spell and S.Recipe(row.spell)
	if not r then return nil end
	-- An enchant its stat names alone by that word («Crociato»), else its
	-- recipe's name, short («Boots Greater Agility»).
	local what = (r.stat and IMPLIED[r.stat] == r.slot) and S.StatLabel(r.stat) or clean(S.ShortName(r.name))
	local text = string.format(T("%s: %s lo cerca", "%s: %s is looking for it"), what, clean(row.name))
	local m = S.Materials(row.spell)
	if m and m.all then
		text = text .. T(" · hai i materiali", " · you have the mats")
	elseif m then
		text = text .. T(" · ti mancano materiali", " · you lack some mats")
	end
	return text
end

-- Shows the alert in the middle of the screen: the game's raid-warning
-- frame (RaidNotice_AddMessage on RaidWarningFrame) when the client has
-- it, else its error line (UIErrorsFrame), else a small frame of the
-- addon's own that fades. Returns which.
function S.ShowAlert(text)
	if type(RaidNotice_AddMessage) == "function" and type(RaidWarningFrame) == "table" then
		if pcall(RaidNotice_AddMessage, RaidWarningFrame, text, { r = GOLD[1], g = GOLD[2], b = GOLD[3] }) then return "raid" end
	end
	local E = UIErrorsFrame
	if type(E) == "table" and type(E.AddMessage) == "function" then
		if pcall(E.AddMessage, E, text, GOLD[1], GOLD[2], GOLD[3]) then return "errors" end
	end
	local f = S.alertFrame
	if not f then
		f = CreateFrame("Frame", "AzerothCapitalEnchantingAlert", UIParent)
		f:SetSize(640, 40)
		f:SetPoint("TOP", UIParent, "TOP", 0, -180)
		f:SetFrameStrata("HIGH")
		f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		f.text:SetAllPoints(f)
		S.alertFrame = f
	end
	f.text:SetText(text)
	f:SetAlpha(1)
	f:Show()
	if type(UIFrameFadeOut) == "function" then pcall(UIFrameFadeOut, f, 4, 1, 0) end
	if C_Timer and C_Timer.After then C_Timer.After(5, function() if S.alertFrame then S.alertFrame:Hide() end end) end
	return "own"
end

-- A new request the character can fulfil (an enchant it knows): the
-- message and the sound, as chosen, at most once in ALERT_GAP seconds,
-- never in combat (as it ends) and not while the panel shows the requests
-- (`focused`). Returns what it did.
S.ALERTS_EACH, S.alertsOf = 5, {}
function S.Alert(row, focused, now)
	if not (row and row.spell) then return "none" end
	local alert, sound = S.AlertOn(), S.SoundOn()
	if not (alert or sound) then return "off" end
	if focused then return "focus" end
	if ns.InCombat() then
		S.pendingAlert = row
		return "later"
	end
	now = now or ns.Now()
	if S.alertAt and now - S.alertAt < S.ALERT_GAP then return "soon" end
	-- (One player who asks for one thing after the other: a few times an hour.)
	local by = row.name or ""
	local t = S.alertsOf[by]
	if not t or now - t.from >= 3600 or now < t.from then
		for name, x in pairs(S.alertsOf) do if now - x.from >= 3600 then S.alertsOf[name] = nil end end
		t = { from = now, n = 0 }
		S.alertsOf[by] = t
	end
	if t.n >= S.ALERTS_EACH then return "enough" end
	t.n = t.n + 1
	S.alertAt = now
	if sound and PlaySound and SOUNDKIT then
		local id = SOUNDKIT.UI_BNET_TOAST or SOUNDKIT.TELL_MESSAGE
		if id then pcall(PlaySound, id) end
	end
	local text = alert and S.AlertText(row)
	if text then S.alertWay = S.ShowAlert(text) end
	return "shown"
end

-- New requests (`rows`): the alert for the first one the character can
-- fulfil, then the panel when the option says (after combat, when it
-- comes in one).
function S.Notify(rows)
	local focused = S.Focused()
	for _, r in ipairs(rows or {}) do
		if r.spell then
			S.Alert(r, focused)
			break
		end
	end
	if not S.AutoOpen() then
		S.Refresh()
		return "off"
	end
	if ns.InCombat() then
		S.pendingOpen = true
		return "later"
	end
	S.Show("requests")
	return "open"
end

-- Combat ended: the alert held back (for a request still listed), then the
-- panel.
function S.AfterCombat()
	local row = S.pendingAlert
	S.pendingAlert = nil
	if row then
		for _, r in ipairs(S.Active()) do
			if r == row then S.Alert(row, S.Focused()) end
		end
	end
	if not S.pendingOpen then return end
	S.pendingOpen = nil
	if S.Count() > 0 then S.Show("requests") end
end

-- ------------------------------------------------------------- the panel

local BACKDROP = BackdropTemplateMixin and "BackdropTemplate" or nil
-- A request is a row of two lines.
local PW, ROW_H = 560, 36

-- (The addon's letters and grounds: Theme.lua.)
local function label(parent, role, width, justify, lines)
	local fs = ns.Theme.Text(parent, role, width, justify or "LEFT")
	-- One line, or up to `lines` wrapped.
	if fs.SetWordWrap then fs:SetWordWrap((lines or 1) > 1) end
	if lines and lines > 1 and fs.SetMaxLines then fs:SetMaxLines(lines) end
	return fs
end

local function surface(f, role) return ns.Theme.Surface(f, role or "window") end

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

-- An age over hours and days, for the services logged: «3 ore fa», «2
-- giorni fa».
function S.Ago(at)
	local s = math.max(0, ns.Now() - (tonumber(at) or ns.Now()))
	if s < 3600 then return S.Age(at) end
	local h = floor(s / 3600)
	if h < 48 then return h == 1 and T("1 ora fa", "1 hour ago") or string.format(T("%d ore fa", "%d hours ago"), h) end
	return string.format(T("%d giorni fa", "%d days ago"), floor(h / 24))
end

-- What a request's row says, in two lines: { head = who · what · when ·
-- where (· how far it went), info = the materials · the price, price,
-- tip = tooltip lines; short = who · what and step = how far it went, for
-- a narrower row (the terminal's) }. `memo`: prices asked once for the
-- whole list. Every text that came from the chat is shown without the
-- game's escape sequences.
function S.Lines(row, memo)
	local r = row.spell and S.Recipe(row.spell)
	local m = r and S.Materials(row.spell, memo) or nil
	local fee = r and S.Fee(row.spell) or nil
	local what
	if r and row.alts then
		what = ORANGE .. S.AltText(row.alts) .. "|r"
	elseif r then
		what = GREEN .. r.name .. "|r" .. (row.unsure and (ORANGE .. T(" (grado da verificare)", " (rank to check)") .. "|r") or "")
	elseif row.unknownAsk then
		what = GREY .. S.AskLabel(row.unknownAsk) .. T(" (non la sai fare)", " (you cannot make it)") .. "|r"
	else
		what = GREY .. T("generico", "generic") .. "|r"
	end
	local step = S.StepText(row)
	local out = { head = string.format("%s · %s · %s · %s", clean(row.name), what, S.Age(row.last), clean(row.where)) .. (step and (" · " .. GREEN .. step .. "|r") or ""),
		short = string.format("%s · %s", clean(row.name), what), step = step }
	local have
	if r and not m then
		have = GREY .. T("materiali non noti", "materials not known") .. "|r"
	elseif r and m.all then
		have = GREEN .. T("hai i materiali", "you have the mats") .. (m.cost and (" (" .. ns.Coins(m.cost) .. ")") or "") .. "|r"
	elseif r then
		have = ORANGE .. T("mancano materiali", "missing mats") .. (m.missingCost and (" (" .. ns.Coins(m.missingCost) .. ")") or "") .. "|r"
	elseif row.unknownAsk then
		have = GREY .. T("contata tra le richieste che non sai fare", "counted among the requests you cannot do") .. "|r"
	else
		have = GREY .. T("materiali: dipendono da cosa gli serve", "materials: depend on what they need") .. "|r"
	end
	local prices = S.PriceLines(m, nil, fee)
	-- With a fee, the row's own figure is the materials' value said before.
	out.price = fee and prices[1] or table.concat(prices, " · ")
	local warn = S.FeeWarning(fee, m)
	-- (`brief`: in the terminal's narrower rows, what the player's own
	-- materials cost is said by `have` already.)
	local late = warn and (" · " .. ORANGE .. warn .. "|r") or ""
	out.info = have .. (row.unknownAsk and "" or (" · " .. out.price)) .. late
	out.brief = have .. (row.unknownAsk and "" or (" · " .. prices[1])) .. late
	local text = clean(row.text)
	local tip = { clean(row.name) .. " · " .. S.Age(row.last) .. " · " .. clean(row.where), "«" .. text .. "»" }
	if r then
		tip[#tip + 1] = r.name
		if row.alts then
			tip[#tip + 1] = T("Più gradi possibili: materiali e prezzo del più alto che conosci; la risposta lo dice.",
				"Several ranks possible: the materials and price of the highest you know; the reply says so.")
		end
		tip[#tip + 1] = T("Materiali: ", "Materials: ") .. S.MaterialsText(m)
		for _, x in ipairs(m and m.parts or {}) do
			tip[#tip + 1] = string.format(T("%d %s: ne hai %d%s", "%d %s: you have %d%s"), x.n, x.name, x.have, x.unit and (" · " .. ns.Coins(x.unit * x.n)) or "")
		end
	end
	for _, l in ipairs(prices) do tip[#tip + 1] = l end
	if warn then tip[#tip + 1] = T("La tua tariffa è ", "Your fee is ") .. warn .. "." end
	if row.served then
		tip[#tip + 1] = T("Servizio fatto: lo scambio con l'incantamento è andato a buon fine.", "Service done: the trade with the enchant went through.")
	elseif row.traded then
		tip[#tip + 1] = T("Scambio aperto con questo giocatore.", "Trade opened with this player.")
	elseif row.joined then
		tip[#tip + 1] = T("Nel gruppo: «Saluta» scrive il messaggio per il gruppo, lo mandi tu con Invio.", "In your group: «Greet» writes the message for the group, you send it with Enter.")
	elseif row.invited then
		tip[#tip + 1] = T("Invitato nel gruppo: quando entra, il saluto per il gruppo si scrive nella chat.", "Invited to your group: when they join, the greeting for the group is written in the chat box.")
	elseif row.sent then
		tip[#tip + 1] = T("Risposta inviata: il gioco dice che gli hai scritto.", "Reply sent: the game says you whispered them.")
	elseif row.prepared then
		tip[#tip + 1] = T("Risposta preparata: è nella chat, la mandi tu con Invio.", "Reply prepared: it is in the chat box, you send it with Enter.")
	end
	tip[#tip + 1] = T("Rispondi: scrive la risposta nella chat; la mandi tu con Invio.", "Reply: writes the answer in the chat box; you send it with Enter.")
	if S.CanInvite(row) then
		tip[#tip + 1] = T("Invita: lo invita nel gruppo; quando entra, il saluto si scrive nella chat e lo mandi tu con Invio.", "Invite: invites them to your group; when they join, the greeting is written in the chat box and you send it with Enter.")
	end
	tip[#tip + 1] = (row.generic and not row.classified) and T("Clic destro: «Era per…» quando sai cosa voleva, o togli la richiesta.", "Right click: «It was for…» once you know what they wanted, or remove it.")
		or (r and T("Clic destro: la tua tariffa per questo incantamento, o togli la richiesta.", "Right click: your fee for this enchant, or remove it."))
		or T("Clic destro: togli la richiesta.", "Right click: remove it.")
	out.tip = tip
	return out
end

-- ------------------------------------------------- the footer's tooltip

-- A logged service as the tooltip says it: «ricevuti 50s · tuoi materiali:
-- valore di mercato 24s, pagati 20s · mancia +26s»: what came in (the
-- items given as a tip and their value apart), what the player's own
-- materials were worth that day and what they were bought for, apart.
function S.ServiceLine(e)
	local parts = { string.format(T("ricevuti %s", "received %s"), ns.Coins(tonumber(e.m) or 0))
		.. ((type(e.r) == "table" and next(e.r)) and T(" e materiali", " and materials") or "") }
	if type(e.ti) == "table" and next(e.ti) then
		parts[#parts + 1] = tonumber(e.tv) and string.format(T("oggetti in mancia: %s", "items as a tip: %s"), ns.Coins(tonumber(e.tv)))
			or T("oggetti in mancia: valore non noto", "items as a tip: value not known")
	end
	if e.mats == "client" then
		parts[#parts + 1] = T("materiali tutti del cliente", "all the client's materials")
	else
		local v, c = tonumber(e.v), tonumber(e.c)
		parts[#parts + 1] = string.format(T("tuoi materiali: valore di mercato %s, pagati %s", "your materials: market value %s, paid %s"),
			v and ns.Coins(v) or T("non noto", "unknown"), c and ns.Coins(c) or T("non noto", "unknown"))
	end
	if tonumber(e.t) then parts[#parts + 1] = string.format(T("mancia %s", "tip %s"), ns.Signed(e.t)) end
	if e.fix then parts[#parts + 1] = T("corretto da te", "corrected by you") end
	if e.presumed then parts[#parts + 1] = ORANGE .. T("da confermare", "to confirm") .. "|r" end
	return table.concat(parts, " · ")
end

-- The services logged in all: { n, m (received), v (own materials' market
-- value), c (what they were bought for), own (services with the player's
-- own materials), vn, cn (of those, the ones whose v, c is known), tv (the
-- value of the items given as a tip), tvn (the services with one), p, pm
-- (the services logged as presumed and their money: apart, in none of the
-- others) }.
function S.ServiceTotals()
	local t = { n = 0, m = 0, v = 0, c = 0, own = 0, vn = 0, cn = 0, tv = 0, tvn = 0, p = 0, pm = 0 }
	for _, e in ipairs(S.Services()) do
		if type(e) == "table" and e.presumed then
			t.p, t.pm = t.p + 1, t.pm + (tonumber(e.m) or 0)
		elseif type(e) == "table" then
			t.n = t.n + 1
			t.m = t.m + (tonumber(e.m) or 0)
			if tonumber(e.tv) then t.tv, t.tvn = t.tv + tonumber(e.tv), t.tvn + 1 end
			if e.mats ~= "client" then
				t.own = t.own + 1
				if tonumber(e.v) then t.v, t.vn = t.v + tonumber(e.v), t.vn + 1 end
				if tonumber(e.c) then t.c, t.cn = t.c + tonumber(e.c), t.cn + 1 end
			end
		end
	end
	return t
end

-- The services at a glance (the terminal's Services tab): { last = the
-- last `n` logged, the newest first (the presumed ones among them); week =
-- how many since the demand's week began, weekM = what they brought; n, m
-- = in all (S.ServiceTotals); tv, tvn = the items given as a tip, their
-- value and the services with one; p, pm = the presumed ones and their
-- money, apart; median = the median tip, S.TipMedian's: nil before three
-- services }.
function S.ServiceSummary(n, now)
	now = now or ns.Now()
	local _, start = S.Starts(now)
	local t = S.ServiceTotals()
	local out = { last = {}, week = 0, weekM = 0, n = t.n, m = t.m, tv = t.tv, tvn = t.tvn, p = t.p, pm = t.pm, median = S.TipMedian() }
	local list = S.Services()
	for _, e in ipairs(list) do
		if type(e) == "table" and not e.presumed and (tonumber(e.at) or 0) >= start then
			out.week, out.weekM = out.week + 1, out.weekM + (tonumber(e.m) or 0)
		end
	end
	for i = #list, 1, -1 do
		if #out.last >= (n or 5) then break end
		if type(list[i]) == "table" then out.last[#out.last + 1] = list[i] end
	end
	return out
end

-- The footer line's tooltip: the session's path in numbers, then the
-- services logged (in all, and the last five), received, own materials'
-- value and historical cost apart; the presumed ones out of the figures,
-- counted apart.
function S.FunnelTip()
	local f = S.funnel
	local tip = { T("Questa sessione", "This session"),
		string.format(T("Richieste: %d · risposte preparate: %d · inviate: %d", "Requests: %d · replies prepared: %d · sent: %d"), f.n, f.p, f.s),
		string.format(T("Scambi con chi ha chiesto: %d · servizi fatti: %d", "Trades with a requester: %d · services done: %d"), f.o, f.c),
		T("Preparata: scritta nella chat da Rispondi. Inviata: il gioco dice che gli hai scritto.", "Prepared: written in the chat box by Reply. Sent: the game says you whispered them.") }
	local list = S.Services()
	if #list > 0 then
		local t = S.ServiceTotals()
		local function partial(n) return n < t.own and string.format(T(" (noto per %d di %d)", " (known for %d of %d)"), n, t.own) or "" end
		tip[#tip + 1] = string.format(T("Servizi registrati: %d · ricevuti %s · tuoi materiali: valore di mercato %s%s, pagati %s%s",
			"Services logged: %d · received %s · your materials: market value %s%s, paid %s%s"),
			t.n, ns.Coins(t.m), ns.Coins(t.v), partial(t.vn), ns.Coins(t.c), partial(t.cn))
			.. (t.tvn > 0 and string.format(T(" · mancia in oggetti %s", " · tip in items %s"), ns.Coins(t.tv)) or "")
			.. (t.p > 0 and string.format(T(" · da confermare: %d", " · to confirm: %d"), t.p) or "")
		for i = #list, math.max(1, #list - 4), -1 do
			local e = list[i]
			if type(e) == "table" then
				tip[#tip + 1] = string.format("%s · %s: %s", cut(clean(e.e or "?"), 60), S.Ago(e.at), S.ServiceLine(e))
			end
		end
	end
	return tip
end

-- The footer's one grey line: the session's path, or the services logged.
function S.FooterText()
	local text = S.FunnelText()
	if text then return text end
	local n = #S.Services()
	if n > 0 then return string.format(T("Servizi registrati: %d", "Services logged: %d"), n) end
	return nil
end

-- ------------------------------------------------- the right-click menu
-- A row's right click: «Era per…» for a generic ask not told yet (the
-- enchants known, then one it cannot make by slot and stat), the player's
-- fee for an enchant, and taking the row away. S.pick = { row, mode =
-- "menu" | "known" | "slot" | "stat", slot, offset }. The same menu
-- corrects a logged service (S.OpenServiceMenu): { service, mode =
-- "service" }.

-- PICK_ROWS: every stat at once (S.STAT_ORDER).
local PICK_ROWS, PICK_W, LIST_H = 14, 240, 18

-- What the menu lists now: { text, run }.
function S.PickEntries()
	local p = S.pick
	if p and p.mode == "service" then
		local e = p.service
		local out = {}
		if e.presumed then
			out[1] = { text = T("Confermato", "Confirmed"), run = function() S.ClosePick() S.ConfirmService(e) end }
		end
		if e.mats ~= "client" then
			out[#out + 1] = { text = T("I materiali erano del cliente", "The materials were the client's"), run = function() S.ClosePick() S.FixService(e) end }
		end
		out[#out + 1] = { text = T("Togli dal registro", "Remove from the log"), run = function() S.ClosePick() S.RemoveService(e) end }
		return out
	end
	local row = p and p.row
	if not row then return {} end
	local out = {}
	if p.mode == "menu" then
		if row.generic and not row.classified then
			out[#out + 1] = { text = T("Era per…", "It was for…"), run = function() S.PickMode("known") end }
		end
		if row.spell then
			local fee = S.Fee(row.spell)
			out[#out + 1] = { text = fee and string.format(T("La tua tariffa: %s…", "Your fee: %s…"), ns.Coins(fee)) or T("La tua tariffa…", "Your fee…"),
				run = function() S.ClosePick() S.OpenFee(row.spell) end }
		end
		out[#out + 1] = { text = T("Togli dalla lista", "Remove from the list"), run = function() S.ClosePick() S.Dismiss(row) end }
	elseif p.mode == "known" then
		for _, r in ipairs(S.KnownChoices()) do
			out[#out + 1] = { text = clean(S.ShortName(r.name)), run = function() S.ClosePick() S.ClassifyRow(row, { spell = r.spell }) end }
		end
		out[#out + 1] = { text = T("un incantamento che non so fare", "one I can't make"), run = function() S.PickMode("slot") end }
	elseif p.mode == "slot" then
		for _, slot in ipairs(S.SLOT_ORDER) do
			if S.X_SLOT[slot] then out[#out + 1] = { text = S.SlotLabel(slot), run = function() S.PickMode("stat", slot) end } end
		end
	elseif p.mode == "stat" then
		for _, stat in ipairs(S.STAT_ORDER) do
			out[#out + 1] = { text = S.StatLabel(stat), run = function() S.ClosePick() S.ClassifyRow(row, { slot = p.slot, stat = stat }) end }
		end
	end
	return out
end

local function buildPick()
	if S.pickFrame then return S.pickFrame end
	local f = CreateFrame("Frame", "AzerothCapitalEnchantingMenu", UIParent, BACKDROP)
	f:SetSize(PICK_W, 32 + PICK_ROWS * LIST_H)
	f:SetFrameStrata("DIALOG")
	surface(f)
	f:Hide()
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalEnchantingMenu") end
	f.title = label(f, "GameFontNormalSmall", PICK_W - 40)
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -8)
	ns.Theme.Close(f, function() ns.Safe(S.ClosePick) end)
	f.items = {}
	for i = 1, PICK_ROWS do
		local b = CreateFrame("Button", nil, f)
		b:SetSize(PICK_W - 12, LIST_H)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", 6, -26 - (i - 1) * LIST_H)
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints(b)
		ns.Theme.Tint(hl, "hover")
		b.text = label(b, "GameFontHighlightSmall", PICK_W - 24)
		b.text:SetPoint("LEFT", b, "LEFT", 4, 0)
		b:SetScript("OnClick", function(self) if self.entry then ns.Safe(self.entry.run) end end)
		f.items[i] = b
	end
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f:SetScript("OnMouseWheel", function(_, delta)
		if S.pick then
			S.pick.offset = (S.pick.offset or 0) - (tonumber(delta) or 0)
			ns.Safe(S.RefreshPick)
		end
	end)
	S.pickFrame = f
	return f
end

function S.RefreshPick()
	local f, p = S.pickFrame, S.pick
	if not (f and p) then return end
	local list = S.PickEntries()
	p.offset = math.max(0, math.min(p.offset or 0, #list - PICK_ROWS))
	if p.mode == "menu" then
		f.title:SetText(clean(p.row.name))
	elseif p.mode == "service" then
		f.title:SetText(cut(S.ShortName(clean(p.service.e or "?")), 40))
	elseif p.mode == "stat" then
		f.title:SetText(T("Era per… ", "It was for… ") .. S.SlotLabel(p.slot))
	else
		f.title:SetText(T("Era per…", "It was for…"))
	end
	for i, b in ipairs(f.items) do
		local e = list[p.offset + i]
		b.entry = e
		if e then
			b.text:SetText(e.text)
			b:Show()
		else
			b:Hide()
		end
	end
end

-- Opens the row's menu beside `anchor` (the row: the panel's or the
-- terminal's, which closes it when it hides).
function S.OpenMenu(row, anchor)
	if not row then return nil end
	local f = buildPick()
	S.pick = { row = row, mode = "menu", offset = 0, anchor = anchor }
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", anchor or S.frame or UIParent, anchor and "TOPRIGHT" or "CENTER", 4, 0)
	f:Show()
	S.RefreshPick()
	return f
end

function S.PickMode(mode, slot)
	if not S.pick then return end
	S.pick.mode, S.pick.slot, S.pick.offset = mode, slot, 0
	S.RefreshPick()
end

function S.ClosePick()
	S.pick = nil
	if S.pickFrame then S.pickFrame:Hide() end
end

-- ------------------------------------------------------- the fee's box
-- «La tua tariffa»: a small box with the amount to type («3g», «2g 50s»);
-- Enter keeps it, empty or 0 clears it, Esc closes.

local function buildFee()
	if S.feeFrame then return S.feeFrame end
	local f = CreateFrame("Frame", "AzerothCapitalEnchantingFee", UIParent, BACKDROP)
	f:SetSize(300, 104)
	f:SetFrameStrata("DIALOG")
	surface(f)
	f:Hide()
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalEnchantingFee") end
	f.title = label(f, "GameFontNormalSmall", 270)
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -10)
	f.edit = CreateFrame("EditBox", "AzerothCapitalEnchantingFeeEdit", f, "InputBoxTemplate")
	f.edit:SetSize(120, 20)
	f.edit:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -30)
	if f.edit.SetAutoFocus then f.edit:SetAutoFocus(false) end
	ns.Theme.Input(f.edit)
	f.edit:SetScript("OnEnterPressed", function() ns.Safe(S.SaveFee) end)
	f.edit:SetScript("OnEscapePressed", function() f:Hide() end)
	f.save = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	if ns.Theme then ns.Theme.Button(f.save) end
	f.save:SetSize(70, 20)
	f.save:SetPoint("LEFT", f.edit, "RIGHT", 8, 0)
	f.save:SetText(T("Salva", "Save"))
	f.save:SetScript("OnClick", function() ns.Safe(S.SaveFee) end)
	f.cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	if ns.Theme then ns.Theme.Button(f.cancel) end
	f.cancel:SetSize(70, 20)
	f.cancel:SetPoint("LEFT", f.save, "RIGHT", 4, 0)
	f.cancel:SetText(T("Annulla", "Cancel"))
	f.cancel:SetScript("OnClick", function() f:Hide() end)
	f.note = label(f, "GameFontDisableSmall", 280, "LEFT", 3)
	f.note:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -56)
	-- Closed, it gives the keyboard back.
	f:SetScript("OnHide", function() if f.edit.ClearFocus then f.edit:ClearFocus() end end)
	S.feeFrame = f
	return f
end

-- Opens the box for an enchant the character knows.
function S.OpenFee(spell)
	local r = spell and S.Recipe(spell)
	if not r then return nil end
	local f = buildFee()
	f.spell = spell
	f.title:SetText(string.format(T("La tua tariffa: %s", "Your fee: %s"), r.name))
	local fee = S.Fee(spell)
	f.edit:SetText(fee and ns.Coins(fee) or "")
	f.note:SetText(T("Es. 3g o 2g 50s: la risposta e l'annuncio la dicono tua (+ materiali se sono tuoi). Vuoto o 0: nessuna tariffa.",
		"E.g. 3g or 2g 50s: the reply and the ad say it is yours (+ materials if yours). Empty or 0: no fee."))
	f:ClearAllPoints()
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
	f:Show()
	if f.edit.SetFocus then f.edit:SetFocus() end
	if f.edit.HighlightText then f.edit:HighlightText() end
	return f
end

-- The amount typed: kept (or cleared); one that cannot be read is said.
function S.SaveFee()
	local f = S.feeFrame
	if not (f and f.spell) then return false end
	local v = S.ParseMoney(f.edit:GetText())
	if not v then
		f.note:SetText(ORANGE .. T("Non leggo l'importo: scrivi per esempio 3g o 2g 50s.", "Cannot read the amount: write for example 3g or 2g 50s.") .. "|r")
		return false
	end
	S.SetFee(f.spell, v)
	f:Hide()
	return true
end

-- `/ac ench fee <enchant link or name> <amount>`: the amount is the money
-- at the end («3g», «2g 50s»; none or 0 clears the fee), the enchant one
-- the character knows (a link, its name or part of it, «+7 agi boots»).
-- Returns what to print.
function S.FeeCommand(text)
	local target, amount = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""), ""
	while true do
		local head, last = target:match("^(.-)%s*(%S+)$")
		if not last or head == "" or not last:lower():match("^[%d%.,gsc]+$") or not last:find("%d") then break end
		amount = last .. (amount ~= "" and (" " .. amount) or "")
		target = head
	end
	local usage = T("Uso: /ac ench fee <incantamento o suo link> <importo>, es. /ac ench fee crusader 3g (senza importo o 0: nessuna tariffa).",
		"Usage: /ac ench fee <enchant or its link> <amount>, e.g. /ac ench fee crusader 3g (no amount or 0: no fee).")
	if target == "" then return usage end
	local known = S.Known()
	local r
	local kind, id = target:match("|H(%a+):(%d+)")
	for _, k in ipairs((kind == "spell" or kind == "enchant") and known or {}) do
		if k.spell == tonumber(id) then r = k end
	end
	local read = S.Read(target, true)
	for _, l in ipairs(r and {} or read.links) do r = r or S.Named(l.name, known) end
	r = r or S.Named(S.Readable(target), known)
	-- Words read as an ask («crusader», «+7 agi boots») only to set a fee:
	-- clearing one asks for the enchant's name or link.
	if not r and read.asks[1] then
		local m, _, alts = S.Match(read.asks[1], known)
		if alts then
			return string.format(T("Più gradi per «%s»: scrivi il numero (+7) o il nome intero.", "Several ranks for «%s»: write the number (+7) or the whole name."), S.Readable(target))
		end
		if amount ~= "" then r = m end
	end
	if not r then return T("Non trovo l'incantamento tra quelli che conosci. ", "That enchant is not among those you know. ") .. usage end
	local v = S.ParseMoney(amount)
	if not v then return T("Non leggo l'importo. ", "Cannot read the amount. ") .. usage end
	S.SetFee(r.spell, v)
	if v > 0 then return string.format(T("La tua tariffa per %s: %s (+ materiali se sono tuoi).", "Your fee for %s: %s (+ materials if yours)."), r.name, ns.Coins(v)) end
	return string.format(T("Nessuna tariffa per %s: torna la regola di sempre (materiali + mancia).", "No fee for %s: back to the usual rule (materials + tip)."), r.name)
end

-- ------------------------------------------------------- the panel's look

-- Where the tabs' content starts; the buyer's list.
local TOP, LIST_ROWS = 76, 7

local function hide() if GameTooltip then GameTooltip:Hide() end end
local function shown(w, on)
	if on then w:Show() else w:Hide() end
end

local function button(parent, text, width, height)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	if ns.Theme then ns.Theme.Button(b) end
	b:SetSize(width, height or 20)
	b:SetText(text)
	return b
end

-- A request's row, the panel's and the terminal's Services tab's (one
-- drawing, one Reply, one menu): two lines, «Rispondi», and a right click
-- for the rest. `width`: the row's; `o.dismiss`: a «×» beside «Rispondi»
-- (the panel's; the tab takes a row away from its menu); `o.compact`: who
-- and what on the first line, then how far it went, the materials and the
-- price (a narrower row: the tooltip has the rest). The caller places it;
-- S.FillRow shows a request on it.
function S.NewRow(parent, width, o)
	o = o or {}
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, ROW_H - 4)
	-- (false, not nil: a field left unset is never read as set)
	b.compact, b.dismiss, b.row, b.tip = o.compact == true, false, false, false
	if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	ns.Theme.Glow(b)
	b.head = label(b, "GameFontNormalSmall", width - (o.dismiss and 116 or 92) - 66)
	b.head:SetPoint("TOPLEFT", b, "TOPLEFT", 4, -2)
	b.info = label(b, "GameFontHighlightSmall", width - 8)
	b.info:SetPoint("TOPLEFT", b, "TOPLEFT", 4, -18)
	b.reply = button(b, T("Rispondi", "Reply"), 76, 18)
	b.reply:SetPoint("TOPRIGHT", b, "TOPRIGHT", o.dismiss and -24 or 0, 0)
	b.reply:SetScript("OnClick", function() if b.row then ns.Safe(S.Reply, b.row) end end)
	b.reply:SetScript("OnEnter", function(self)
		tooltip(self, { T("Rispondi", "Reply"), T("Scrive nella chat un sussurro con l'incantamento e il prezzo. Non parte nulla: lo mandi tu con Invio.",
			"Writes a whisper in the chat box with the enchant and the price. Nothing is sent: you send it with Enter.") })
	end)
	b.reply:SetScript("OnLeave", hide)
	-- «Invita» beside it, on a request the character can answer; «Saluta»
	-- once they joined.
	b.invite = button(b, T("Invita", "Invite"), 64, 18)
	b.invite:SetPoint("TOPRIGHT", b.reply, "TOPLEFT", -2, 0)
	b.invite:SetScript("OnClick", function()
		local row = b.row
		if not row then return end
		if row.joined or S.InGroup(row) then ns.Safe(S.Greet, row) else ns.Safe(S.Invite, row) end
	end)
	b.invite:SetScript("OnEnter", function(self)
		local row = b.row
		if row and (row.joined or S.InGroup(row)) then
			tooltip(self, { T("Saluta", "Greet"), T("Scrive nella chat del gruppo il messaggio per chi è entrato: l'incantamento, il prezzo, dove sei e come fare lo scambio. Lo mandi tu con Invio.",
				"Writes the message for the group in the chat box: the enchant, the price, where you are and how the trade goes. You send it with Enter.") })
			return
		end
		local ok, why = S.InviteRoom()
		tooltip(self, { T("Invita", "Invite"), T("Invita nel gruppo chi ha chiesto: mai da solo, solo con questo clic. Quando entra, il saluto per il gruppo si scrive nella chat e lo mandi tu con Invio.",
			"Invites the player who asked to your group: never by itself, only with this click. When they join, the greeting for the group is written in the chat box and you send it with Enter."), (not ok and why) or nil })
	end)
	b.invite:SetScript("OnLeave", hide)
	if o.dismiss then
		b.dismiss = button(b, "×", 20, 18)
		b.dismiss:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
		b.dismiss:SetScript("OnClick", function() if b.row then ns.Safe(S.Dismiss, b.row) end end)
	end
	b:SetScript("OnClick", function(self, mouse)
		if mouse == "RightButton" and self.row then ns.Safe(S.OpenMenu, self.row, self) end
	end)
	b:SetScript("OnEnter", function(self) if self.tip then tooltip(self, self.tip) end end)
	b:SetScript("OnLeave", hide)
	return b
end

-- Shows `row` on a row of S.NewRow, or hides it (no row). `memo`: prices
-- asked once for the whole list.
function S.FillRow(b, row, memo)
	if not row then
		b.row, b.tip = false, false
		b:Hide()
		return
	end
	local l = S.Lines(row, memo)
	b.row, b.tip = row, l.tip
	if b.compact then
		b.head:SetText(l.short)
		b.info:SetText((l.step and (GREEN .. l.step .. "|r · ") or "") .. (l.brief or l.info))
	else
		b.head:SetText(l.head)
		b.info:SetText(l.info)
	end
	b.reply:Show()
	if S.CanInvite(row) then
		local joined = row.joined or (row.invited and S.InGroup(row))
		b.invite:SetText(joined and T("Saluta", "Greet") or row.invited and T("Invitato", "Invited") or T("Invita", "Invite"))
		if joined or S.InviteRoom() then b.invite:Enable() else b.invite:Disable() end
		b.invite:Show()
	else
		b.invite:Hide()
	end
	if b.dismiss then b.dismiss:Show() end
	b:Show()
end

-- The panel's row `i`.
local function buildRow(f, i)
	local b = S.NewRow(f, PW - 24, { dismiss = true })
	b:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -TOP - (i - 1) * ROW_H)
	return b
end

-- The buyer's tab: a button per slot, the slot's enchants, the one picked,
-- the enchanters seen offering it.
local function buildBuyer(f)
	local w = { slots = {}, list = {}, cells = {} }
	-- Every slot on one line, in the small font: ten fit the panel.
	local step = (PW - 22) / #S.SLOT_ORDER
	for i = 1, #S.SLOT_ORDER do
		local b = button(f, "", step - 2)
		b:SetNormalFontObject("GameFontNormalSmall")
		b:SetHighlightFontObject("GameFontHighlightSmall")
		b:SetDisabledFontObject("GameFontDisableSmall")
		-- The style's fonts made from these small ones, kept through a
		-- change of style (Theme.lua).
		if ns.Theme then
			b.themeFonts = nil
			ns.Theme.Button(b)
		end
		b:SetPoint("TOPLEFT", f, "TOPLEFT", 12 + (i - 1) * step, -TOP)
		b:SetScript("OnClick", function(self) if self.slot then ns.Safe(S.BuyerSlot, self.slot) end end)
		w.slots[i] = b
	end
	for i = 1, LIST_ROWS do
		local b = CreateFrame("Button", nil, f)
		b:SetSize(PW - 24, LIST_H)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -TOP - 26 - (i - 1) * LIST_H)
		ns.Theme.Glow(b)
		b.sel = ns.Theme.Block(b, "BACKGROUND", "chosen")
		b.text = label(b, "GameFontHighlightSmall", PW - 150)
		b.text:SetPoint("LEFT", b, "LEFT", 4, 0)
		b.cost = label(b, "GameFontDisableSmall", 110, "RIGHT")
		b.cost:SetPoint("RIGHT", b, "RIGHT", -4, 0)
		b:SetScript("OnClick", function(self) if self.entry then ns.Safe(S.BuyerPick, self.entry.key) end end)
		b:SetScript("OnEnter", function(self) tooltip(self, self.tip) end)
		b:SetScript("OnLeave", hide)
		w.list[i] = b
	end
	local y = -TOP - 26 - LIST_ROWS * LIST_H - 6
	w.hair = f:CreateTexture(nil, "ARTWORK")
	ns.Theme.Tint(w.hair, "hairline")
	w.hair:SetSize(PW - 24, 1)
	w.hair:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y)
	-- Name, materials (two lines), what is held, the two prices, the
	-- request, who offers it (two lines).
	local lines = { { "name", "GameFontNormal", 8, 1 }, { "mats", "GameFontHighlightSmall", 26, 2 }, { "have", "GameFontHighlightSmall", 52, 1 },
		{ "tip", "GameFontHighlightSmall", 68, 1 }, { "theirs", "GameFontHighlightSmall", 82, 1 }, { "request", "GameFontDisableSmall", 98, 1 },
		{ "offers", "GameFontHighlightSmall", 116, 2 } }
	for _, l in ipairs(lines) do
		w[l[1]] = label(f, l[2], PW - 28, "LEFT", l[4])
		w[l[1]]:SetPoint("TOPLEFT", f, "TOPLEFT", 14, y - l[3])
	end
	-- One «Scrivigli» per seller, two columns.
	local half = floor((PW - 28) / 2)
	for i = 1, S.SELLER_SHOW do
		local col, row = (i - 1) % 2, floor((i - 1) / 2)
		local x, cy = 14 + col * half, y - 146 - row * 22
		local c = {}
		c.name = label(f, "GameFontHighlightSmall", half - 100)
		c.name:SetPoint("TOPLEFT", f, "TOPLEFT", x, cy - 3)
		c.write = button(f, T("Scrivigli", "Whisper them"), 90, 18)
		c.write:SetPoint("TOPLEFT", f, "TOPLEFT", x + half - 96, cy)
		c.write:SetScript("OnClick", function() ns.Safe(S.WriteSeller, i) end)
		c.write:SetScript("OnEnter", function(self)
			local s, e = S.buyer.shown and S.buyer.shown[i], S.BuyerView().sel
			if not (s and e) then return end
			local m = e.spell and S.Materials(e.spell) or nil
			tooltip(self, { T("Scrivigli", "Whisper them"), string.format(T("Scrive nella chat un sussurro a %s per questo incantamento. Non parte nulla: lo mandi tu con Invio.",
				"Writes a whisper to %s in the chat box for this enchant. Nothing is sent: you send it with Enter."), clean(s.name)), S.SellerText(e, m, s.lang) })
		end)
		c.write:SetScript("OnLeave", hide)
		w.cells[i] = c
	end
	w.prep = button(f, T("Prepara richiesta", "Prepare request"), 160, 22)
	w.prep:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
	w.prep:SetScript("OnClick", function() ns.Safe(S.PrepareRequest) end)
	w.prep:SetScript("OnEnter", function(self)
		local e = S.BuyerView().sel
		tooltip(self, { T("Prepara richiesta", "Prepare request"), T("Scrive nella chat, per il canale Commercio, la richiesta per questo incantamento. Non parte nulla: la mandi tu con Invio.",
			"Writes in the chat box, for the Trade channel, the request for this enchant. Nothing is sent: you send it with Enter."), e and S.BuyerLines(e).request or nil })
	end)
	w.prep:SetScript("OnLeave", hide)
	w.where = button(f, T("Dove trovare i materiali", "Where to find the materials"), 190, 22)
	w.where:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 178, 10)
	w.where:SetScript("OnClick", function() ns.Safe(S.FindMaterials) end)
	w.where:SetScript("OnEnter", function(self)
		ns.Safe(function() tooltip(self, S.WhereLines(S.BuyerView().sel)) end)
	end)
	w.where:SetScript("OnLeave", hide)
	w.more = label(f, "GameFontDisableSmall", 90, "RIGHT")
	w.more:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 16)
	f.buyer = w
end

function S.Build()
	if S.frame then return S.frame end
	local f = CreateFrame("Frame", "AzerothCapitalEnchanting", UIParent, BACKDROP)
	f:SetSize(PW, TOP + S.ROWS * ROW_H + 116)
	f:SetFrameStrata("HIGH")
	surface(f)
	f:Hide()
	-- It moves and stays where it is put; it belongs to no game window.
	ns.Windows.Attach(f, "enchanting", nil, function(frame) frame:SetPoint("LEFT", UIParent, "LEFT", 40, 60) end)
	-- Escape closes it, as the game's own windows.
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalEnchanting") end
	f.title = label(f, "GameFontNormal", PW - 60)
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -10)
	f.title:SetText(T("Richieste di incantamento", "Enchanting requests"))
	ns.Theme.Close(f)
	-- The two tabs: the requests in chat, an enchant to ask for.
	f.tabs = {}
	local x = 12
	for _, t in ipairs({ { "requests", T("Richieste", "Requests"), 120 }, { "buyer", T("Cerco un incantamento", "Looking for an enchant"), 180 } }) do
		local b = button(f, t[2], t[3])
		b:SetPoint("TOPLEFT", f, "TOPLEFT", x, -30)
		b.mode = t[1]
		b:SetScript("OnClick", function(self) ns.Safe(S.SetMode, self.mode) end)
		f.tabs[t[1]] = b
		x = x + t[3] + 4
	end
	f.sub = label(f, "GameFontDisableSmall", PW - 28)
	f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -56)
	local hair = f:CreateTexture(nil, "ARTWORK")
	ns.Theme.Tint(hair, "hairline")
	hair:SetSize(PW - 24, 1)
	hair:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -70)
	f.rows = {}
	for i = 1, S.ROWS do f.rows[i] = buildRow(f, i) end
	-- The session's path in one grey line (the services in its tooltip).
	f.funnel = CreateFrame("Button", nil, f)
	f.funnel:SetSize(PW - 24, 14)
	f.funnel:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 64)
	f.funnel.text = label(f.funnel, "GameFontDisableSmall", PW - 28)
	f.funnel.text:SetPoint("LEFT", f.funnel, "LEFT", 2, 0)
	f.funnel:SetScript("OnEnter", function(self) ns.Safe(function() tooltip(self, S.FunnelTip()) end) end)
	f.funnel:SetScript("OnLeave", hide)
	-- The last hour's asks for enchants not known.
	f.unknown = label(f, "GameFontDisableSmall", PW - 28, "LEFT", 2)
	f.unknown:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 38)
	f.ad = button(f, T("Prepara annuncio", "Prepare an ad"), 180, 22)
	f.ad:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
	f.ad:SetScript("OnClick", function() ns.Safe(S.PrepareAd) end)
	f.ad:SetScript("OnEnter", function(self)
		tooltip(self, { T("Prepara annuncio", "Prepare an ad"), T("Scrive nella chat, per il canale Commercio, i tuoi incantamenti migliori (quelli con i materiali che valgono di più). Lo mandi tu con Invio.",
			"Writes in the chat box, for the Trade channel, your best enchants (those whose materials are worth most). You send it with Enter."), S.AdText() })
	end)
	f.ad:SetScript("OnLeave", hide)
	f.more = label(f, "GameFontDisableSmall", PW - 220, "RIGHT")
	f.more:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 16)
	buildBuyer(f)
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f:SetScript("OnMouseWheel", function(_, delta) ns.Safe(S.Scroll, delta) end)
	f:SetScript("OnShow", function() ns.Safe(S.Refresh) end)
	-- The menu and the fee's box go with the panel.
	f:SetScript("OnHide", function()
		S.ClosePick()
		if S.feeFrame then S.feeFrame:Hide() end
	end)
	S.frame = f
	return f
end

-- The tab shown: the one chosen, else the requests for an enchanter and
-- the buyer's for anyone else.
function S.Mode()
	if S.mode == "requests" or S.mode == "buyer" then return S.mode end
	return S.Enchanter() and "requests" or "buyer"
end

function S.SetMode(mode)
	S.mode = mode
	S.Refresh()
end

function S.Scroll(delta)
	if S.Mode() == "buyer" then
		S.buyer.offset = (S.buyer.offset or 0) - (tonumber(delta) or 0)
	else
		S.offset = S.offset - (tonumber(delta) or 0)
	end
	S.Refresh()
end

local function refreshRequests(f)
	local rows = S.Active()
	S.offset = math.max(0, math.min(S.offset, #rows - S.ROWS))
	local memo = {}
	if #rows == 0 then
		f.sub:SetText(T("Nessuna richiesta negli ultimi 15 minuti.", "No requests in the last 15 minutes."))
	else
		f.sub:SetText(string.format(#rows == 1 and T("%d richiesta negli ultimi 15 minuti · la risposta la mandi tu · clic destro su una riga: il resto", "%d request in the last 15 minutes · you send the reply · right-click a row: the rest")
			or T("%d richieste negli ultimi 15 minuti · la risposta la mandi tu · clic destro su una riga: il resto", "%d requests in the last 15 minutes · you send the reply · right-click a row: the rest"), #rows))
	end
	for i, b in ipairs(f.rows) do
		local row = rows[S.offset + i]
		if row or i > 1 then
			S.FillRow(b, row, memo)
		else
			b.row, b.tip = false, false
			b.head:SetText("")
			b.info:SetText(GREY .. (S.Enchanter() and T("Quando qualcuno in chat chiede un incantamento che sai fare, compare qui.", "When someone in chat asks for an enchant you can do, it shows here.")
				or T("Serve Incantamento: apri una volta la sua finestra e i tuoi incantamenti si registrano.", "Needs Enchanting: open its window once and your enchants are recorded.")) .. "|r")
			b.reply:Hide()
			b.invite:Hide()
			b.dismiss:Hide()
			b:Show()
		end
	end
	f.unknown:SetText(S.UnknownText() or "")
	local foot = S.FooterText()
	f.funnel.text:SetText(foot or "")
	shown(f.funnel, foot ~= nil)
	if #rows > S.ROWS then
		f.more:SetText(string.format(T("%d-%d di %d · rotellina per scorrere", "%d-%d of %d · scroll with the wheel"), S.offset + 1, math.min(#rows, S.offset + S.ROWS), #rows))
	else
		f.more:SetText("")
	end
end

local function refreshBuyer(f)
	local w = f.buyer
	local v = S.BuyerView()
	local any = #v.slots > 0
	for _, k in ipairs({ "hair", "name", "mats", "have", "tip", "theirs", "request", "offers", "prep", "where" }) do shown(w[k], any and v.sel ~= nil) end
	if not any then
		f.sub:SetText(T("Nessun incantamento registrato: apri una volta la finestra di Incantamento con un tuo incantatore, o carica i dati dell'app.",
			"No enchant recorded yet: open the Enchanting window once with an enchanter of yours, or load the app's data."))
		for _, b in ipairs(w.slots) do b:Hide() end
		for _, b in ipairs(w.list) do b:Hide() end
		for _, c in ipairs(w.cells) do
			c.name:Hide()
			c.write:Hide()
		end
		w.more:SetText("")
		return
	end
	f.sub:SetText(T("Scegli un incantamento: i materiali ai prezzi di oggi, chi lo offre e la richiesta pronta per Commercio, la mandi tu.",
		"Pick an enchant: its materials at today's prices, who offers it and a request ready for Trade; you send it."))
	for i, b in ipairs(w.slots) do
		local slot = v.slots[i]
		b.slot = slot
		if slot then
			b:SetText(label2(SLOT_SHORT, slot))
			if slot == v.slot then b:Disable() else b:Enable() end
			b:Show()
		else
			b:Hide()
		end
	end
	local memo, now = {}, ns.Now()
	S.buyer.offset = math.max(0, math.min(S.buyer.offset or 0, #v.entries - LIST_ROWS))
	for i, b in ipairs(w.list) do
		local e = v.entries[S.buyer.offset + i]
		b.entry = e
		if e then
			local m = e.spell and S.Materials(e.spell, memo) or nil
			local sellers = #S.SellersFor(e, now)
			b.text:SetText(e.name .. (e.known and (GREY .. T(" · la sai fare", " · you know it") .. "|r") or "")
				.. (sellers > 0 and (GREEN .. string.format(T(" · offerto da %d", " · offered by %d"), sellers) .. "|r") or ""))
			b.cost:SetText(m and m.cost and ns.Coins(m.cost) or (e.app and T("dall'app", "from the app") or T("senza prezzo", "no price")))
			shown(b.sel, v.sel ~= nil and e.key == v.sel.key)
			b.tip = { e.name, m and m.cost and string.format(T("Materiali di oggi: %s", "Materials today: %s"), ns.Coins(m.cost)) or nil }
			b:Show()
		else
			b.tip = nil
			b:Hide()
		end
	end
	if #v.entries > LIST_ROWS then
		w.more:SetText(string.format(T("%d-%d di %d", "%d-%d of %d"), S.buyer.offset + 1, math.min(#v.entries, S.buyer.offset + LIST_ROWS), #v.entries))
	else
		w.more:SetText("")
	end
	local e = v.sel
	local list = e and S.SellersFor(e, now) or {}
	S.buyer.shown = list
	for i, c in ipairs(w.cells) do
		local s = list[i]
		if s then c.name:SetText(clean(s.name)) end
		shown(c.name, s ~= nil)
		shown(c.write, s ~= nil)
	end
	if not e then return end
	local l = S.BuyerLines(e, memo)
	w.name:SetText(e.name)
	w.mats:SetText(l.mats)
	w.have:SetText(l.have)
	w.tip:SetText(l.tip)
	w.theirs:SetText(l.theirs or "")
	w.request:SetText(string.format(T("Richiesta: «%s»", "Request: «%s»"), l.request))
	w.offers:SetText(S.OfferText(e, list))
	shown(w.where, e.spell ~= nil)
end

-- Who else shows the requests (the terminal's Services tab, its Today
-- line): told when they change (a request listed, marked, told, taken
-- away, a service logged; the panel drawn again) and every 20 seconds
-- (`why` = "tick": the ages move on, the old requests go). A listener only
-- reads: it never calls S.Refresh.
S.listeners = {}
function S.OnChange(fn)
	if type(fn) == "function" then S.listeners[#S.listeners + 1] = fn end
end
local function changed(why)
	for _, fn in ipairs(S.listeners) do ns.Safe(fn, why) end
end

-- Something changed: the listeners are told, the panel drawn again.
function S.Refresh()
	changed()
	S.RefreshPanel()
end

-- Every 20 seconds (S.OnLogin's ticker).
function S.Tick()
	changed("tick")
	S.RefreshPanel()
end

-- The panel drawn again, while it is open.
function S.RefreshPanel()
	local f = S.frame
	if not (f and f:IsShown()) then return end
	local mode = S.Mode()
	for key, b in pairs(f.tabs) do
		if key == mode then b:Disable() else b:Enable() end
	end
	local req = mode == "requests"
	for _, b in ipairs(f.rows) do
		if not req then b:Hide() end
	end
	for _, k in ipairs({ "unknown", "ad", "more", "funnel" }) do shown(f[k], req) end
	local w = f.buyer
	for _, k in ipairs({ "hair", "name", "mats", "have", "tip", "theirs", "request", "offers", "prep", "where", "more" }) do shown(w[k], not req) end
	for _, b in ipairs(w.slots) do
		if req then b:Hide() end
	end
	for _, b in ipairs(w.list) do
		if req then b:Hide() end
	end
	for _, c in ipairs(w.cells) do
		if req then
			c.name:Hide()
			c.write:Hide()
		end
	end
	if req then refreshRequests(f) else refreshBuyer(f) end
	S.RefreshPick()
end

-- Opens the panel (on the tab `mode` when given).
function S.Show(mode)
	if mode then S.mode = mode end
	local f = S.Build()
	if not f:IsShown() then ns.Windows.Place("enchanting") end
	f:Show()
	S.Refresh()
	return f
end

-- Opens or closes it; with `mode`, a panel open on the other tab moves to
-- that one.
function S.Toggle(mode)
	if S.frame and S.frame:IsShown() and (mode == nil or mode == S.Mode()) then
		S.frame:Hide()
		return false
	end
	S.Show(mode)
	return true
end

-- ------------------------------------------------------- the trade window

-- The trade open: { partner (memory only), snap = what the other player
-- put in, accept = { player, target }, cast = the enchant the player cast
-- during it, gold = the player's gold before it goes through, bags = how
-- many of each thing in it the bags held then }; the one
-- just closed waits for the game to say how it ended, or for the money.
S.trade, S.closed = nil, nil
local ENCHANT_SLOT = 7

local function num(v)
	if ns.Secret(v) then return nil end
	return tonumber(v)
end

-- The player's gold now (GetMoney); nil when the client does not say it.
local function goldNow()
	if type(GetMoney) ~= "function" then return nil end
	local ok, v = pcall(GetMoney)
	return ok and num(v) or nil
end

local function itemOf(link)
	if type(link) ~= "string" or ns.Secret(link) then return nil end
	return tonumber(link:match("item:(%d+)"))
end

-- What the other player has put in the trade window now: { items = {
-- [itemID] = count } (slots 1-6), money (theirs less the player's), item
-- (an item in the slot that is not traded), ench (the enchantment it
-- carries, as the window says it), enchMine (the one the player's own item
-- gets), got (their money), gave (the player's), mine = { [itemID] = count } (what the player put in, slots
-- 1-6) }.
function S.TradeRead()
	if type(GetTradeTargetItemInfo) ~= "function" then return nil end
	local slot = (type(TRADE_ENCHANT_SLOT) == "number" and TRADE_ENCHANT_SLOT) or ENCHANT_SLOT
	local snap = { items = {}, money = 0, mine = {} }
	if type(GetTradePlayerItemInfo) == "function" and type(GetTradePlayerItemLink) == "function" then
		for i = 1, slot - 1 do
			local ok, _, _, n = pcall(GetTradePlayerItemInfo, i)
			local ok2, link = pcall(GetTradePlayerItemLink, i)
			local id = ok2 and itemOf(link) or nil
			n = ok and num(n) or nil
			if id and n and n > 0 then snap.mine[id] = (snap.mine[id] or 0) + n end
		end
	end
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
	if type(GetTradePlayerItemInfo) == "function" then
		local ok2, _, _, _, _, on = pcall(GetTradePlayerItemInfo, slot)
		if ok2 and type(on) == "string" and not ns.Secret(on) and on ~= "" then snap.enchMine = cut(clean(on), 80) end
	end
	local got = type(GetTargetTradeMoney) == "function" and num(GetTargetTradeMoney()) or 0
	local gave = type(GetPlayerTradeMoney) == "function" and num(GetPlayerTradeMoney()) or 0
	snap.got, snap.gave = math.max(0, got or 0), math.max(0, gave or 0)
	snap.money = math.max(0, snap.got - snap.gave)
	return snap
end

-- What the player's own materials still needed for one cast are worth
-- (what the other player has not put in, at today's value: S.Materials);
-- nil when one has no price.
function S.OwnValue(spell, got)
	local r = spell and S.Recipe(spell)
	if not r then return nil end
	local m = S.Materials(spell)
	local value = 0
	for k, x in ipairs(r.r) do
		local id, need = tonumber(x[1]), tonumber(x[2]) or 1
		local short = need - math.min(need, (got or {})[id] or 0)
		if short > 0 then
			local unit = m and m.parts[k] and m.parts[k].unit
			if not unit then return nil end
			value = value + unit * short
		end
	end
	return value
end

-- The recipe's materials the other player put in, and those still missing.
local function tradeMaterials(r, got)
	local recv, miss = {}, {}
	for _, x in ipairs(r.r) do
		local id, need = tonumber(x[1]), tonumber(x[2]) or 1
		local have = math.min(need, got[id] or 0)
		if have > 0 then recv[#recv + 1] = string.format("%d/%d %s", have, need, itemName(id)) end
		if have < need then miss[#miss + 1] = string.format("%d %s", need - have, itemName(id)) end
	end
	return recv, miss
end

-- The whisper that asks the customer of the open trade for what is still
-- missing, in the language of their request; nil when nothing is, or the
-- enchant is not known.
function S.MissingText()
	local t = S.trade
	local row = t and t.partner and S.RowOf(t.partner)
	local r = row and S.Recipe(t.cast or row.spell)
	if not r then return nil end
	local _, miss = tradeMaterials(r, t.snap and t.snap.items or {})
	if #miss == 0 then return nil end
	local lang = OUT(row.lang)
	return cut(clean(string.format(TL(lang, "Per %s mi servono ancora: %s. Puoi metterli nello scambio?", "For %s I still need: %s. Can you add them to the trade?"), r.name, table.concat(miss, ", "))), 240), row
end

-- Written in the chat box, never sent: the player presses Enter.
function S.AskMissing()
	local text, row = S.MissingText()
	if not text then return false end
	return S.OpenWhisper(row.who, text)
end

-- The line under the trade window, when the other player asked: what they
-- asked, the enchant, the materials they put in against the recipe's; and,
-- once they have put in money or accepted, a warning when the money is
-- below what the player's own materials still needed are worth. It never
-- stops the trade.
function S.TradeText()
	local t = S.trade
	local row = t and t.partner and S.RowOf(t.partner)
	if not row then return nil end
	local text = clean(row.text)
	local asked = cut(text, 60)
	if #asked < #text then asked = asked .. "…" end
	local parts = { string.format(T("%s ha chiesto: «%s»", "%s asked: «%s»"), clean(row.name), asked) }
	local spell = t.cast or row.spell
	local r = spell and S.Recipe(spell)
	if not r then
		parts[#parts + 1] = T("generico", "generic")
		return table.concat(parts, " · ")
	end
	parts[#parts + 1] = r.name
	local got = t.snap and t.snap.items or {}
	local recv, miss = tradeMaterials(r, got)
	if #miss == 0 then
		parts[#parts + 1] = GREEN .. T("materiali: tutti ricevuti", "materials: all received") .. "|r"
	else
		parts[#parts + 1] = string.format(T("materiali: ricevuti %s; mancano %s", "materials: received %s; still missing %s"),
			#recv > 0 and table.concat(recv, ", ") or T("nessuno", "none"), table.concat(miss, ", "))
	end
	local money = t.snap and tonumber(t.snap.money) or 0
	local own = S.OwnValue(spell, got)
	if own and own > 0 and money < own and (money > 0 or (t.accept and t.accept[2] == 1)) then
		parts[#parts + 1] = ORANGE .. string.format(T("Attenzione: ti offre %s, i tuoi materiali valgono %s", "Careful: they offer %s, your materials are worth %s"),
			ns.Coins(money), ns.Coins(own)) .. "|r"
	end
	return table.concat(parts, " · ")
end

function S.TradeRefresh()
	local f = S.tradeFrame
	-- An order of the crafters' network with this player says it all.
	local ordered = ns.OrdersUI and ns.OrdersUI.AtTrade(S.trade)
	local text = not ordered and S.TradeText() or nil
	if not text then
		if f then f:Hide() end
		return nil
	end
	if not f then
		f = CreateFrame("Frame", "AzerothCapitalTradeLine", UIParent, BACKDROP)
		f:SetSize(340, 52)
		f:SetFrameStrata("HIGH")
		surface(f)
		f.text = ns.Theme.Text(f, "body")
		f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -6)
		f.text:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 6)
		f.text:SetJustifyH("LEFT")
		-- What is missing, asked for: one click writes the whisper.
		f.ask = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		if ns.Theme then ns.Theme.Button(f.ask) end
		f.ask:SetSize(190, 20)
		f.ask:SetPoint("TOPRIGHT", f, "BOTTOMRIGHT", 0, -2)
		f.ask:SetText(T("Chiedi quello che manca", "Ask for what is missing"))
		f.ask:SetScript("OnClick", function() ns.Safe(S.AskMissing) end)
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
	if S.MissingText() then f.ask:Show() else f.ask:Hide() end
	f:Show()
	return text
end

function S.OnTradeShow()
	-- A trade still waiting for its money or the game's word is settled
	-- now, as at the end of its wait: the new one takes its place.
	local c = S.closed
	if c and c.wait then S.Settle(c.t, true) end
	local partner = S.UnitName("NPC")
	S.trade = { partner = partner, accept = { 0, 0 }, gold = goldNow() }
	S.closed = nil
	-- A trade with a player who asked: their request's row is marked.
	local row = partner and S.RowOf(partner)
	if row then
		S.trade.row = row
		if S.Mark(row, "o") then S.Refresh() end
	end
	S.trade.snap = S.TradeRead()
	S.TradeRefresh()
end

local function bothAccepted(t) return t.accept[1] == 1 and t.accept[2] == 1 end

-- The gold and the things before the trade are read again as the window and
-- the accepts change, never once both have accepted (they may move then).
local function readBefore(t)
	if bothAccepted(t) then return end
	t.gold, t.bags = goldNow() or t.gold, {}
	for _, side in ipairs({ "items", "mine", }) do
		for id in pairs(t.snap and t.snap[side] or {}) do t.bags[id] = itemCount(id) end
	end
end
-- Whether the bags changed by exactly what the trade moves: it went through,
-- whatever the game says and when. False with nothing to tell by.
local function bagsMoved(t)
	local snap, any = t.snap, false
	for id, had in pairs(snap and t.bags or {}) do
		local n = (snap.items[id] or 0) - (snap.mine[id] or 0)
		if itemCount(id) - had ~= n then return false end
		any = any or n ~= 0
	end
	return any
end

function S.OnTradeChanged()
	local t = S.trade
	if not t then return end
	t.snap = S.TradeRead() or t.snap
	readBefore(t)
	S.TradeRefresh()
end

function S.OnTradeAccept(player, target)
	local t = S.trade
	if not t then return end
	readBefore(t)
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

-- What one unit of an item received as a tip is worth, by the addon's one
-- valuation: what it nets at this auction house after the cut, or what a
-- merchant pays when that is more (Disenchant.lua's D.UnitHere, the value
-- of a result: an essence the better of selling it as it is and
-- converted); for gear this character can disenchant, what disenchanting
-- it gives when that is more (Disenchant.lua's offer, D.CraftOffer). nil
-- when nothing tells a value.
function S.ItemValue(id)
	local G, D = ns.Guard, ns.Disenchant
	if not (id and G and G.Ask) then return nil end
	local bps = floor(((G.Cut and G.Cut()) or 0.05) * 10000 + 0.5)
	local unit = D and D.UnitHere and D.UnitHere(id, bps) or nil
	local offer = D and D.CraftOffer and D.CraftOffer(id) or nil
	local de = offer and tonumber(offer.unit)
	if de and de > 0 and (not unit or de > unit) then unit = de end
	return unit
end

-- The money, materials and items gathered for one service as a record (no
-- name): { at, s = spell (when known), e = the enchant as the window said
-- it, m = money received, r = { [itemID] = units } (the enchant's
-- reagents the client handed over, one cast at most), ti = { [itemID] =
-- units } (the other items received, and reagents beyond one cast: a tip
-- in items), tv = what those are worth (S.ItemValue; absent when none has
-- a value), mats = "client" | "own" | "mixed" (whose materials one cast
-- used: every reagent the client's, none, or some), v = what the player's
-- own were worth, c = what they were bought for, t = the tip }. `items`:
-- every unit received for it, net of what the player gave back.
--
-- The tip is the money and the items' value less what the player's own
-- materials were worth: what the client handed over counts against what
-- one cast takes, the rest came from the player's bags, at today's value
-- (S.Materials: the one valuation). An enchant the addon cannot tell (no
-- recipe) keeps every item as materials and counts its money whole only
-- when the client brought some; otherwise its tip is unknown, as it is
-- when one of the player's own materials has no price. The historical cost
-- `c` is the same units at the average price the player paid for each
-- item (the addon's own purchase records, S.PaidUnit); absent when one of
-- them was never bought (gathered, disenchanted, or bought before the
-- records) or the enchant is not known; 0 with the client's materials
-- only. It is kept apart: `v` and `t` stay as they are.
function S.Service(spell, ench, money, items, at)
	local e = { at = at or ns.Now(), s = spell, e = ench, m = math.max(0, floor(tonumber(money) or 0)) }
	local rest = {}
	for id, n in pairs(items or {}) do
		n = floor(tonumber(n) or 0)
		if n > 0 then rest[id] = n end
	end
	local r = spell and S.Recipe(spell)
	if not (r and #r.r > 0) then
		local got = next(rest) ~= nil
		if got then e.r = rest end
		e.mats = got and "client" or "own"
		e.t = got and e.m or nil
		return e
	end
	local m = S.Materials(spell)
	local mine, any, value, paid = 0, false, 0, 0
	for k, x in ipairs(r.r) do
		local id, need = tonumber(x[1]), tonumber(x[2]) or 1
		local from = math.min(need, id and rest[id] or 0)
		if from > 0 then
			e.r = e.r or {}
			e.r[id] = (e.r[id] or 0) + from
			rest[id] = rest[id] - from
			if rest[id] <= 0 then rest[id] = nil end
			any = true
		end
		if from < need then
			mine = mine + 1
			local unit = m and m.parts[k] and m.parts[k].unit
			value = (value and unit) and (value + unit * (need - from)) or nil
			local cost = S.PaidUnit(id)
			paid = (paid and cost) and (paid + cost * (need - from)) or nil
		end
	end
	if next(rest) then
		e.ti = rest
		local tv
		for id, n in pairs(rest) do
			local unit = S.ItemValue(id)
			if unit then tv = (tv or 0) + unit * n end
		end
		e.tv = tv and floor(tv + 0.5) or nil
	end
	e.mats = (mine == 0 and "client") or (not any and "own") or "mixed"
	e.v = value
	e.c = paid and floor(paid + 0.5) or nil
	e.t = value and (e.m + (e.tv or 0) - value) or nil
	return e
end

-- A service's id, the app's key to update it rather than add it twice:
-- «<at>-<spell or 0>», with «-2», «-3» when that one is taken (in the log
-- or among the ones taken off it).
function S.NewId(list, e, removed)
	local base = string.format("%d-%d", floor(tonumber(e.at) or 0), floor(tonumber(e.s) or 0))
	local used = {}
	for _, x in ipairs(list or {}) do
		if type(x) == "table" and x.id ~= nil then used[tostring(x.id)] = true end
	end
	for id in pairs(type(removed) == "table" and removed or {}) do used[tostring(id)] = true end
	local id, k = base, 1
	while used[id] do
		k = k + 1
		id = base .. "-" .. k
	end
	return id
end

-- Every service of the log with its id: those logged before ids get
-- theirs in the log's order (the app derives the same ones for a save
-- that has none). Returns how many were given one.
function S.EnsureIds(list, removed)
	local n = 0
	for _, e in ipairs(type(list) == "table" and list or {}) do
		if type(e) == "table" and e.id == nil then
			e.id = S.NewId(list, e, removed)
			n = n + 1
		end
	end
	return n
end

-- Keeps a service in the character's saved data (the last S.LOG), with its
-- id.
function S.Log(e)
	local c = ns.Char()
	if not c then return nil end
	c.services = type(c.services) == "table" and c.services or {}
	S.EnsureIds(c.services, c.servicesRemoved)
	if e.id == nil then e.id = S.NewId(c.services, e, c.servicesRemoved) end
	if ns.Learn then ns.Safe(ns.Learn.OnService, e) end
	c.services[#c.services + 1] = e
	while #c.services > S.LOG do table.remove(c.services, 1) end
	return e
end

-- ------------------------------------------- a service's several trades
-- A customer often trades several times with the enchanter, usually in a
-- party: the materials first, then the item in the slot not traded while
-- the enchanter casts, then the payment (money, or an item given as a
-- tip). Each completed trade is kept per partner in this file's memory
-- only (never saved, the names included): when, the items and the money
-- received, the items and the money the player gave, and for a service
-- trade the id of its record. SESSION_TRADES trades a partner,
-- SESSION_PARTNERS partners, SESSION_KEEP seconds.
--
-- A service gathers its partner's trades of the BEFORE seconds before it
-- and of the AFTER seconds after it: one cast's reagents from its own
-- trade first, then from the trades before it (the newest first), then
-- from those after it (a client paying the materials back); the money and
-- every other item of a trade go to the service that trade belongs to
-- (one in its own trade; a trade AFTER seconds after a service belongs to
-- it, the most recent one; else a trade BEFORE seconds before one belongs
-- to the next). Each time a trade with a partner completes, their
-- services are worked out again and rewritten in place: a record changed
-- after it was logged gets `u`, the time of that change.
S.SESSION_TRADES, S.SESSION_PARTNERS, S.SESSION_KEEP = 10, 20, 3600
S.BEFORE, S.AFTER = 1200, 600
-- partner → { last, cut (the newest trade let go), trades = { { at, got =
-- { [itemID] = n }, money, gave = { [itemID] = n }, paid, svc, spell,
-- presumed (completed without evidence) } } }
S.sessions = {}

local function copyCounts(t)
	local out = {}
	for id, n in pairs(type(t) == "table" and t or {}) do
		n = tonumber(n)
		if n and n > 0 then out[id] = n end
	end
	return out
end

-- What a trade's snapshot brought: the units received less those the
-- player put in, by item, and the money (theirs less the player's).
local function netOf(snap)
	local items = copyCounts(snap.items)
	for id, n in pairs(copyCounts(snap.mine)) do
		if items[id] then
			items[id] = items[id] - n
			if items[id] <= 0 then items[id] = nil end
		end
	end
	return items, math.max(0, tonumber(snap.money) or 0)
end

-- The trades kept: SESSION_KEEP seconds, SESSION_TRADES a partner,
-- SESSION_PARTNERS partners (the one traded with longest ago goes).
function S.PruneSessions(now)
	now = now or ns.Now()
	local n = 0
	for name, p in pairs(S.sessions) do
		while p.trades[1] and (now - p.trades[1].at > S.SESSION_KEEP or #p.trades > S.SESSION_TRADES) do
			p.cut = math.max(p.cut or 0, p.trades[1].at)
			table.remove(p.trades, 1)
		end
		if p.trades[1] then n = n + 1 else S.sessions[name] = nil end
	end
	while n > S.SESSION_PARTNERS do
		local oldest, at
		for name, p in pairs(S.sessions) do
			if not at or p.last < at then oldest, at = name, p.last end
		end
		S.sessions[oldest] = nil
		n = n - 1
	end
end

-- A completed trade kept in memory for its partner (`partner`: the name
-- the trade window gave). Returns the trade kept, or nil without a name.
function S.NoteTrade(partner, snap, now)
	if type(partner) ~= "string" or partner == "" or type(snap) ~= "table" then return nil end
	now = now or ns.Now()
	local p = S.sessions[partner] or { trades = {} }
	S.sessions[partner] = p
	local x = { at = now, got = copyCounts(snap.items), gave = copyCounts(snap.mine),
		money = math.max(0, tonumber(snap.got or snap.money) or 0), paid = math.max(0, tonumber(snap.gave) or 0) }
	p.trades[#p.trades + 1] = x
	p.last = now
	S.PruneSessions(now)
	return x
end

-- The service trade a trade of the list belongs to: itself; else the most
-- recent service AFTER seconds before it; else the next one BEFORE seconds
-- after it; else none.
local function ownerOf(trades, i)
	local x = trades[i]
	if x.svc then return i end
	for j = i - 1, 1, -1 do
		if trades[j].svc then
			if x.at - trades[j].at <= S.AFTER then return j end
			break
		end
	end
	for j = i + 1, #trades do
		if trades[j].svc then
			if trades[j].at - x.at <= S.BEFORE then return j end
			break
		end
	end
	return nil
end

-- What each service of a partner's trades gathered: { [index of its
-- trade] = { money, items = { [itemID] = units }, paid = a trade after
-- it brought money, its completion not presumed } }, by the rule above.
function S.Gather(p)
	local trades = p.trades
	local left = {}
	for i, x in ipairs(trades) do left[i] = copyCounts(x.got) end
	local out = {}
	for j, s in ipairs(trades) do
		if s.svc then
			local items = {}
			out[j] = { money = 0, items = items }
			local order = { j }
			for i = j - 1, 1, -1 do
				if s.at - trades[i].at > S.BEFORE then break end
				if not trades[i].svc then order[#order + 1] = i end
			end
			for i = j + 1, #trades do
				if trades[i].at - s.at > S.AFTER then break end
				if not trades[i].svc then order[#order + 1] = i end
			end
			local r = s.spell and S.Recipe(s.spell)
			for _, x in ipairs(r and r.r or {}) do
				local id, need = tonumber(x[1]), tonumber(x[2]) or 1
				for _, i in ipairs(id and order or {}) do
					if need <= 0 then break end
					local n = math.min(need, left[i][id] or 0)
					if n > 0 then
						left[i][id] = left[i][id] - n
						items[id] = (items[id] or 0) + n
						need = need - n
					end
				end
			end
		end
	end
	for i, x in ipairs(trades) do
		local j = ownerOf(trades, i)
		local o = j and out[j]
		if o then
			o.money = o.money + x.money - x.paid
			if i > j and not x.presumed and x.money > x.paid then o.paid = true end
			for id, n in pairs(left[i]) do
				if n > 0 then o.items[id] = (o.items[id] or 0) + n end
			end
			for id, n in pairs(x.gave) do o.items[id] = (o.items[id] or 0) - n end
		end
	end
	for _, o in pairs(out) do
		o.money = math.max(0, o.money)
		for id, n in pairs(o.items) do
			if n <= 0 then o.items[id] = nil end
		end
	end
	return out
end

-- The player's word that a service's materials were the client's: no own
-- materials, the tip is all the money and the items' value.
local function clientMats(e)
	e.mats, e.v, e.c = "client", nil, nil
	e.t = (tonumber(e.m) or 0) + (tonumber(e.tv) or 0)
end

local FIELDS = { "m", "r", "ti", "tv", "mats", "v", "c", "t" }
local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do
		if b[k] ~= v then return false end
	end
	for k in pairs(b) do
		if a[k] == nil then return false end
	end
	return true
end

-- A logged service `e` takes the figures worked out again (`n`); one the
-- player corrected keeps the client's materials. `now`: the time of the
-- change, set as `u` when something changed. Returns true then.
function S.Apply(e, n, now)
	if e.fix then clientMats(n) end
	local changed = false
	for _, f in ipairs(FIELDS) do
		if not same(e[f], n[f]) then
			e[f] = n[f]
			changed = true
		end
	end
	if changed and now then e.u = now end
	return changed
end

-- The services of a partner's trades worked out again and written in
-- place. `fresh`: the id of the one just logged (not an update). A service
-- taken off the log stays off; one whose earlier trades already left the
-- memory is kept as it is. A service logged as presumed that a payment
-- after it reached (money seen to arrive, or the game's message) is
-- confirmed: the client paid for it. Returns how many were updated.
function S.SettlePartner(partner, now, fresh)
	local p = partner and S.sessions[partner]
	if not p then return 0 end
	now = now or ns.Now()
	local byId = {}
	for _, e in ipairs(S.Services()) do
		if type(e) == "table" and e.id ~= nil then byId[e.id] = e end
	end
	local n = 0
	for j, o in pairs(S.Gather(p)) do
		local s = p.trades[j]
		local e = byId[s.svc]
		if e and not (p.cut and s.at - S.BEFORE <= p.cut) then
			local x = S.Service(s.spell, e.e, o.money, o.items, e.at)
			local changed = S.Apply(e, x, e.id ~= fresh and now or nil)
			if e.presumed and o.paid then
				e.presumed, e.u = nil, now
				changed = true
			end
			if changed and e.id ~= fresh then n = n + 1 end
		end
	end
	return n
end

-- The orders of the crafters' network hear of a trade once, and only of one
-- known to be through.
local function tellOrders(t)
	if t.told or not (t.snap and ns.Orders) then return end
	t.told = true
	ns.Safe(ns.Orders.Traded, t.partner, t.snap, t.spell, t.chosen)
end

-- A trade completed: a service when the item not traded carries an
-- enchantment (or got the enchant the player cast during the trade). The
-- trade is kept for its partner (memory only), and that partner's services
-- are worked out again: a trade with the materials before, the payment
-- after. The row of the player served (the enchant's, else the trade's)
-- is marked «servizio fatto» and stays until it expires or is taken away.
-- `how`: "message" (the game said it), "money" or "bags" (the gold, or the
-- things, moved as the window showed), "accepts" (both accepts, no evidence:
-- the service is logged with `presumed = true`).
function S.Complete(t, how)
	if t.done then return nil end
	t.done = true
	S.completion = how
	local snap = t.snap
	if not snap then return nil end
	local now = ns.Now()
	local known = S.Known()
	local named = snap.ench and S.Named(snap.ench, known)
	local spell = t.cast or (named and named.spell) or nil
	local ench = snap.ench
	if not ench and t.cast and snap.item then ench = S.Recipe(t.cast) and S.Recipe(t.cast).name end
	local presumed = how == "accepts" or nil
	t.spell = spell
	if not presumed then tellOrders(t) end
	local x = S.NoteTrade(t.partner, snap, now)
	if x then x.presumed = presumed end
	local e
	if ench then
		local items, money = netOf(snap)
		local s = S.Service(spell, ench, money, items, now)
		s.presumed = presumed
		e = S.Log(s)
		t.entry = e
		if x and e then x.svc, x.spell = e.id, spell end
	end
	local updated = x and S.SettlePartner(t.partner, now, e and e.id) or 0
	if not e then
		-- A payment after a service: its record changed.
		if updated > 0 then S.Refresh() end
		return nil
	end
	local row
	if t.partner and spell then
		for _, r in ipairs(S.list) do
			if S.Same(r.name, t.partner) and r.spell == spell then row = r end
		end
	end
	row = row or t.row or (t.partner and S.RowOf(t.partner))
	if row then
		S.Mark(row, "o")
		S.Mark(row, "c")
	end
	-- The panel's footer and the terminal's services show it.
	S.Refresh()
	return e
end

-- ------------------------------------------- correcting a logged service
-- A right click on a service (the terminal's «I tuoi servizi»):
-- «Confermato», on a service logged as presumed, clears `presumed` (the
-- player saw it go through); «I materiali erano del cliente» sets the
-- client's materials (no own materials: the tip is the money and the
-- items' value; `fix`), «Togli dal registro» takes it off the log and
-- keeps its id in `servicesRemoved = { [id] = time }` for REMOVED_KEEP
-- seconds, so that the app takes it away too. No figure is typed.
S.REMOVED_KEEP = 30 * 86400

-- The ids taken off the log older than REMOVED_KEEP go (the table with
-- its last one).
function S.PruneRemoved(c, now)
	if type(c) ~= "table" or type(c.servicesRemoved) ~= "table" then return 0 end
	now = now or ns.Now()
	local gone = 0
	for id, at in pairs(c.servicesRemoved) do
		if type(at) ~= "number" or now - at > S.REMOVED_KEEP then
			c.servicesRemoved[id] = nil
			gone = gone + 1
		end
	end
	if next(c.servicesRemoved) == nil then c.servicesRemoved = nil end
	return gone
end

-- «I materiali erano del cliente»: the service `e` of the log.
function S.FixService(e, now)
	local c = charRecord()
	local list = c and type(c.services) == "table" and c.services or {}
	for _, x in ipairs(list) do
		if x == e then
			S.EnsureIds(list, c.servicesRemoved)
			clientMats(e)
			e.fix = true
			e.u = now or ns.Now()
			S.Refresh()
			return true
		end
	end
	return false
end

-- «Confermato»: the service `e` of the log, logged as presumed, went
-- through; it counts as any other from now on (`u` the time).
function S.ConfirmService(e, now)
	if type(e) ~= "table" or not e.presumed then return false end
	local c = charRecord()
	local list = c and type(c.services) == "table" and c.services or {}
	for _, x in ipairs(list) do
		if x == e then
			S.EnsureIds(list, c.servicesRemoved)
			e.presumed = nil
			e.u = now or ns.Now()
			S.Refresh()
			return true
		end
	end
	return false
end

-- «Togli dal registro»: the service `e` leaves the log; its id is kept for
-- the app.
function S.RemoveService(e, now)
	local c = charRecord()
	local list = c and type(c.services) == "table" and c.services or {}
	now = now or ns.Now()
	for i, x in ipairs(list) do
		if x == e then
			S.EnsureIds(list, c.servicesRemoved)
			table.remove(list, i)
			c.servicesRemoved = type(c.servicesRemoved) == "table" and c.servicesRemoved or {}
			c.servicesRemoved[x.id] = now
			S.PruneRemoved(c, now)
			S.Refresh()
			return true
		end
	end
	return false
end

-- A logged service's menu beside `anchor` (the terminal's row).
function S.OpenServiceMenu(e, anchor)
	if type(e) ~= "table" then return nil end
	local f = buildPick()
	S.pick = { service = e, mode = "service", offset = 0, anchor = anchor }
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", anchor or S.frame or UIParent, anchor and "TOPRIGHT" or "CENTER", 4, 0)
	f:Show()
	S.RefreshPick()
	return f
end

-- How long a trade both accepted waits, once its window closed, for the
-- money to move (PLAYER_MONEY) or the game's message, in seconds; the
-- trades left out for want of the money, this session (the self-test's
-- note).
S.SETTLE, S.unconfirmed = 3, 0

-- What a trade moves into the player's gold, as its window showed it: the
-- other player's money less the player's (below 0: the player paid).
local function due(t)
	local snap = t.snap or {}
	return (tonumber(snap.got) or 0) - (tonumber(snap.gave) or 0)
end

-- A trade both accepted whose window closed without the game's word yet
-- (S.closed.wait): the evidence decides. Money due either way: completed
-- once the player's gold moved by exactly that much from before the trade
-- ("money"); when the wait is over (`final`) without it, nothing is
-- logged (S.unconfirmed). No money moved (the materials, the enchant), or
-- no gold read before it: when the wait is over, completed if the bags
-- changed by exactly what was in it ("bags"), else, with no evidence, as
-- presumed ("accepts"). A failure the game said meanwhile logs nothing.
-- Not verified on the client: the order of PLAYER_MONEY, TRADE_CLOSED and
-- the game's message. Returns true once decided.
function S.Settle(t, final)
	local c = S.closed
	if not (c and c.t == t and c.wait) then return false end
	if t.done or c.failed then
		c.wait = nil
		return true
	end
	local d = due(t)
	if d ~= 0 and t.gold then
		local now = goldNow()
		if now and now - t.gold == d then
			c.wait = nil
			S.Complete(t, "money")
			return true
		end
		if not final then return false end
		c.wait = nil
		S.unconfirmed = S.unconfirmed + 1
		return true
	end
	if not final then return false end
	c.wait = nil
	S.Complete(t, bagsMoved(t) and "bags" or "accepts")
	return true
end

-- The player's gold changed (PLAYER_MONEY): a closed trade waiting for its
-- money is settled.
function S.OnMoney()
	local c = S.closed
	if c and c.wait then S.Settle(c.t) end
end

function S.OnTradeClosed()
	local t = S.trade
	S.trade = nil
	if S.tradeFrame then S.tradeFrame:Hide() end
	if ns.OrdersUI then ns.OrdersUI.AtTrade(nil) end
	if not t or t.done then return end
	local both = bothAccepted(t)
	-- (A message that the trade failed may come before the window closes.)
	S.closed = { t = t, at = ns.Now(), failed = t.failed, wait = both or nil }
	if not both then return end
	-- Both accepts at 1, then TRADE_CLOSED: the money decides (the gold may
	-- have moved already), else the end of the wait, unless the game's own
	-- message says it first (complete, or failed).
	if S.Settle(t) then return end
	if C_Timer and C_Timer.After then
		C_Timer.After(S.SETTLE, function() ns.Safe(S.Settle, t, true) end)
	else
		S.Settle(t, true)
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
	if not what then return what end
	if t.done then
		-- The game's word after the wait logged it as presumed: confirmed,
		-- or taken off the log (a failure said late).
		if what == "complete" then tellOrders(t) end
		local e = type(t.entry) == "table" and t.entry.presumed and t.entry or nil
		if e and what == "complete" then
			if S.ConfirmService(e) then S.completion = "message" end
		elseif e and S.closed and S.closed.t == t then
			S.RemoveService(e)
		end
		return what
	end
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
-- The game's word that the player sent a whisper (its text, then whom to).
S.SENT_EVENT = "CHAT_MSG_WHISPER_INFORM"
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
			if invalid({ S.SENT_EVENT }) then
				x = x .. T("; le risposte inviate non si vedono (manca ", "; replies sent are not seen (missing ") .. S.SENT_EVENT .. ")"
			end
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

-- The self-test's technical note: what this session read and counted,
-- the channels by the game's zone channel id («2=Trade»), the trade's
-- message names, the trades left out because their money was not seen
-- (when any).
function S.Status()
	local names = {}
	for name in pairs(S.infoNames) do names[#names + 1] = name end
	table.sort(names)
	local ids = {}
	for z in pairs(S.channels) do ids[#ids + 1] = z end
	table.sort(ids)
	for i, z in ipairs(ids) do ids[i] = z .. "=" .. S.channels[z] end
	local median = S.TipMedian()
	local c = S.counted
	return string.format("enchanting requests: %d this session, %d listed now; chat skipped %d%s, secret %d; %d enchants known; "
		.. "listening %d min (resting, chat readable); asks counted: known %d, unknown %d, generic %d, unread %d; channels seen: %s; "
		.. "services logged %d%s; trade completion %s; trade messages seen: %s",
		S.seen, S.Count(), S.skipped, S.skipWhy and (" (" .. tostring(S.skipWhy) .. ")") or "", S.secret, #S.Known(),
		floor(S.listened / 60), c.k, c.x, c.g, c.u, #ids > 0 and table.concat(ids, ", ") or "none",
		#S.Services(), median and (", median tip " .. ns.Coins(median)) or "", S.completion and ("read from " .. S.completion) or "not seen yet", #names > 0 and table.concat(names, ", ") or "none")
		.. (S.unconfirmed > 0 and string.format("; trades left out (money not seen) %d", S.unconfirmed) or "")
end

-- The second note: the requests' path this session (the whispers the game
-- said were sent, CHAT_MSG_WHISPER_INFORM, are still to be confirmed on
-- Forever), the sellers kept in memory, the fees set, how the last alert
-- was shown (the raid notice, the error line or the addon's own frame).
function S.PathStatus()
	local f = S.funnel
	S.ExpireSellers()
	local c = charRecord()
	local fees = 0
	for _ in pairs(c and type(c.fees) == "table" and c.fees or {}) do fees = fees + 1 end
	return string.format("enchanting path: %d requests, %d replies prepared, %d sent (whispers sent seen %d), %d trades, %d services; sellers seen %d (memory only); fees set %d; alert %s",
		f.n, f.p, f.s, S.informs, f.o, f.c, #S.sellers, fees, S.alertWay and ("shown by " .. S.alertWay) or "not shown yet")
end

-- ---------------------------------------------------------------- events

for _, event in ipairs(S.CHAT_EVENTS) do
	ns.On(event, function(e, ...) S.OnChat(e, ...) end)
end
ns.On(S.SENT_EVENT, function(_, msg, target) S.OnWhisperSent(msg, target) end)
ns.On("GROUP_ROSTER_UPDATE", function() S.OnRoster() end)
ns.On("PLAYER_REGEN_ENABLED", function() S.AfterCombat() end)
ns.On("SPELL_TEXT_UPDATE", function(_, spellID) S.SpellText(tonumber(spellID)) end)
-- What the enchants known come from changes: a profession window read, a
-- recipe or a spell learned, a profession learned or left. Dropped at
-- once, and again once Capture.lua wrote what it read (a moment after the
-- last of these events: it waits up to 2 s for the burst to end).
local settled = 0
for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "LEARNED_SPELL_IN_TAB" }) do
	ns.On(event, function()
		S.ForgetKnown()
		if not (C_Timer and C_Timer.After) then return end
		settled = settled + 1
		local mine = settled
		C_Timer.After(2.5, function() if settled == mine then S.ForgetKnown() end end)
	end)
end
ns.On("TRADE_SHOW", function() S.OnTradeShow() end)
for _, event in ipairs({ "TRADE_UPDATE", "TRADE_TARGET_ITEM_CHANGED", "TRADE_PLAYER_ITEM_CHANGED", "TRADE_MONEY_CHANGED" }) do
	ns.On(event, function() S.OnTradeChanged() end)
end
ns.On("TRADE_ACCEPT_UPDATE", function(_, player, target) S.OnTradeAccept(player, target) end)
ns.On("TRADE_CLOSED", function() S.OnTradeClosed() end)
ns.On("PLAYER_MONEY", function() S.OnMoney() end)
ns.On("UI_INFO_MESSAGE", function(_, kind, msg) S.OnInfo(kind, msg) end)
ns.On("UI_ERROR_MESSAGE", function(_, kind, msg) S.OnInfo(kind, msg) end)
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID) S.OnCast(unit, spellID) end)

-- At login: the demand's old hours and weeks go; the ages in the panel
-- and the terminal's Services tab move on and the old requests go (every
-- 20 seconds: S.Tick); the listening is counted (a tick about every
-- minute, cheap: a few reads). The services logged before ids get theirs;
-- the ids taken off the log older than 30 days go.
function S.OnLogin()
	S.Prune(nil, nil, true)
	local c = charRecord()
	if c then
		if type(c.services) == "table" then S.EnsureIds(c.services, c.servicesRemoved) end
		S.PruneRemoved(c)
	end
	if not (C_Timer and C_Timer.NewTicker) then return end
	if not S.ticker then
		S.ticker = C_Timer.NewTicker(20, function() ns.Safe(S.Tick) end)
	end
	if not S.listenTicker then
		S.lastTick = ns.Now()
		S.listenTicker = C_Timer.NewTicker(S.TICK, function() ns.Safe(S.ListenTick) end)
	end
end
ns.On("PLAYER_LOGIN", function() S.OnLogin() end)
