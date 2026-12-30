-- Azeroth Capital — the addon's language (docs/TRANSLATING.md).
--
-- Strings are written as pairs, ns.T("Mercato", "Market"): Italian and
-- English are inline, and the English text is the key of every other
-- language. A catalogue is Locales/<lang>.lua, compiled by
-- scripts/i18n.py from i18n/addon/<lang>.json and listed in the TOC after
-- this file. Formats work as they are: string.format(ns.T("%d pezzi",
-- "%d units"), n) looks up the format, then fills it.
--
-- Memory: a catalogue is kept only when its language is the game client's
-- or the app's (AppData), the two known while the files load; any other
-- returns at once. Once the saved choice is read (ADDON_LOADED), only the
-- table of the language spoken stays. A language that is neither the
-- client's nor the app's cannot be chosen in game: its file did not keep
-- its table (the saved variables load after the files).

local _, ns = ...

-- The client's locale, as GetLocale says it, and the language it speaks.
local CLIENT = {
	deDE = "de", frFR = "fr", esES = "es", esMX = "es", itIT = "it", ptBR = "pt",
	ruRU = "ru", koKR = "ko", zhTW = "zh-TW", zhCN = "zh-CN", enUS = "en", enGB = "en",
}
-- Each language's name in its own words, for the pickers.
local NAMES = {
	it = "Italiano", en = "English", de = "Deutsch", fr = "Français", es = "Español", pt = "Português",
	ru = "Русский", ko = "한국어", ["zh-TW"] = "繁體中文", ["zh-CN"] = "简体中文",
}
-- How numbers are written: the thousands' separator and the decimal one.
local NUMBERS = {
	it = { ".", "," }, en = { ",", "." }, de = { ".", "," }, fr = { " ", "," }, es = { ".", "," },
	pt = { ".", "," }, ru = { " ", "," }, ko = { ",", "." }, ["zh-TW"] = { ",", "." }, ["zh-CN"] = { ",", "." },
}
-- Symbols a catalogue may set, their English default, and the client's own
-- global for them (used when the client speaks the language chosen).
local SYMBOLS = {
	["coin.gold"] = { "g", "GOLD_AMOUNT_SYMBOL" },
	["coin.silver"] = { "s", "SILVER_AMOUNT_SYMBOL" },
	["coin.copper"] = { "c", "COPPER_AMOUNT_SYMBOL" },
}
local PSEUDO = "xx"

local lang, catalogue = "en", nil -- the language spoken, its table (nil: inline)
local catalogues, shipped = {}, {}
local choice, pseudoOn = nil, false

function ns.ClientLanguage()
	return CLIENT[GetLocale and GetLocale() or ""] or "en"
end

local function appLanguage()
	local d = AzerothCapitalAppData
	local l = type(d) == "table" and d.lang
	return type(l) == "string" and l ~= "" and l or nil
end

-- Whether the app wrote its sentences in the language spoken here. (It
-- writes them in the one chosen in game from the save after the choice:
-- until then, or with an older app, what it said in another language is
-- left out where the addon has the figures of its own.)
function ns.AppSpeaks()
	local d = AzerothCapitalAppData
	local l = type(d) == "table" and (d.said or d.lang)
	return not (type(l) == "string" and l ~= "") or l == lang or lang == PSEUDO
end

-- The text in the language spoken: Italian and English inline, any other
-- from its catalogue, English when the catalogue lacks it.
function ns.T(it, en)
	if lang == "it" then return it end
	if catalogue then return catalogue[en] or en end
	return en
end

-- string.format, with one of a thing said in the singular: the texts with
-- a count of crafts are written in the plural ("1 crafts" -> "1 craft").
local ONE = {
	it = { creazioni = "creazione", giorni = "giorno" },
	en = { crafts = "craft", days = "day" },
	de = { Herstellungen = "Herstellung", Tage = "Tag" },
	fr = { fabrications = "fabrication", jours = "jour" },
	es = { fabricaciones = "fabricación", creaciones = "creación", ["días"] = "día" },
}
function ns.Words(text, ...)
	local out = string.format(text, ...)
	for many, one in pairs(ONE[lang] or ONE.en) do out = out:gsub("%f[%d]1 " .. many, "1 " .. one) end
	return out
end

-- "it", "en", a catalogue's code, or "xx" (the pseudo-locale).
function ns.Language()
	return lang
end

function ns.LanguageName(code)
	return NAMES[code] or code
end

-- The codes /ac lang and the options offer: Italian, English, then every
-- catalogue the addon ships, in order.
function ns.LanguageCodes()
	local out = { "it", "en" }
	local more = {}
	for code in pairs(shipped) do more[#more + 1] = code end
	table.sort(more)
	for _, code in ipairs(more) do out[#out + 1] = code end
	return out
end

function ns.LanguageShipped(code)
	return code == "it" or code == "en" or shipped[code] == true
end

-- Whether a language can be spoken now (its table is in memory).
function ns.LanguageReady(code)
	return code == "it" or code == "en" or catalogues[code] ~= nil
end

-- Whether a language can be chosen in game at all: its table is kept only
-- when the client or the app speaks it.
function ns.LanguageLoadable(code)
	return ns.LanguageReady(code) or (shipped[code] and (code == ns.ClientLanguage() or code == appLanguage())) or false
end

-- The pseudo-locale: the English text with accented letters, ~30% longer,
-- in brackets ("Today" -> "[Tôðàý ~~]"), so a string that does not go
-- through a catalogue, or that gets cut, shows at once. scripts/i18n.py
-- holds the same rule (i18n/pseudo.tsv: the cases test_i18n.lua checks).
local KEEP = { "^{[%a_][%w_]*}", "^%%%%", "^%%[-+ #0]*%d*%.?%d*%a", "^|c%x%x%x%x%x%x%x%x", "^|[rn]", "^|T[^|]*|t", "^|H[^|]*|h", "^|A[^|]*|a", "^||" }
local ACCENT = {}
do
	local from, to = "AEIOUYCNDaeiouycnd", { "Å", "É", "Î", "Ö", "Ü", "Ý", "Ç", "Ñ", "Ð", "à", "é", "î", "ô", "ü", "ý", "ç", "ñ", "ð" }
	for i = 1, #from do ACCENT[from:sub(i, i)] = to[i] end
end

function ns.Pseudo(text)
	if type(text) ~= "string" or text == "" then return text end
	local out, count, i, len = {}, 0, 1, #text
	while i <= len do
		local s, e
		for _, p in ipairs(KEEP) do
			s, e = text:find(p, i)
			if s then break end
		end
		if s then
			out[#out + 1] = text:sub(s, e)
			i = e + 1
		else
			local ch, b = text:sub(i, i), text:byte(i)
			out[#out + 1] = ACCENT[ch] or ch
			if b < 128 or b >= 192 then count = count + 1 end
			i = i + 1
		end
	end
	local pad = math.max(1, math.floor((count * 3 + 9) / 10))
	return "[" .. table.concat(out) .. " " .. string.rep("~", pad) .. "]"
end
local pseudoTable = setmetatable({}, { __index = function(_, en) return ns.Pseudo(en) end })

-- Picks the language: `want` ("it", "en", a code, nil or "auto"), else the
-- app's, else the client's, else English; a language whose table is not in
-- memory is skipped. Returns the language spoken.
function ns.SetLanguage(want)
	choice = want
	local l
	if want and want ~= "auto" and ns.LanguageReady(want) then
		l = want
	elseif appLanguage() and ns.LanguageReady(appLanguage()) then
		l = appLanguage()
	elseif ns.LanguageReady(ns.ClientLanguage()) then
		l = ns.ClientLanguage()
	else
		l = "en"
	end
	if pseudoOn then l = PSEUDO end
	lang = l
	catalogue = (l == PSEUDO and pseudoTable) or catalogues[l]
	return lang
end

-- The language the choice asks for whose table is not in memory (after
-- login only the spoken one's is kept): spoken after a /reload. nil when
-- what is chosen is what is spoken.
function ns.LanguageAfterReload()
	if pseudoOn then return nil end
	local l = choice
	if not l or l == "auto" then
		l = appLanguage()
		if not (l and ns.LanguageShipped(l)) then l = ns.ClientLanguage() end
	end
	return l ~= lang and ns.LanguageShipped(l) and ns.LanguageLoadable(l) and l or nil
end

-- /ac debug pseudo: the pseudo-locale for this session (never saved).
function ns.SetPseudo(on)
	pseudoOn = on and true or false
	return ns.SetLanguage(choice)
end

-- Called by each Locales file as it loads: whether to keep its table.
function ns.LocaleWanted(code)
	shipped[code] = true
	return code == ns.ClientLanguage() or code == appLanguage()
end

function ns.AddCatalogue(code, entries)
	catalogues[code] = entries
	ns.SetLanguage(choice)
end

-- Once the saved choice is known: only the table of the language spoken
-- stays (a German client whose player chose English keeps no German).
function ns.KeepSpokenCatalogue()
	for code in pairs(catalogues) do
		if code ~= lang then catalogues[code] = nil end
	end
end

-- A symbol a translator may set (coin.gold, coin.silver, coin.copper):
-- Italian and English write g, s and c; another language the client's own
-- (GOLD_AMOUNT_SYMBOL…) when the client speaks it, else its catalogue's,
-- else the English one.
function ns.Symbol(key)
	local s = SYMBOLS[key]
	if not s then return key end
	if lang == "it" or lang == "en" or lang == PSEUDO then return s[1] end
	local g = _G and _G[s[2]]
	if lang == ns.ClientLanguage() and type(g) == "string" and g ~= "" then return g end
	local v = catalogue and rawget(catalogue, key)
	if type(v) == "string" and v ~= "" then return v end
	return s[1]
end

-- The thousands' separator and the decimal one of the language spoken.
function ns.NumberSeparators()
	local n = NUMBERS[lang] or NUMBERS.en
	return n[1], n[2]
end

ns.SetLanguage(nil)
