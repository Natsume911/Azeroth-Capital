-- A fresh install of the addon alone (no desktop app, no saved data), an
-- Italian client, a character with little gold and two professions: what
-- the player reads in the first minutes, against the simulated client with
-- Lua 5.1:
--
--   cd addon/tests && lua5.1 test_firstrun.lua
--
-- The first login and the first scan say what to do next; the texts that
-- need the app say it once, with its link and what to do in game instead;
-- nothing advises selling what the character's own path to 300 needs; a
-- piece of gear has one verdict; every line to buy says what it is for;
-- the words and glyphs are the game's own.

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
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end
local function joined(t) return table.concat(t or {}, "\n") end

-- Every text the player reads is kept, to check its words and glyphs.
local seen = {}
local function saw(t) for _, l in ipairs(t or {}) do seen[#seen + 1] = tostring(l) end end
local function chat()
	local out = mock.printed
	saw(out)
	mock.printed = {}
	return out
end

-- ------------------------------------------------------------ the world
-- Italian names (the client is itIT).
local NAMES = {
	[2447] = "Pacifiore", [765] = "Fogliargenta", [3371] = "Fiala Vuota", [2449] = "Radiceterra", [785] = "Regalmagia",
	[2450] = "Spinarovo", [2452] = "Cardorapido", [118] = "Pozione di Cura Minore", [2454] = "Elisir della Forza del Leone",
	[2455] = "Pozione di Mana Minore", [2456] = "Pozione di Ringiovanimento Minore", [2459] = "Pozione di Rapidità",
	[15210] = "Spadino del Predone", [2555] = "Ricetta: Pozione di Rapidità", [2556] = "Ricetta: Pozione di Ringiovanimento Minore",
	[10940] = "Polvere Strana", [10939] = "Essenza Magica Superiore", [10978] = "Scheggia Scintillante Piccola",
}
mock.itemInfo[2447] = { "Pacifiore", 1, 5, 0, 20, 5, 7, 9, 0 }
mock.itemInfo[765] = { "Fogliargenta", 1, 5, 0, 20, 4, 7, 9, 0 }
mock.itemInfo[3371] = { "Fiala Vuota", 1, 1, 0, 20, 1, 7, 11, 0 }
mock.itemInfo[2449] = { "Radiceterra", 1, 15, 0, 20, 6, 7, 9, 0 }
mock.itemInfo[785] = { "Regalmagia", 1, 10, 0, 20, 5, 7, 9, 0 }
mock.itemInfo[2450] = { "Spinarovo", 1, 15, 0, 20, 6, 7, 9, 0 }
mock.itemInfo[2452] = { "Cardorapido", 1, 15, 0, 20, 4, 7, 9, 0 }
mock.itemInfo[118] = { "Pozione di Cura Minore", 1, 5, 1, 5, 5, 0, 1, 0 }
mock.itemInfo[2454] = { "Elisir della Forza del Leone", 1, 5, 1, 5, 6, 0, 2, 0 }
mock.itemInfo[2455] = { "Pozione di Mana Minore", 1, 10, 5, 5, 8, 0, 1, 0 }
mock.itemInfo[2456] = { "Pozione di Ringiovanimento Minore", 1, 10, 5, 5, 10, 0, 1, 0 }
mock.itemInfo[2459] = { "Pozione di Rapidità", 1, 15, 5, 5, 20, 0, 1, 0 }
mock.itemInfo[15210] = { "Spadino del Predone", 2, 20, 15, 1, 900, 2, 7, 2, "INVTYPE_WEAPON" }
mock.itemInfo[2555] = { "Ricetta: Pozione di Rapidità", 2, 15, 0, 1, 50, 9, 6, 0 }
mock.itemInfo[2556] = { "Ricetta: Pozione di Ringiovanimento Minore", 2, 10, 0, 1, 25, 9, 6, 0 }
mock.itemInfo[10940] = { "Polvere Strana", 1, 25, 0, 20, 0, 7, 12, 0 }
mock.itemInfo[10939] = { "Essenza Magica Superiore", 2, 25, 0, 10, 0, 7, 12, 0 }
mock.itemInfo[10978] = { "Scheggia Scintillante Piccola", 3, 25, 0, 20, 0, 7, 12, 0 }
for id in pairs(NAMES) do mock.cachedItems[id] = true end
for _, id in ipairs({ 2449, 785, 2450, 2452 }) do mock.commodities[id] = true end
C_Item.GetItemNameByID = function(id) return NAMES[id] end

-- Little gold: 8g 50s. Alchimia 62/150, Erbalismo 110/150.
mock.player.money = 85000
function GetProfessionInfo(i)
	if i == 1 then return "Alchimia", 1, 62, 150 end
	if i == 2 then return "Erbalismo", 2, 110, 150 end
end
-- Bags: herbs gathered, a green sword, two recipes.
mock.containers = {
	[0] = { { itemID = 2447, stackCount = 20 }, { itemID = 2447, stackCount = 20 }, { itemID = 765, stackCount = 14 }, { itemID = 785, stackCount = 12 }, { itemID = 2450, stackCount = 9 } },
	[1] = { { itemID = 6948, stackCount = 1, isBound = true }, { itemID = 15210, stackCount = 1 }, { itemID = 2555, stackCount = 1 }, { itemID = 3371, stackCount = 10 }, { itemID = 2556, stackCount = 1 } },
}
local counts = { [2447] = 40, [765] = 14, [785] = 12, [2450] = 9, [15210] = 1, [2555] = 1, [3371] = 10, [2556] = 1 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end

-- The alchemy window: what an alchemist at 62 sees (learned or not).
local RECIPES = {
	[2330] = { "Pozione di Cura Minore", true, 118, { { 2447, 1 }, { 765, 1 }, { 3371, 1 } } },
	[2329] = { "Elisir della Forza del Leone", true, 2454, { { 2449, 1 }, { 765, 1 }, { 3371, 1 } } },
	[2331] = { "Pozione di Mana Minore", true, 2455, { { 785, 1 }, { 765, 1 }, { 3371, 1 } } },
	[2332] = { "Pozione di Ringiovanimento Minore", false, 2456, { { 785, 2 }, { 2447, 1 }, { 3371, 1 } } },
	[2335] = { "Pozione di Rapidità", false, 2459, { { 2452, 1 }, { 2450, 1 }, { 3371, 1 } } },
}
C_TradeSkillUI.GetAllRecipeIDs = function() local t = {} for id in pairs(RECIPES) do t[#t + 1] = id end table.sort(t) return t end
C_TradeSkillUI.GetRecipeInfo = function(id) local r = RECIPES[id] return r and { recipeID = id, name = r[1], learned = r[2] } end
C_TradeSkillUI.GetRecipeSchematic = function(id)
	local r = RECIPES[id]
	if not r then return { outputItemID = nil } end
	local slots = {}
	for _, x in ipairs(r[4]) do slots[#slots + 1] = { reagentType = 1, quantityRequired = x[2], reagents = { { itemID = x[1] } } } end
	return { outputItemID = r[3], quantityMin = 1, quantityMax = 1, reagentSlotSchematics = slots }
end
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchimia", skillLevel = 62, maxSkillLevel = 150 } end
C_TradeSkillUI.GetRecipeCooldown = function() return 0 end

-- The house's listings: { itemID, units each, unit price in copper, how many }.
local MARKET = {
	{ 2447, 20, 18, 12 }, { 2447, 20, 22, 6 }, { 765, 20, 15, 10 }, { 785, 20, 40, 6 }, { 2450, 20, 35, 6 }, { 2449, 20, 30, 6 },
	{ 2452, 10, 45, 4 }, { 3371, 20, 6, 3 }, { 118, 5, 25, 8 }, { 2455, 5, 90, 6 }, { 2454, 5, 70, 4 }, { 2456, 5, 12, 3 }, { 2459, 5, 250, 4 },
	{ 15210, 1, 8000, 1 }, { 2555, 1, 40000, 1 }, { 2556, 1, 3000, 2 }, { 10940, 10, 800, 6 }, { 10939, 1, 4000, 4 }, { 10978, 1, 5000, 3 },
}
mock.replicate = {}
for _, m in ipairs(MARKET) do
	for _ = 1, m[4] do mock.replicate[#mock.replicate + 1] = { itemID = m[1], count = m[2], buyout = m[2] * m[3] } end
end
mock.owned = {}

local function tooltip(id)
	local t = mock.newTooltip(mock.link(id))
	mock.tooltipHooks[1](t, { id = id })
	saw(t.lines)
	return t
end
local function shifted(id)
	local before = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	local t = tooltip(id)
	IsShiftKeyDown = before
	return t
end
local function lineWith(t, part)
	for _, l in ipairs(t.lines) do if has(l, part) then return l end end
	return nil
end

-- ------------------------------------------------------------ fresh install
AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
check(AzerothCapitalAppData == nil, "no data from the app")
mock.fire("ADDON_LOADED", "AzerothCapital")
local S, A, T, Q, N = ns.Session, ns.NativeAuction, ns.Terminal, ns.Queue, ns.Native

-- The news feed, newest first, as text.
local function feed()
	local out = {}
	for _, e in ipairs(ns.News.Items()) do out[#out + 1] = e.text end
	return out
end

-- The first login: what to do goes in the news; the chat gets one short
-- line that there is news, and where.
mock.printed = {}
mock.fire("PLAYER_LOGIN")
local said = chat()
check(#said == 1 and has(said[1], "1 novità — clic sul pulsante della minimappa"), "the first login: one short line: " .. joined(said))
check(has(feed()[1], "Prima volta? Apri la casa d'aste: leggo tutti i prezzi in pochi secondi. Poi il tooltip di ogni oggetto ti dice cosa farne."),
	"the news: what to do and what comes after: " .. joined(feed()))
do
	local tt = mock.newTooltip()
	ns.MinimapButton.Tooltip(tt)
	saw(tt.lines)
	check(has(joined(tt.lines), "Per cominciare (3 di 4): Apri la casa d'aste") and has(joined(tt.lines), "Prima volta? Apri la casa d'aste: leggo tutti i prezzi in pochi secondi.")
		and has(joined(tt.lines), "Clic: Oggi") and has(joined(tt.lines), "Maiusc+clic: Per cominciare"), "the minimap button: the welcome's step and the news: " .. joined(tt.lines))
end

-- The welcome: at the first login, by itself, its four steps; the
-- character and its professions already ticked.
do
	local w = AzerothCapitalWelcome
	check(w and w:IsShown() and AzerothCapitalDB.guide and AzerothCapitalDB.guide.at, "the welcome card opens by itself at the first login")
	local rows = w.rows
	saw({ rows[1].lines[1]:GetText(), rows[2].lines[1]:GetText(), rows[2].lines[2]:GetText(), rows[3].lines[1]:GetText(), rows[4].lines[1]:GetText() })
	check(rows[1].done and has(rows[1].title:GetText(), "1. Personaggio riconosciuto") and rows[1].lines[1]:GetText() == "Liraen, livello 38 · EU · Normale · Alleanza",
		"1. the character, its level and its market: " .. tostring(rows[1].lines[1]:GetText()))
	check(rows[2].done and rows[2].lines[1]:GetText() == "Alchimia 62, Erbalismo 110" and has(rows[2].lines[2]:GetText(), "apri Alchimia una volta: ogni ricetta mostra quanto rende")
		and rows[2].open:IsShown() and rows[2].open:GetText() == "Apri Alchimia", "2. the professions, and Alchemy's window to open: " .. tostring(rows[2].lines[2]:GetText()))
	check(not rows[3].done and has(rows[3].lines[1]:GetText(), "per analizzare il tuo mercato") and not rows[4].done, "3. the auction house to open; 4. waiting")
	check(not has(joined({ rows[1].lines[1]:GetText(), rows[2].lines[1]:GetText(), rows[3].lines[1]:GetText(), rows[4].lines[1]:GetText() }), "github")
		and not w.link:IsShown(), "the free app is no step")
end

-- The first card: the welcome's four steps, ticked; no app.
do
	local card = S.Card()
	saw(card.after)
	check(card.first and card.title == "Per cominciare" and #card.after == 4 and has(card.after[1], ns.TICK .. " 1. Personaggio riconosciuto")
		and has(card.after[3], "3. Apri la casa d'aste") and not has(joined(card.after), "github") and not card.link,
		"the first card: the welcome's four steps, no app: " .. joined(card.after))
	-- The panels off: no card, the terminal on Today, its four steps.
	S.Show()
	local today = T.panes.today
	check(not AzerothCapitalNextStep and T.frame:IsShown() and T.tab == "today" and today.steps[4].text:IsShown() and has(today.steps[1].text:GetText(), "1. Personaggio riconosciuto")
		and has(today.stepsTitle:GetText(), "Per cominciare, quattro passi:"), "no card with the panels off: Today and the welcome's four steps")
	check(today.guideOpen:IsShown() and today.guideOpen:GetText() == "Apri Alchimia" and not today.guideButton:IsShown(), "Today's button: the first step that has one (Alchemy to open)")
	T.frame:Hide()
	-- The card is the panels': its first state has no app's link.
	AzerothCapitalDB.settings.panels = true
	S.Show()
	AzerothCapitalDB.settings.panels = nil
	local f = AzerothCapitalNextStep
	check(f:IsShown() and not f.link:IsShown(), "the Next step card's first state: no app's link")
	ns.CopyAppLink()
	local box = ns.Items.Box()
	check(box and box:IsShown() and box.edit:GetText() == "github.com/Natsume911/Azeroth-Capital/releases" and has(box.title:GetText(), "App desktop gratuita"), "it shows the link, selected, ready to copy")
	box:Hide()
	f:Hide()
end

-- /ac help: seven lines, the five commands to remember; the rest with /ac
-- help all, the app's commands tagged.
do
	mock.printed = {}
	ns.Command("help")
	local lines = chat()
	check(#lines == 7 and has(lines[7], "/ac help all") and has(lines[6], "/ac feedback — un problema o un'idea?") and has(joined(lines), "/ac price <oggetto> — prezzo dalla tua scansione"), "/ac help in seven lines, feedback and help all last: " .. joined(lines))
	check(not has(joined(lines), "/ac sync") and not has(joined(lines), "/ac shop"), "no command of the app's in the short list")
	ns.Command("help all")
	lines = chat()
	local all = joined(lines)
	check(#lines > 20 and has(all, "/ac sync — scambia i dati con l'app (salva e ricarica) (app)") and has(all, "/ac recipes") and has(all, "/ac notices — avvisi dell'app sulle tue aste (app)")
		and has(lines[1], "github.com/Natsume911/Azeroth-Capital"), "help all: every command, the app's tagged (app), its link once: " .. all)
	local tagged = 0
	for _, l in ipairs(lines) do if l:sub(-6) == " (app)" then tagged = tagged + 1 end end
	check(tagged == 5, "five commands need the app: sync, shop, recipes, notices, route: " .. tagged)
end

-- /ac status, notices, recipes, routes: said once with the link and what to
-- do in game instead.
do
	mock.printed = {}
	ns.Command("status")
	check(has(joined(chat()), "App: non collegata (facoltativa)"), "/ac status: the app is optional")
	ns.Command("notices")
	local l = chat()
	check(#l == 1 and has(l[1], "github.com/Natsume911/Azeroth-Capital") and has(l[1], "In gioco: alla casa d'aste, scheda Aste: un'etichetta rossa dice chi vende sotto di te."), "/ac notices: the link and the game's own way: " .. joined(l))
	ns.Command("recipes")
	l = chat()
	check(#l == 1 and has(l[1], "serve l'app desktop gratuita (facoltativa), github.com/Natsume911/Azeroth-Capital") and has(l[1], "In gioco: passa il mouse su una ricetta"), "/ac recipes: the link and the tooltip instead: " .. joined(l))
	ns.Command("route")
	l = chat()
	check(#l == 1 and has(l[1], "I percorsi di raccolta: serve l'app desktop gratuita"), "/ac route: the link once: " .. joined(l))
	ns.Command("shop")
	l = chat()
	check(#l == 1 and has(l[1], "github.com/Natsume911/Azeroth-Capital") and has(l[1], "In gioco: apri la tua professione"), "/ac shop with nothing to buy: where the plan comes from, and the path instead: " .. joined(l))
end

-- /ac feedback and /ac discord: the links to copy (the game opens none).
do
	ns.SetLanguage("it")
	check(ns.UrlValue("1.60.1") == "1.60.1" and ns.UrlValue("0.12.1&x=<b> y") == "0.12.1xby" and ns.UrlValue(string.rep("9", 40)) == string.rep("9", 24) and ns.UrlValue(nil) == "",
		"an address's value: letters, digits, dot, dash, underscore, 24 at most")
	local v = ns.UrlValue(ns.version)
	check(v ~= "" and ns.FeedbackURL() == "https://azerothcapital.com/it/feedback/?v=" .. v .. "&p=addon&c=1.60.1", "the feedback page in Italian, version and client: " .. ns.FeedbackURL())
	local build = GetBuildInfo
	GetBuildInfo = nil
	check(ns.FeedbackURL() == "https://azerothcapital.com/it/feedback/?v=" .. v .. "&p=addon", "no client version to read: left out: " .. ns.FeedbackURL())
	GetBuildInfo = function() error("broken") end
	check(ns.FeedbackURL() == "https://azerothcapital.com/it/feedback/?v=" .. v .. "&p=addon", "a broken one: left out, no error")
	GetBuildInfo = build
	ns.Command("feedback")
	local box = ns.Items.Box()
	check(box:IsShown() and box.edit:GetText() == ns.FeedbackURL() and box.edit2:IsShown() and box.edit2:GetText() == "https://discord.gg/Mbw7CKqhy",
		"/ac feedback: the page to copy, the Discord under it")
	check(has(box.title:GetText(), "Un problema o un'idea?") and has(box.title2:GetText(), "Discord") and has(box.hint:GetText(), "aprilo nel browser"), "its words: " .. box.hint:GetText())
	ns.Command("discord")
	check(box.edit:GetText() == "https://discord.gg/Mbw7CKqhy" and not box.edit2:IsShown() and has(box.title:GetText(), "Discord"), "/ac discord: the invite alone")
	ns.Items.Copy("Peacebloom")
	check(box.edit:GetText() == "Peacebloom" and not box.edit2:IsShown() and has(box.hint:GetText(), "poi Esc"), "a name to copy afterwards: one box, the usual line")
	ns.SetLanguage("en")
	ns.Command("bug")
	check(box.edit:GetText() == "https://azerothcapital.com/feedback/?v=" .. v .. "&p=addon&c=1.60.1" and has(box.hint:GetText(), "open it in your browser") and has(box.title:GetText(), "A problem or an idea?"),
		"in English (and /ac bug): " .. box.edit:GetText())
	mock.printed = {}
	ns.Command("help all")
	local all = joined(chat())
	check(has(all, "/ac feedback — a problem or an idea") and has(all, "/ac discord — the invite"), "/ac help all lists both")
	mock.printed = {}
	ns.Selftest()
	check(mock.printed[1] and has(mock.printed[1], "Problems? /ac feedback"), "the self-test's chat line says where to send a problem: " .. tostring(mock.printed[1]))
	if AzerothCapitalSelftestWindow then AzerothCapitalSelftestWindow:Hide() end
	box:Hide()
	ns.SetLanguage("it")
end

-- Sync without the app: no reload; the link to copy; a second press (the
-- app just installed) reloads.
do
	mock.reloads, mock.printed = 0, {}
	ns.Command("")
	check(T.frame:IsShown() and T.frame.sync:GetText() == "App desktop gratuita", "the terminal's button: the free app, not a sync: " .. tostring(T.frame.sync:GetText()))
	check(has(T.frame.footer:GetText(), "Ancora nessun prezzo: apri la casa d'aste, li leggo in pochi secondi") and has(T.frame.footer:GetText(), "github.com/Natsume911/Azeroth-Capital"), "the footer: how to get prices, and the app's link: " .. T.frame.footer:GetText())
	check(select(2, T.Footer():gsub("github", "")) == 1, "the link said once")
	T.frame.sync:Click()
	local l = chat()
	check(mock.reloads == 0 and #l == 1 and has(l[1], "github.com/Natsume911/Azeroth-Capital/releases") and has(l[1], "Premi di nuovo"), "the first press: no reload, the link and what a second press does: " .. joined(l))
	check(ns.Items.Box():IsShown() and ns.Items.Box().edit:GetText() == "github.com/Natsume911/Azeroth-Capital/releases", "the link in the copy box")
	check(T.frame.sync:GetText() == "Ricarica: app installata", "the button now reloads, for an app just installed: " .. tostring(T.frame.sync:GetText()))
	T.frame.sync:Click()
	check(mock.reloads == 1 and S.SyncPending(), "the second press reloads")
	AzerothCapitalDB.sync, S.syncAsked = nil, nil
	ns.Items.Box():Hide()
	-- Section titles keep their accents in capitals.
	T.Select("market")
	check(T.panes.market.best.title:GetText() == "PIÙ SCAMBIATI (ORO AL GIORNO)" and T.panes.market.movers.title:GetText() == "SI MUOVONO DI PIÙ (24 H)", "capitals keep the accents: " .. T.panes.market.best.title:GetText())
	T.Select("sell")
	local notices = T.panes.sell.notices
	check(notices.title:GetText() == "LE TUE ASTE" and has(notices.rows[1].left:GetText(), "scheda Aste: un'etichetta rossa dice chi vende sotto di te"), "no app: the Auctions tab instead of the app's notices")
	T.Select("today")
	T.frame:Hide()
	chat()
end

-- ------------------------------------------------------------ the first scan
local ah, prof = mock.installBlizzardFrames()
ah:Show()
mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
mock.printed, mock.onScreen = {}, {}
mock.fire("AUCTION_HOUSE_SHOW")
local l = chat()
-- In the middle of the screen and in the news, not in the busy chat.
check(#l == 0 and has(mock.onScreen[1], "Leggo i prezzi della casa d'aste (pochi secondi, tieni aperta la finestra)…") and has(feed()[1], "Leggo i prezzi"),
	"the first scan says it starts, the panel being off: " .. joined(mock.onScreen))
local before = #ns.News.Items()
mock.fire("REPLICATE_ITEM_LIST_UPDATE")
l = chat()
check(#l == 0 and has(feed()[1], "Prezzi letti: 18 oggetti. Passa il mouse su un oggetto: il tooltip dice cosa farne. Poi apri la tua professione: ogni ricetta mostra quanto rende.")
	and #ns.News.Items() == before and mock.onScreen[2] == "Prezzi letti: passa il mouse su un oggetto", "and when it is done, with what to do next, in the same item: " .. joined(feed()))
-- The welcome after the first scan: the prices read, and the first
-- opportunity in one line, with how much and how sure, and its button.
do
	local w = AzerothCapitalWelcome
	local r3, r4 = w.rows[3], w.rows[4]
	local lines = { r3.lines[1]:GetText(), r4.lines[1]:GetText(), r4.lines[2]:GetText(), r4.lines[3]:GetText(), r4.button:GetText(), w.after:GetText(), w.app:GetText() }
	saw(lines)
	check(w:IsShown() and r3.done and has(lines[1], "prezzi letti (scansione di adesso): passa il mouse su un oggetto, il tooltip dice cosa farne"), "3. ticked, the prices read: " .. tostring(lines[1]))
	-- Alchemy is not read: its herbs, vials and recipes are not offered;
	-- the sword is, and one scan cannot say how fast it sells.
	check(r4.done and has(lines[2], "Metti all'asta 1× Spadino del Predone") and has(lines[3], "Circa ") and has(lines[3], " in ~1 min · incerto")
		and has(lines[4], "dalle tue borse, a 80s l'uno · vendite al giorno non note"), "4. the first opportunity, what it earns and how sure: " .. joined({ lines[2], lines[3], lines[4] }))
	check(r4.button:IsShown() and lines[5] == "Mettilo nella finestra di vendita", "its button at the auction house: the sell window")
	check(AzerothCapitalDB.guide.done and not ns.Welcome.Active(), "an opportunity shown: the welcome is over for the account")
	-- Then, and only then, Today and the free app.
	check(w.after:IsShown() and has(lines[6], "il pulsante della minimappa apre Oggi") and w.today:IsShown() and w.app:IsShown() and has(lines[7], "app desktop gratuita (facoltativa)")
		and w.link:IsShown(), "after the first opportunity: Today, then the free app")
	-- The button: the sword in the game's sell window; posting is the game's button.
	r4.button:Click()
	local loc = rawget(ah.ItemSellFrame, "location") or rawget(ah.CommoditiesSellFrame, "location")
	local info = loc and C_Container.GetContainerItemInfo(loc.bag, loc.slot)
	check(info and info.itemID == 15210 and AzerothCapitalDB.guide.acted and #mock.violations == 0, "the button put the sword in the sell window, nothing posted: " .. tostring(info and info.itemID))
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	-- Closed: nothing comes back by itself.
	w:Hide()
	check(not AzerothCapitalDB.guide.closed, "closed once over: nothing to note")
	local tt = mock.newTooltip()
	ns.MinimapButton.Tooltip(tt)
	check(not has(joined(tt.lines), "Per cominciare ("), "the minimap's tooltip: the next step again, not the welcome: " .. joined(tt.lines))
end
ah:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")
-- A later scan is silent.
mock.now = mock.now + 31 * 60
ah:Show()
mock.fire("AUCTION_HOUSE_SHOW")
local news = #ns.News.session
mock.fire("REPLICATE_ITEM_LIST_UPDATE")
check(#chat() == 0 and ns.Scan.Last().at == mock.now and #ns.News.session == news, "a later scan says nothing, not even in the news")
ah:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")
-- With the Auction panel on screen, it shows the progress itself.
do
	local scan = AzerothCapitalDB.scan
	AzerothCapitalDB.scan = nil
	ns.AuctionUI.frame = ns.AuctionUI.frame or ns.AuctionUI.Build()
	ns.AuctionUI.frame:Show()
	mock.now = mock.now + 31 * 60
	ns.Scan.atAuctionHouse = true
	ns.Scan.Start()
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(#chat() == 0, "with the Auction panel shown, no chat lines")
	ns.AuctionUI.frame:Hide()
	ns.Scan.atAuctionHouse = false
	AzerothCapitalDB.scan = AzerothCapitalDB.scan or scan
end
check(ns.Scan.AgeText() == "scansione di adesso", "a scan of just now: " .. tostring(ns.Scan.AgeText()))

-- A piece of gear, for a character who cannot disenchant: one verdict, the
-- disenchant figure only under Shift.
do
	local t = tooltip(15210)
	local line = lineWith(t, "netti")
	check(line and line:find("Mettilo all'asta | Asta ~", 1, true) == 1 and has(line, "mercante 9s") and not lineWith(t, "isincant") and not lineWith(t, "Vendi a"),
		"the gear: one verdict, the auction's net beside the merchant: " .. joined(t.lines))
	check(t.lines[1] == line and #t.lines == 1, "the verdict is the first line, no title above it, and the only one: a scan of just now needs no word: " .. joined(t.lines))
	t = shifted(15210)
	check(lineWith(t, "Un incantatore ne ricaverebbe ~") ~= nil and has(t.lines[#t.lines], "Dati: la tua scansione di adesso"), "under Shift: what an enchanter would get, and the scan of just now on the last line: " .. joined(t.lines))
end

-- ------------------------------------------- the profession window: the path
prof:Show()
mock.fire("ADDON_LOADED", "Blizzard_Professions")
mock.fire("TRADE_SKILL_SHOW")
chat()
prof:Hide()
mock.fire("TRADE_SKILL_CLOSE")
local path = ns.Leveling.Path("Alchimia")
check(path and path.own, "the addon's own path to 300, without the app")

-- What the path needs is kept, its recipe learned; never offered for sale.
do
	local need = N.Needed()
	check(need[785] and need[785].kind == "path" and need[785].prof == "Alchimia" and need[785].n > 0, "Regalmagia goes into the path: " .. tostring(need[785] and need[785].n))
	check(need[2555] and need[2555].kind == "learn" and need[2555].from == 90, "the recipe the path learns, from 90: " .. tostring(need[2555] and need[2555].from))
	local t = tooltip(785)
	check(t.lines[1]:find(string.format("Tienilo: serve per salire di Alchimia (%d)", need[785].n), 1, true) == 1, "the tooltip: keep it, the path needs it: " .. joined(t.lines))
	t = tooltip(2555)
	check(t.lines[1]:find("Imparala: il percorso di Alchimia la usa da 90", 1, true) == 1, "the recipe's tooltip: learn it, from when: " .. joined(t.lines))
	-- A material of the path you do not hold: what the path uses, nothing to keep.
	t = tooltip(2452)
	check(need[2452] and t.lines[1]:find(string.format("Serve per salire di Alchimia (%d)", need[2452].n), 1, true) == 1, "a material not held: the path uses it: " .. joined(t.lines))
	-- A recipe of the profession not known and not on the path: never sold.
	check(N.Needs(2556) and N.Needs(2556).kind == "recipe" and N.Needs(2556).prof == "Alchimia", "an unknown recipe of your profession")
	t = tooltip(2556)
	check(not has(t.lines[1], "Vendi") and not has(t.lines[1], "Al mercante"), "and its tooltip does not say to sell it: " .. t.lines[1])
	-- The lists of what to sell leave them out: the terminal, the posts, the corners.
	local sold = {}
	for _, s in ipairs(T.LocalStock()) do sold[s.i] = true end
	check(not sold[785] and not sold[765] and not sold[3371] and not sold[2450] and not sold[2555] and not sold[2556], "the terminal's stock: none of them")
	check(sold[2447] and sold[15210], "what the path does not use is still sold")
	local posts = {}
	for _, e in ipairs((Q.PostList())) do posts[e.i] = true end
	check(not posts[785] and not posts[2555] and not posts[2556] and posts[2447], "the posts: none of them")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	A.PaintBags()
	local marked = {}
	for _, f in ipairs(mock.bagFrames) do
		for _, b in ipairs(f.buttons) do
			local c = A.Added(b).corner
			local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
			if c and c:IsShown() and info then marked[info.itemID] = true end
		end
	end
	check(marked[2447] and not marked[785] and not marked[2555] and not marked[3371], "the gold corners: not on them")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- The day's words: items, not products.
	local words = { S.StepWords(S.Today()) }
	check(has(words[3], "vendi 2 oggetti"), "what to sell, in items: " .. tostring(words[3]))
end

-- ------------------------------------------------- the auction house again
mock.now = mock.now + 20 * 3600
mock.printed = {}
mock.fire("PLAYER_LOGIN")
l = chat()
check(#l == 1 and has(l[1], "novità — clic sul pulsante della minimappa") and has(feed()[1], "Oggi compra") and not has(feed()[1], "circa"), "the login: the steps in the news, the chat says where: " .. joined(l) .. " / " .. tostring(feed()[1]))
ah:Show()
mock.fire("AUCTION_HOUSE_SHOW")
mock.fire("REPLICATE_ITEM_LIST_UPDATE")
chat()
A.RefreshChips()
do
	local first = A.bar.chips[1] and A.bar.chips[1].text:GetText()
	saw({ first })
	check(has(first, " max ") and has(first, "|cffd9b866•|r") and has(A.ChipText(A.shown[1]), "|cffd9b866per salire|r") and not has(first, "≤"), "the strip: each line with its most to pay and what it is for: " .. tostring(first))
	-- The buy page under the game's price.
	local e = A.shown[1]
	ah:SelectBrowseResult({ itemKey = { itemID = e.i } })
	local d = ah.CommoditiesBuyFrame.BuyDisplay
	A.UpdateCeiling(1)
	local ceiling = A.Added(d).ceiling
	saw({ ceiling and ceiling:GetText() })
	check(ceiling and has(ceiling:GetText(), "Prezzo massimo ") and has(ceiling:GetText(), "per salire"), "the buy page: the most to pay and what for: " .. tostring(ceiling and ceiling:GetText()))
	-- The Auction panel's rows say it too.
	ns.AuctionUI.Show(true)
	ns.AuctionUI.Open("buy")
	local row = ns.AuctionUI.frame.rows[1]
	saw({ row.left:GetText(), row.right:GetText() })
	check(has(row.left:GetText(), "per salire") and has(row.right:GetText(), "max "), "the panel's row: " .. tostring(row.left:GetText()) .. " | " .. tostring(row.right:GetText()))
	ns.AuctionUI.frame:Hide()
	-- The tags and their colours.
	check(A.PurposeTag({ kind = "deal" }) == "|cff6fb8ffoccasione|r" and A.PurposeTag({ kind = "carry" }) == "|cffc79bfftra case|r" and A.PurposeTag({ kind = "shop", set = true }) == "|cff66db80per guadagnare|r",
		"bargain, between houses, the plan")
end
-- An auction of yours undercut: who sells below you, in the game's words.
do
	mock.owned = { { auctionID = 9, itemKey = { itemID = 2447 }, quantity = 20, buyoutAmount = 25, status = 0, timeLeftSeconds = 43200 } }
	ah.AuctionsFrame:Show()
	local box = ah.AuctionsFrame.AllAuctionsList.ScrollBox
	box:SetRows({ 1 }, function(frame, data) frame.rowData = mock.owned[data] end)
	A.PaintAuctions()
	local label = A.Added(box.rows[1].frame).label
	check(label and label:GetText() == "sotto: 18c", "the undercut label: " .. tostring(label and label:GetText()))
	mock.owned = {}
end
ah:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")

-- /ac price: the item's name and where the price comes from.
mock.printed = {}
ns.Command("price 2447")
l = chat()
check(#l == 1 and has(l[1], "Pacifiore: minimo 18c") and has(l[1], "(dalla tua scansione di") and not has(l[1], "#2447"), "/ac price: " .. joined(l))
ns.Command("price Pacifiore")
check(has(chat()[1], "Pacifiore: minimo 18c"), "by name too")

-- ------------------------------------------------------------- in English
ns.SetLanguage("en")
do
	local need = N.Needed()
	local t = tooltip(785)
	check(t.lines[1]:find(string.format("Keep it: your Alchimia path uses it (%d)", need[785].n), 1, true) == 1, "in English, keep it: " .. t.lines[1])
	t = tooltip(2555)
	check(t.lines[1]:find("Learn it: your Alchimia path uses it from 90", 1, true) == 1, "in English, learn it: " .. t.lines[1])
	t = shifted(15210)
	check(lineWith(t, "Put it up for auction | Auction ~") and lineWith(t, "An enchanter would get ~"), "in English, the gear: " .. joined(t.lines))
	check(ns.Signed(0) == "even" and S.UndercutWords(2) == "2 auctions of yours are undercut", "even; undercut")
	mock.printed = {}
	ns.Command("help")
	l = chat()
	check(#l == 7 and has(l[4], "/ac price <item> — price from your scan") and has(l[6], "/ac feedback — a problem or an idea?"), "/ac help in English: " .. joined(l))
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil
	local card = S.Card()
	check(card.first and has(card.after[1], "1. Character detected") and has(card.after[2], "2. Professions detected") and has(card.after[3], "3. Open the auction house")
		and has(card.after[4], "4. Your first opportunity"), "the first card in English: " .. joined(card.after))
	check(S.LoginLine() == "first time? Open the auction house: I read all its prices in a few seconds. Then every item's tooltip tells you what to do with it.", "the first login in English")
end
ns.SetLanguage("it")
check(ns.Signed(0) == "pari" and ns.Upper("più già") == "PIÙ GIÀ", "pari; capitals with accents")

-- ------------------------------------------- the game's own words and glyphs
do
	local bad = {}
	for _, s in ipairs(seen) do
		for _, g in ipairs({ "≤", "−", "✓", "▲", "→", "superat", "tetto", "set completo", " craft", "Maiusc +", "0 min fa", "+0c", "Crealo" }) do
			-- (/ac craft is the command's name.)
			if has(s, g) and not has(s, "/ac craft") then bad[#bad + 1] = g .. " in: " .. s end
		end
	end
	check(#bad == 0, "no glyph the game's fonts lack, no word the Italian client uses otherwise: " .. joined(bad))
	check(#seen > 60, "and enough was read to say so: " .. #seen)
end

io.write(string.format("first run tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
