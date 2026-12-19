-- Tests of the addon's language (Locale.lua, docs/TRANSLATING.md): the
-- client's locale and the app's choice, Italian and English inline, a
-- catalogue's lookup and its English fallback, formats, which catalogue
-- files keep their table, the override and what it says, the coins'
-- letters and the numbers' separators, and the pseudo-locale against the
-- cases scripts/i18n.py writes (i18n/pseudo.tsv). Lua 5.1:
--
--   cd addon/tests && lua5.1 test_i18n.lua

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

local DIR = "../AzerothCapital"
-- Locale.lua alone, as the client loads it, with this client's locale.
local function fresh(locale, appLang)
	GetLocale = function() return locale end
	AzerothCapitalAppData = appLang and { lang = appLang } or nil
	local ns = {}
	assert(loadfile(DIR .. "/Locale.lua"))("AzerothCapital", ns)
	return ns
end
-- A catalogue file as scripts/i18n.py compiles it (addon_locale).
local function catalogue(ns, code, entries)
	local lines = { "local _, ns = ...", string.format("if not ns.LocaleWanted(%q) then return end", code), string.format("ns.AddCatalogue(%q, {", code) }
	for k, v in pairs(entries) do lines[#lines + 1] = string.format("\t[%q] = %q,", k, v) end
	lines[#lines + 1] = "})"
	assert(loadstring(table.concat(lines, "\n")))("AzerothCapital", ns)
end
local DE = {
	["Market"] = "Markt",
	["%d units at %s"] = "%d Stück zu %s",
	["Automatic (English)"] = "Automatisch (Deutsch)",
	["coin.gold"] = "G",
}
local FR = { ["Market"] = "Marché" }

-- ---------------------------------------------------- the client's language
do
	local ns = fresh("itIT")
	check(ns.Language() == "it" and ns.T("Mercato", "Market") == "Mercato", "an Italian client: Italian, inline")
	ns = fresh("enUS")
	check(ns.Language() == "en" and ns.T("Mercato", "Market") == "Market", "an English client: English")
	ns = fresh("deDE")
	check(ns.ClientLanguage() == "de" and ns.Language() == "en", "a German client without a German catalogue: English")
	for locale, code in pairs({ deDE = "de", frFR = "fr", esES = "es", esMX = "es", itIT = "it", ptBR = "pt", ruRU = "ru", koKR = "ko", zhTW = "zh-TW", zhCN = "zh-CN", enUS = "en", enGB = "en" }) do
		check(fresh(locale).ClientLanguage() == code, locale .. " speaks " .. code)
	end
	check(fresh("xxXX").ClientLanguage() == "en", "an unknown client: English")
end

-- -------------------------------------------------------- a catalogue's lookup
do
	local ns = fresh("deDE")
	catalogue(ns, "de", DE)
	catalogue(ns, "fr", FR)
	check(ns.Language() == "de", "the German catalogue loaded: German")
	check(ns.T("Mercato", "Market") == "Markt", "a key: its translation")
	check(ns.T("Vendi", "Sell") == "Sell", "a key the catalogue lacks: English")
	check(string.format(ns.T("%d pezzi a %s", "%d units at %s"), 3, "2g") == "3 Stück zu 2g", "a format is a key, filled after")
	check(ns.LanguageShipped("fr") and not ns.LanguageReady("fr"), "French ships, but its file returned at once: not the client's, not the app's")
	check(ns.LanguageShipped("de") and ns.LanguageReady("de") and not ns.LanguageShipped("es"), "German ships and is ready; Spanish does not ship")
	local codes = table.concat(ns.LanguageCodes(), ",")
	check(codes == "it,en,de,fr", "the codes /ac lang offers: " .. codes)
	-- Italian and English stay inline whatever the catalogues.
	check(ns.SetLanguage("it") == "it" and ns.T("Mercato", "Market") == "Mercato", "/ac lang it: Italian")
	check(ns.SetLanguage("en") == "en" and ns.T("Mercato", "Market") == "Market", "/ac lang en: English")
	check(ns.SetLanguage("fr") == "de", "a language not in memory: automatic (the client's German)")
	check(ns.SetLanguage(nil) == "de" and ns.SetLanguage("auto") == "de", "automatic: the client's")
	-- The coins' letters and the numbers' separators.
	check(ns.Symbol("coin.gold") == "G" and ns.Symbol("coin.silver") == "s", "a symbol: the catalogue's, else the English one")
	local group, decimal = ns.NumberSeparators()
	check(group == "." and decimal == ",", "German numbers: 1.234,5")
	GOLD_AMOUNT_SYMBOL, SILVER_AMOUNT_SYMBOL = "Go", "Si"
	check(ns.Symbol("coin.gold") == "Go" and ns.Symbol("coin.silver") == "Si", "the client's own symbols first, when the client speaks the language")
	ns.SetLanguage("en")
	check(ns.Symbol("coin.gold") == "g" and ns.Symbol("coin.copper") == "c" and select(2, ns.NumberSeparators()) == ".", "English: g s c, 1,234.5")
	ns.SetLanguage("it")
	check(ns.Symbol("coin.gold") == "g" and ns.NumberSeparators() == ".", "Italian: g s c, as before, 1.234,5")
	GOLD_AMOUNT_SYMBOL, SILVER_AMOUNT_SYMBOL = nil, nil
end

-- ---------------------------------------------------------- the app's choice
do
	-- The app chose French; the client is German: both tables load, the
	-- app's language wins, and once the saved choice is read only the
	-- spoken one stays.
	local ns = fresh("deDE", "fr")
	catalogue(ns, "de", DE)
	catalogue(ns, "fr", FR)
	check(ns.Language() == "fr" and ns.T("Mercato", "Market") == "Marché", "the app's language before the client's")
	check(ns.LanguageReady("de") and ns.LanguageReady("fr"), "the client's and the app's tables while the files load")
	ns.SetLanguage(nil)
	ns.KeepSpokenCatalogue()
	check(ns.LanguageReady("fr") and not ns.LanguageReady("de"), "after ADDON_LOADED: only the spoken table")
	check(ns.LanguageLoadable("de") and not ns.LanguageLoadable("es"), "German loads again after /reload (the client's); Spanish never")
	-- The app speaks Italian: no table at all, Italian inline.
	ns = fresh("deDE", "it")
	catalogue(ns, "de", DE)
	check(ns.Language() == "it" and ns.T("Mercato", "Market") == "Mercato", "the app in Italian: Italian")
	ns.KeepSpokenCatalogue()
	check(not ns.LanguageReady("de"), "and no German table kept")
	-- An app's language the addon does not ship: the client's.
	ns = fresh("itIT", "de")
	check(ns.Language() == "it", "the app in German without a German catalogue: the client's Italian")
end

-- ------------------------------------------------------------- pseudo-locale
do
	local ns = fresh("itIT")
	local cases = 0
	for line in io.lines("../../i18n/pseudo.tsv") do
		if line:sub(1, 1) ~= "#" then
			local input, output = line:match("^(.-)\t(.*)$")
			check(ns.Pseudo(input) == output, "pseudo " .. input .. ": " .. tostring(ns.Pseudo(input)) .. " (scripts/i18n.py: " .. output .. ")")
			cases = cases + 1
		end
	end
	check(cases >= 6, "the pseudo-locale's cases read: " .. cases)
	check(ns.SetPseudo(true) == "xx", "/ac debug pseudo")
	check(ns.T("Oggi", "Today") == "[Tôðàý ~~]" and ns.T("Mercato", nil) == nil, "every text through ns.T in the pseudo-locale")
	check(ns.Symbol("coin.gold") == "g", "the coins keep their English letters")
	check(ns.SetLanguage("en") == "xx", "a choice made meanwhile waits")
	check(ns.SetPseudo(false) == "en" and ns.T("Oggi", "Today") == "Today", "off again: the choice made")
end

-- ------------------------------------------------------- the addon, loaded
do
	GetLocale = function() return "itIT" end
	AzerothCapitalAppData = nil
	local ns = mock.loadAddon(DIR)
	mock.fire("ADDON_LOADED", "AzerothCapital")
	check(#ns.MissingFiles() == 0, "Locale.lua is in the TOC and the self-test's list")
	check(ns.Language() == "it" and ns.Coins(123456) == "12g 34s" and ns.Count(3150) == "3.150", "Italian, as before: coins and counts")
	ns.SetLanguage("en")
	check(ns.Coins(123456) == "12g 34s" and ns.Count(3150) == "3,150" and ns.Signed(-50) == "-50c", "English, as before")
	mock.printed = {}
	ns.Command("debug pseudo")
	check(ns.Language() == "xx" and ns.T("Oggi", "Today") == "[Tôðàý ~~]", "/ac debug pseudo, in game")
	ns.Command("debug pseudo")
	check(ns.Language() == "en", "and off again")
	ns.Command("lang de")
	check(mock.printed[#mock.printed]:find("/ac lang it|en|auto", 1, true) ~= nil, "/ac lang de without a German catalogue: how to use it")
	-- French ships, but neither the client nor the app speaks it: its file
	-- kept no table, so it is not chosen.
	check(ns.LocaleWanted("fr") == false and ns.Options.LanguageUsage() == "it|en|fr|auto", "a French catalogue shipped: offered by /ac lang")
	ns.Command("lang fr")
	check(ns.db.settings.lang == nil and ns.Language() == "en" and mock.printed[#mock.printed]:find("Français loads with a game client", 1, true) ~= nil,
		"/ac lang fr on an Italian client: not chosen, and why: " .. mock.printed[#mock.printed])
	check(ns.Options.Language() == "auto" and ns.Options.CycleLanguage() == "it" and ns.Options.CycleLanguage() == "en" and ns.Options.CycleLanguage() == "auto",
		"the options' row skips a language it cannot load")
end

io.write(string.format("i18n tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
