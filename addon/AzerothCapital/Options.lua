-- Azeroth Capital — the options page, in three tabs. The first holds the
-- choices a player makes once (one line each, the rest on hover); the
-- second a switch for each of the game's windows the addon works in, the
-- next-step bar and the other addons it works beside; every other switch,
-- one by one, waits under Advanced, so the first page stays short enough
-- to read. It opens from the game's own options (Esc → Options → AddOns →
-- Azeroth Capital), from the terminal's Options button and with /ac
-- options. A switch here and its command, where it has one, are the same
-- thing: the command flips this switch and answers in the page's own words.

local _, ns = ...
local O = { boxes = {}, rows = {}, page = "main" }
ns.Options = O

local function settings() return ns.db and ns.db.settings or {} end
local function tr(pair) return ns.T(pair[1], pair[2]) end
-- What a key read as "on unless false" stores: nil on, false off.
local function unlessOff(on)
	if on then return nil end
	return false
end

-- An errand that failed on this client waits for its button until its
-- option is set again: any change of the option lets it try by itself.
local function retryErrand(kind)
	local r = ns.db and ns.db.auto and ns.db.auto[kind]
	if type(r) == "table" then r.off = nil end
end

-- Each switch: `state` reads it the way its feature reads it, `set` writes
-- it the way its command always wrote it (so a saved setting keeps its
-- meaning). `keys`: the saved settings behind it, which a main switch puts
-- back as they were. `mute`: how to silence it for every character, where
-- `set(false)` would leave it automatic. `line` is the short line under its
-- name (one line), `help` what shows on hover.
O.ITEMS = {
	-- ------------------------------------------------- the first page
	{ key = "tooltip", cmd = "tooltip", label = { "Cosa fare nei tooltip", "What to do in tooltips" },
		line = { "Sotto ogni oggetto: cosa farne, il prezzo e le vendite al giorno.", "Under every item: what to do with it, its price and sales a day." },
		help = { "Sotto ogni oggetto: cosa farne, il prezzo e le vendite al giorno. Con Maiusc: evento, riferimenti, punti.", "Under every item: what to do with it, its price and sales a day. With Shift: event, references, points." },
		state = function() return settings().tooltip == true end,
		set = function(on) ns.db.settings.tooltip = on and true or false end },
	{ key = "autoscan", cmd = "autoscan", label = { "Scansione quando apri l'asta", "Scan when the auction house opens" },
		line = { "Legge tutti i prezzi se l'ultima scansione ha più di mezz'ora.", "Reads every price when the last scan is over half an hour old." },
		help = { "Quando apri la casa d'aste legge da sola tutti i prezzi della casa, se l'ultima scansione ha più di mezz'ora. Spenta, la scansione si fa a mano: scheda Mercato o /ac scan.",
			"When you open the auction house, reads every price of the house by itself, if the last scan is over half an hour old. Off, you scan by hand: the Market tab or /ac scan." },
		state = function() return settings().autoScan ~= false end,
		set = function(on) ns.db.settings.autoScan = on and true or false end },
	{ key = "guard", cmd = "guard", label = { "Prezzo giusto quando vendi", "Price check when you sell" },
		line = { "Scrive il prezzo giusto quando metti all'asta e dice perché.", "Writes the right price when you post an auction, and says why." },
		help = { "Scrive il prezzo giusto nella vendita della casa d'aste e dice perché; avvisa se copia un'esca o è sotto il tuo costo.", "Writes the right price in the auction house's sell window and says why; warns if it copies bait or is under your cost." },
		state = function() return ns.Guard ~= nil and ns.Guard.Enabled() end,
		set = function(on)
			-- The guard's own switch also redraws the price it is showing.
			if ns.Guard then
				if ns.Guard.Enabled() ~= on then ns.Guard.Toggle() end
			else
				ns.db.settings.guard = on and true or false
			end
		end },
	{ key = "errands", members = { "autoMail", "autoBank" }, label = { "Posta e banca da sole", "Errands by themselves (mail and bank)" },
		line = { "Ritira la posta delle aste e prende dalla banca ciò che serve.", "Collects the auction mail and takes what you need from the bank." },
		help = { "Alla cassetta: oro, acquisti e aste tornate, da sola; le lettere dei giocatori restano. In banca: i reagenti di quello che stai creando e, col piano dell'app desktop, i suoi e quello che è da vendere ora. Dal mercante non compra mai da sola: ogni acquisto resta un tuo clic. In Avanzate, una per una.",
			"At the mailbox: gold, purchases and returned auctions, by itself; players' letters stay. At the bank: the reagents of what you are crafting and, with the desktop app's plan, its own and what is to be sold now. At a merchant it never buys by itself: every purchase stays your click. Under Advanced, one by one." } },
	{ key = "sounds", members = { "sound", "vendorSound", "enchSound" }, label = { "Suoni", "Sounds" },
		line = { "Tutti i suoni: avvisi, sotto il prezzo del mercante, incantamenti.", "Every sound of the addon: alerts, under merchant price, enchanting." },
		help = { "Spento, l'addon non fa nessun suono, con ogni personaggio: né gli avvisi delle aste, né quelli sotto il prezzo del mercante, né le richieste di incantamento. Riacceso, ogni suono torna com'era. In Avanzate, uno per uno.",
			"Off, the addon makes no sound at all, on every character: not the auction alerts, those under merchant price or the enchanting requests. On again, each sound comes back as it was. Under Advanced, one by one." } },
	{ key = "enchOpen", label = { "Richieste di incantamento", "Enchanting requests" },
		line = { "Se in chat chiedono un tuo incantamento, apre la risposta pronta.", "When chat asks for an enchant you can do, opens a reply ready." },
		help = { "Quando in chat qualcuno chiede un incantamento che sai fare, si apre il pannello con la risposta pronta (mai in combattimento). Di base acceso se hai Incantamento. In Avanzate: l'avviso a schermo e il suono.",
			"When someone in chat asks for an enchant you can do, the panel opens with a reply ready (never in combat). On by default if you have Enchanting. Under Advanced: the on-screen alert and the sound." },
		state = function() return ns.Services ~= nil and ns.Services.AutoOpen() end,
		set = function(on) if ns.Services then ns.Services.SetAutoOpen(on) end end },
	{ key = "mapPoints", members = { "pins", "nodes" }, label = { "Punti sulla mappa", "Map points" },
		line = { "Nodi di raccolta, percorsi e luoghi sulla mappa del mondo.", "Gathering nodes, routes and places on the world map." },
		help = { "Segna le erbe e le vene che raccogli e mostra sulla mappa del gioco nodi, percorsi di raccolta e luoghi. In Avanzate: i punti e la registrazione dei nodi, uno per uno.",
			"Notes the herbs and veins you gather and shows nodes, gathering routes and places on the game's map. Under Advanced: the points and the node recording, one by one." } },
	-- The look of the addon's windows (Theme.lua): Obsidian, or Classic.
	{ key = "classic", cmd = "theme", label = { "Stile classico", "Classic style" },
		line = { "Le cornici del gioco al posto del nero e oro di Obsidian.", "The game's own frames instead of Obsidian's black and gold." },
		help = { "La finestra di Azeroth Capital e la barra del prossimo passo con le cornici e i colori delle finestre del gioco. Spento: Obsidian, scuro e oro come l'app. Cambia subito, senza ricaricare.",
			"The Azeroth Capital window and the next-step bar with the frames and colours of the game's own windows. Off: Obsidian, dark and gold like the app. It changes at once, no reload." },
		state = function() return ns.Theme ~= nil and ns.Theme.Name() == "classic" end,
		set = function(on)
			if ns.Theme then ns.Theme.Set(on and "classic" or "obsidian") else ns.db.settings.theme = on and "classic" or nil end
		end },
	-- Read by the login's news line: nil = on, false = off.
	{ key = "newsLine", label = { "Riga di notizie all'accesso", "News line at login" },
		line = { "Quando entri in gioco, una riga in chat con le novità per te.", "When you log in, one chat line with what is new for you." },
		help = { "All'accesso, una sola riga in chat con le novità che ti riguardano. Spenta, quella riga non c'è.", "At login, one chat line with the news that concerns you. Off, that line is left out." },
		state = function() return settings().newsLine ~= false end,
		set = function(on) ns.db.settings.newsLine = unlessOff(on) end },

	-- ------------------------------------------- in the game's windows
	-- The next-step bar (Hud.lua): three ways, its button moves to the next.
	{ key = "hud", cmd = "hud", label = { "Barra del prossimo passo", "Next-step bar" },
		line = { "Quando serve: nella finestra dove il passo si fa subito.", "When needed: in the window where the step can be done at once." },
		help = { "Il prossimo passo con il suo pulsante, in una piccola barra che puoi spostare. Un clic qui passa da «Quando serve» (compare nella finestra del gioco dove quel passo si fa subito) a «Sempre» a «Solo quello che segui». Quello che segui si vede in tutti e tre i casi; in combattimento e nelle istanze la barra si nasconde.",
			"The next step with its button, in a small bar you can move. A click here goes from \"When needed\" (it shows in the game window where that step can be done at once) to \"Always\" to \"Only what you follow\". What you follow shows in all three; in combat and in instances the bar hides." },
		state = function() return ns.Hud ~= nil and ns.Hud.On() end,
		set = function(on) if ns.Hud then ns.Hud.SetOn(on) end end,
		text = function()
			local mode = ns.Hud and ns.Hud.Mode() or "needed"
			if mode == "always" then return ns.T("Sempre", "Always") end
			if mode == "followed" then return ns.T("Solo quello che segui", "Only what you follow") end
			return ns.T("Quando serve", "When needed")
		end,
		cycle = function()
			local U = ns.Hud
			if U then U.SetMode(({ needed = "always", always = "followed", followed = "needed" })[U.Mode()]) end
		end },
	-- The list at the auction house (Basket.lua): its × turns this off.
	{ key = "basket", label = { "La tua spesa si apre da sola", "Your shopping opens by itself" },
		line = { "Alla casa d'aste, quando c'è qualcosa da comprare.", "At the auction house, when there is something to buy." },
		help = { "La lista di quello che ti serve si apre accanto alla casa d'aste quando c'è qualcosa da comprare. Chiusa con la × prima di comprare, non si apre più da sola e questo interruttore si spegne: la riapri dal suo pulsante sopra la ricerca, o da qui.",
			"The list of what you need opens beside the auction house when there is something to buy. Closed with its × before buying, it no longer opens by itself and this switch goes off: its button over the search opens it again, or this one." },
		hidden = function() return ns.Auctionator ~= nil and ns.Auctionator.BuyPlan() end,
		state = function() return settings().basket ~= false end,
		set = function(on) ns.db.settings.basket = unlessOff(on) end },

	-- The other addons (Coexist.lua): a row only for one that is there.
	{ key = "auctionatorBuy", label = { "Compra con la lista di Auctionator", "Buy with Auctionator's list" },
		line = { "Il piano si compra dalla sua lista.", "The plan is bought from its list." },
		help = { "Il prossimo passo dice di comprare il piano con la lista di Auctionator «Azeroth Capital · Spesa»; la lista sopra la ricerca del gioco resta intera.", "The next step says to buy the plan with Auctionator's list “Azeroth Capital · Shopping”; the list over the game's search stays whole." },
		hidden = function() return not (ns.Auctionator and ns.Auctionator.Present()) end,
		state = function() return settings().auctionatorBuy == true end,
		set = function(on) ns.db.settings.auctionatorBuy = on or nil end },
	{ key = "auctionatorLists", label = { "Liste della spesa in Auctionator", "Shopping lists in Auctionator" },
		line = { "Scritte quando chiudi la casa d'aste.", "Written when you close the auction house." },
		help = { "Mette fra le liste di Auctionator quello che c'è da comprare, con quantità e prezzo massimo: «Azeroth Capital · Spesa» e «Azeroth Capital · Occasioni», aggiornate ogni volta che chiudi la casa d'aste. Spento, le toglie.",
			"Puts what there is to buy among Auctionator's lists, with quantity and most to pay: “Azeroth Capital · Shopping” and “Azeroth Capital · Bargains”, updated each time you close the auction house. Off, they go." },
		hidden = function() return not (ns.Auctionator and ns.Auctionator.Present()) end,
		state = function() return settings().auctionatorLists ~= false end,
		set = function(on)
			ns.db.settings.auctionatorLists = unlessOff(on)
			if ns.Auctionator then ns.Auctionator.Update() end
		end },
	{ key = "ownNodes", label = { "Anche i nostri nodi sulla mappa", "Our nodes on the map too" },
		line = { "Spento, li mostra solo GatherMate2.", "Off, only GatherMate2 shows them." },
		help = { "GatherMate2 mostra già sulla mappa le erbe e le vene che raccogli: accanto a lui i nostri punti di raccolta non si vedono, per non averli due volte. Percorsi e luoghi restano.",
			"GatherMate2 already shows on the map the herbs and veins you gather: beside it our gathering points are left out, not to have them twice. Routes and places stay." },
		hidden = function() return not (ns.Coexist and ns.Coexist.Loaded("GatherMate2")) end,
		state = function() return settings().ownNodes == true end,
		set = function(on)
			ns.db.settings.ownNodes = on or nil
			if ns.MapPins then ns.MapPins.Refresh() end
		end },
	{ key = "tomtom", label = { "Strade con TomTom", "Ways through TomTom" },
		line = { "Spento, usa il segnalino della mappa.", "Off, it uses the map's own pin." },
		help = { "Dove c'è un posto da raggiungere, la freccia di TomTom ti porta lì. Spento, l'addon mette il segnalino della mappa del gioco.", "Where there is a place to reach, TomTom's arrow takes you there. Off, the addon sets the pin of the game's own map." },
		hidden = function() return not (ns.Coexist and ns.Coexist.Loaded("TomTom")) end,
		state = function() return settings().tomtom ~= false end,
		set = function(on) ns.db.settings.tomtom = unlessOff(on) end },

	-- ------------------------------------------------------- Advanced
	{ key = "minimap", cmd = "minimap", label = { "Pulsante sulla minimappa", "Minimap button" },
		line = { "Clic: Oggi; clic destro: la finestra.", "Click: Today; right click: the window." },
		help = { "Il tooltip dice il piano di oggi. Clic: la pagina Oggi, col prossimo passo in cima. Clic destro: apre o chiude la finestra di Azeroth Capital.", "Its tooltip says today's plan. Click: the Today page, the next step at its top. Right click: opens or closes the Azeroth Capital window." },
		state = function() return settings().minimap ~= false end,
		set = function(on)
			if ns.MinimapButton then
				if (settings().minimap ~= false) ~= on then ns.MinimapButton.Toggle() end
			else
				ns.db.settings.minimap = on and true or false
			end
		end },
	-- The key that posts (PostKey.lua): off until the player turns it on.
	{ key = "postKey", label = { "Un tasto per mettere in vendita", "A key to post" },
		line = { "La barra spaziatrice, dove metti in vendita.", "The space bar, in the sell window." },
		help = { "Con la finestra di vendita del gioco aperta, la barra spaziatrice preme il suo pulsante: una pressione, una messa in vendita, poi entra il prossimo oggetto. Se il prezzo è dubbio ti chiede di premere di nuovo; se è sbagliato non vende. Altrove la barra resta il salto. Per un altro tasto: Opzioni del gioco › Tasti rapidi › AddOn. Spento di base.",
			"With the game's sell window open, the space bar presses its button: one press, one post, then the next item goes in. If the price is in doubt it asks you to press again; if it is wrong it does not post. Elsewhere the space bar still jumps. For another key: the game's Options › Keybindings › AddOns. Off by default." },
		state = function() return settings().postKey == true end,
		set = function(on) if not ns.Waits("PostKey") then ns.PostKey.Set(on) end end },
	{ key = "autoMail", label = { "Ritira la posta delle aste", "Collect the auction mail" },
		line = { "Oro, acquisti e aste tornate, alla cassetta.", "Gold, purchases and returned auctions." },
		help = { "Alla cassetta: oro, acquisti e aste tornate, da sola. Le lettere dei giocatori restano.", "At the mailbox: gold, purchases and returned auctions, by itself. Players' letters stay." },
		keys = { "autoMail" }, after = function() retryErrand("mail") end,
		state = function() return settings().autoMail ~= false end,
		set = function(on) ns.db.settings.autoMail = unlessOff(on) retryErrand("mail") end },
	{ key = "autoBank", label = { "Prendi dalla banca", "Take from the bank" },
		line = { "I reagenti di quello che stai creando.", "The reagents of what you are crafting." },
		help = { "In banca, da solo: i reagenti di quello che stai creando. Col piano dell'app desktop, anche i suoi e quello che è da vendere ora.",
			"At the bank, by itself: the reagents of what you are crafting. With the desktop app's plan, its own too and what is to be sold now." },
		keys = { "autoBank" }, after = function() retryErrand("bank") end,
		state = function() return settings().autoBank ~= false end,
		set = function(on) ns.db.settings.autoBank = unlessOff(on) retryErrand("bank") end },
	{ key = "pins", cmd = "pins", label = { "Punti sulla mappa del mondo", "Points on the world map" },
		line = { "Percorsi, nodi e luoghi sulla mappa.", "Routes, nodes and places on the map." },
		help = { "Percorsi di raccolta, nodi e luoghi sulla mappa del gioco.", "Gathering routes, nodes and places on the game's map." },
		keys = { "mapPins" }, after = function() if ns.MapPins and ns.MapPins.Refresh then ns.MapPins.Refresh() end end,
		state = function() return settings().mapPins ~= false end,
		set = function(on)
			-- The map's own switch also redraws the points.
			if ns.MapPins then
				if ns.MapPins.Enabled() ~= on then ns.MapPins.Toggle() end
			else
				ns.db.settings.mapPins = on and true or false
			end
		end },
	{ key = "nodes", cmd = "nodes", label = { "Registra i nodi di raccolta", "Record gathering nodes" },
		line = { "Segna le erbe e le vene che raccogli.", "Notes the herbs and veins you gather." },
		help = { "Segna erbe e vene che raccogli: punti sulla mappa e, con l'app, percorsi di raccolta.", "Notes the herbs and veins you gather: points on the map and, with the app, gathering routes." },
		keys = { "autoNodes" },
		state = function() return settings().autoNodes ~= false end,
		set = function(on) ns.db.settings.autoNodes = on and true or false end },
	{ key = "sound", cmd = "sound", label = { "Suono degli avvisi", "Alert sound" },
		line = { "Chi vende sotto di te, un prezzo sbagliato.", "Undercut auctions, a price gone wrong." },
		help = { "Un suono con gli avvisi che ti fanno perdere oro se non li vedi: chi vende sotto le tue aste (anche all'accesso), un prezzo sbagliato messo da un'altra finestra, una creazione in perdita, un oggetto di valore venduto a un mercante. Anche quando torna in linea l'artigiano che aspetti.",
			"A sound with the alerts that cost you gold if you miss them: who sells under your auctions (at login too), a wrong price posted from another window, a craft at a loss, something valuable sold to a merchant. Also when the crafter you wait for is back online." },
		keys = { "alertSound" },
		state = function() return settings().alertSound ~= false end,
		set = function(on) ns.db.settings.alertSound = on and true or false end },
	-- Read by Auctions.lua (A.Say): nil = on, false = off.
	{ key = "saleLine", label = { "Avviso quando vendi", "Line when an auction sells" },
		line = { "Una riga quando una tua asta è venduta.", "A line when one of your auctions sells." },
		help = { "Quando una tua asta è venduta, ovunque tu sia: una riga a schermo e nelle notizie con l'oggetto, l'oro tolto il taglio e quanto ti aspetta alla cassetta. Le vendite che arrivano insieme fanno una riga sola; in combattimento aspetta la fine.",
			"When one of your auctions sells, wherever you are: a line on screen and in the news with the item, the gold after the cut and what waits at the mailbox. Sales that arrive together make one line; in combat it waits for the end." },
		state = function() return settings().saleLine ~= false end,
		set = function(on) ns.db.settings.saleLine = unlessOff(on) end },
	{ key = "vendorAlerts", cmd = "vendor alerts", label = { "Avvisi sotto il prezzo del mercante", "Under merchant price: alerts" },
		line = { "Inserzioni sotto il prezzo del mercante.", "Listings under the merchant's price." },
		help = { "Dopo una scansione, una riga e un avviso in alto per le inserzioni nuove sotto il prezzo del mercante (soglie in Compravendita, su quella pagina).",
			"After a scan, a line and a notice at the top for new listings under the merchant's price (thresholds on its page, in Trade)." },
		state = function() return ns.Vendor ~= nil and ns.Vendor.AlertsOn() end,
		set = function(on) if ns.Vendor and ns.Vendor.AlertsOn() ~= on then ns.Vendor.ToggleAlerts() end end },
	{ key = "vendorSound", cmd = "vendor sound", label = { "Suono sotto il prezzo del mercante", "Under merchant price: sound" },
		line = { "Con il suo avviso. Spento di base.", "With its alert. Off by default." },
		help = { "Un suono con l'avviso di una nuova inserzione sotto il prezzo del mercante. Spento di base.", "A sound with the alert of a new listing under the merchant's price. Off by default." },
		keys = { "flipSound" },
		state = function() return ns.Vendor ~= nil and ns.Vendor.SoundOn() end,
		set = function(on) if ns.Vendor and ns.Vendor.SoundOn() ~= on then ns.Vendor.ToggleSound() end end },
	{ key = "enchAlert", label = { "Avviso visivo delle richieste", "Visual alert for requests" },
		line = { "Un messaggio in mezzo allo schermo.", "A message in the middle of the screen." },
		help = { "Un breve messaggio in mezzo allo schermo quando qualcuno chiede un incantamento che sai fare (al massimo ogni 20 secondi, mai in combattimento). Di base acceso se hai Incantamento.",
			"A short message in the middle of the screen when someone asks for an enchant you can do (at most every 20 seconds, never in combat). On by default if you have Enchanting." },
		state = function() return ns.Services ~= nil and ns.Services.AlertOn() end,
		set = function(on) if ns.Services then ns.Services.SetAlert(on) end end },
	{ key = "enchSound", label = { "Suono delle richieste di incantamento", "Enchanting request sound" },
		line = { "Un suono leggero con l'avviso.", "A soft sound with the alert." },
		help = { "Un suono leggero quando arriva una richiesta che sai fare, insieme all'avviso. Di base acceso se hai Incantamento.",
			"A soft sound when a request you can do arrives, with the alert. On by default if you have Enchanting." },
		keys = { "enchSound" },
		-- Left automatic, a character with Enchanting would still hear it:
		-- silenced, it is off for all of them.
		mute = function() ns.db.settings.enchSound = false end,
		state = function() return ns.Services ~= nil and ns.Services.SoundOn() end,
		set = function(on) if ns.Services then ns.Services.SetSound(on) end end },
	{ key = "farmLine", label = { "Riepilogo delle sessioni di farming", "Farming session summary" },
		line = { "Una riga di novità: bottino e oro all'ora.", "One line in the news: loot and gold an hour." },
		help = { "Quando una sessione di farming finisce, una riga nelle novità: minuti, uccisioni, bottino ai prezzi di oggi e oro all'ora. Spento, non avvisa nemmeno quando le borse sono quasi piene. Le sessioni si registrano comunque.",
			"When a farming session ends, one line in the news: minutes, kills, loot at today's prices and gold an hour. Off, it does not say either when the bags are almost full. Sessions are recorded either way." },
		state = function() return settings().farmLine ~= false end,
		set = function(on) ns.db.settings.farmLine = unlessOff(on) end },
	-- Read by Recap.lua: nil = on, false = off.
	{ key = "recap", label = { "Riepilogo di fine sessione", "End-of-session summary" },
		line = { "Il tuo oro di oggi e il consiglio seguito.", "Your gold today and the advice you followed." },
		help = { "Quando smetti di giocare, se la sessione ha fatto oro seguendo i consigli dell'addon: una piccola scheda, una volta, con il tuo oro di oggi, quanto all'ora e il consiglio seguito. Mai in chat, mai in combattimento o nelle istanze. Se esci subito (in città o in una locanda) compare al prossimo accesso.",
			"When you stop playing, if the session made gold following the addon's advice: a small card, once, with your gold today, how much an hour and the advice you followed. Never in the chat, never in combat or instances. If you log out at once (in a city or an inn) it shows at the next login." },
		state = function() return settings().recap ~= false end,
		set = function(on) ns.db.settings.recap = unlessOff(on) end },
	{ key = "rivals", label = { "Ricorda chi ti batte", "Remember who undercuts you" },
		line = { "Chi vende sotto le tue aste, per 30 giorni.", "Who sells under your auctions, 30 days." },
		help = { "Quando qualcuno vende sotto una tua asta, ricorda il suo nome, quante volte e su cosa, per 30 giorni (/ac rivals). Spento, non ricorda nessuno e dimentica chi ricordava.",
			"When someone sells under one of your auctions, remembers their name, how often and on what, for 30 days (/ac rivals). Off, it remembers nobody and forgets who it remembered." },
		state = function() return ns.Rivals ~= nil and ns.Rivals.On() end,
		set = function(on) if ns.Rivals then ns.Rivals.SetOn(on) end end },
	{ key = "crafters", label = { "Rubrica degli artigiani", "Crafter book" },
		line = { "Chi offre in chat, per 30 giorni.", "Who offers in chat, for 30 days." },
		help = { "Legge chi offre una professione nei canali di chat e lo tiene per 30 giorni nella pagina Artigiani (/ac crafters), con quanto costa farsi fare una cosa. Solo sul tuo computer; non scrive a nessuno. Spenta, dimentica tutti.",
			"Reads who offers a profession in the chat channels and keeps them for 30 days on the Crafters page (/ac crafters), with what having a thing made costs. On your computer only; it writes to nobody. Off, it forgets everyone." },
		state = function() return ns.Artisans ~= nil and ns.Artisans.On() end,
		set = function(on) if not ns.Waits("Artisans") then ns.Artisans.SetOn(on) end end },
	{ key = "network", label = { "Rete degli artigiani", "Crafters' network" },
		line = { "Con chi ha l'addon. Spenta, non manda nulla.", "With addon users. Off, it sends nothing." },
		help = { "Chi ha questo addon con la rete accesa si trova da solo, con messaggi nascosti (/ac network). Gli altri vedono che sei in linea, il tuo nome, le tue professioni con il livello, cosa cerchi fra gli artigiani e, se lo chiedono, se sai fare una ricetta; la tua zona solo chi riceve un tuo ordine o quello che accetti. Nasce spenta: accesa, accende anche la rubrica.",
			"Players with this addon and the network on find each other, with hidden messages (/ac network). The others see that you are online, your name, your professions with their skill, what you look for among the crafters and, when they ask, whether you can make a recipe; your zone only whom you order from, or whose order you accept. It starts off: on, it turns the crafter book on too." },
		state = function() return ns.Network ~= nil and ns.Network.On() end,
		set = function(on) if not ns.Waits("Network") then ns.Network.SetOn(on) end end },
	{ key = "writeBoxes", label = { "Scrivi nelle finestre del gioco", "Write in the game's windows" },
		line = { "Prezzi, quantità e ricerche scritti per te.", "Writes prices, quantities, searches for you." },
		help = { "Scrive il prezzo e la quantità nella casa d'aste, avvia le ricerche e scrive quante crearne nella professione. Spento, l'addon li dice soltanto: li scrivi tu. Si spegne da solo se il gioco blocca un'azione dell'addon mentre una di quelle finestre è aperta.",
			"Writes the price and the quantity at the auction house, starts its searches, and writes how many to craft in the profession window. Off, the addon only says them: you type them. It turns itself off if the game blocks an action of the addon while one of those windows is open." },
		state = function() return settings().writeBoxes ~= false end,
		set = function(on)
			ns.db.settings.writeBoxes = unlessOff(on)
			if on then ns.db.pickOff = nil end
		end },
	{ key = "versionCheck", label = { "Nuove versioni", "New versions" },
		line = { "Una riga quando esce una versione nuova.", "One line when a new version is out." },
		help = { "Una riga quando esce una versione nuova. Per saperlo senza internet, l'addon scambia solo il suo numero di versione con chi lo usa in gilda e nel gruppo (canale nascosto degli addon).",
			"One line when a new version is out. To know it without the internet, the addon exchanges only its version number with players using it in the guild and the group (the hidden addon channel)." },
		state = function() return ns.Updates ~= nil and ns.Updates.On() end,
		set = function(on) if ns.Updates and ns.Updates.On() ~= on then ns.Updates.Toggle() end end },
}

-- A switch for each of the game's windows (Windows.lua W.On): off, nothing
-- of ours is drawn or written there.
local WINDOWS = {
	{ "auction", label = { "Casa d'aste", "Auction house" },
		line = { "La spesa, il prezzo e chi vende sotto di te.", "Your shopping, the price, who undercuts you." },
		help = { "Spento, alla casa d'aste l'addon non mostra e non scrive più niente: la lista della spesa, il prezzo e la quantità quando vendi, chi vende sotto di te. La scansione dei prezzi ha il suo interruttore, in Principali.",
			"Off, the addon shows and writes nothing at the auction house: the shopping list, the price and the quantity when you sell, who undercuts you. The price scan has its own switch, under Main." } },
	{ "craft", label = { "Professioni e istruttore", "Professions and trainer" },
		line = { "Quanto rende ogni ricetta e cosa comprare.", "What each recipe earns and what to buy." },
		help = { "Spento, nella finestra delle professioni e dall'istruttore l'addon non mostra e non scrive più niente: quanto rende ogni ricetta, «Compra i materiali», il percorso fino a 300.",
			"Off, the addon shows and writes nothing in the professions' window and at the trainer: what each recipe earns, \"Buy the materials\", the path to 300." } },
	{ "merchant", label = { "Mercante", "Merchant" },
		line = { "Cosa comprare, cosa vendere, con un clic.", "What to buy and what to sell, in one click." },
		help = { "Spento, dal mercante l'addon non mostra più niente: né il pannello che compra e vende con un clic, né quanto vale all'asta la sua merce. Resta solo l'avviso se gli vendi qualcosa che all'asta vale molto di più.",
			"Off, the addon shows nothing at a merchant: not the panel that buys and sells in one click, nor what the merchant's goods are worth at auction. Only the warning stays, when you sell them something worth much more at auction." } },
	{ "mail", label = { "Posta", "Mail" },
		line = { "Cosa ritirare; lettere ai tuoi personaggi.", "What to collect; letters to your characters." },
		help = { "Spento, alla cassetta l'addon non mostra più niente: né quello che c'è da ritirare, né le lettere pronte per i tuoi personaggi. Il ritiro da solo ha il suo interruttore, in Avanzate.",
			"Off, the addon shows nothing at the mailbox: not what there is to collect, nor the letters ready for your characters. Collecting by itself has its own switch, under Advanced." } },
	{ "bank", label = { "Banca", "Bank" },
		line = { "Cosa prendere per quello che stai facendo.", "What to take for what you are doing." },
		help = { "Spento, in banca l'addon non mostra più niente. Prendere i materiali da solo ha il suo interruttore, in Avanzate.",
			"Off, the addon shows nothing at the bank. Taking the materials by itself has its own switch, under Advanced." } },
	{ "bags", label = { "Borse", "Bags" },
		line = { "L'angolo verde su quello che va all'asta.", "The green corner on what sells at auction." },
		help = { "Con la casa d'aste aperta, un angolo verde sugli oggetti che conviene mettere in vendita. Spento, nelle borse l'addon non segna niente.",
			"While the auction house is open, a green corner on the items worth posting. Off, the addon marks nothing in the bags." } },
}
for _, w in ipairs(WINDOWS) do
	local station = w[1]
	O.ITEMS[#O.ITEMS + 1] = { key = "window:" .. station, label = w.label, line = w.line, help = w.help,
		state = function() return ns.Windows == nil or ns.Windows.On(station) end,
		set = function(on) if ns.Windows and ns.Windows.On(station) ~= on then ns.Windows.SetOn(station, on) end end }
end

-- The pages, in their tabs' order. The first in its order ("lang" is the
-- language's row); the game's windows two by two, then the rows across the
-- page, then the other addons; Advanced, two columns read row by row.
O.MAIN = { "tooltip", "autoscan", "guard", "errands", "sounds", "enchOpen", "mapPoints", "classic", "newsLine", "lang" }
O.WINDOWS = { "window:auction", "window:craft", "window:merchant", "window:mail", "window:bank", "window:bags" }
O.WIDE = { "hud", "basket", }
O.OTHERS = { "auctionatorBuy", "auctionatorLists", "ownNodes", "tomtom" }
O.ADVANCED = { "minimap", "postKey", "autoMail", "autoBank", "pins", "nodes", "sound", "saleLine",
	"vendorAlerts", "vendorSound", "enchAlert", "enchSound", "farmLine", "recap", "rivals", "crafters", "network", "versionCheck", "writeBoxes" }

-- The language is a choice, not a switch: its button moves to the next.
local LANG = { key = "lang", cmd = "lang", label = { "Lingua", "Language" },
	line = { "Automatica: quella dell'app se c'è, se no quella del gioco.", "Automatic: the app's if there is one, else the game's." },
	help = { "Un clic passa da Automatica a Italiano a English. Automatica: la lingua dell'app se c'è, se no quella del gioco. I pannelli già aperti cambiano al prossimo caricamento.",
		"A click moves from Automatic to Italiano to English. Automatic: the app's language if there is one, else the game's. Panels already open change at the next load." } }

local byKey = {}
for _, it in ipairs(O.ITEMS) do byKey[it.key] = it end
for _, it in ipairs(O.ITEMS) do
	for _, m in ipairs(it.members or {}) do byKey[m].group = it.key end
end
local function item(key) return byKey[key] end
-- A row's own record, the language's too.
local function record(key) return key == "lang" and LANG or byKey[key] end

-- ------------------------------------------------------------ main switches
-- A main switch stands for several: on while any of them is. Turned off it
-- notes what each was (`settings.restore`) and turns them all off; turned
-- on it puts them back as they were, or all on when there is nothing to
-- put back (or it would leave them all off, on another character).

local function anyOn(g)
	for _, k in ipairs(g.members) do
		if byKey[k].state() then return true end
	end
	return false
end

local function setGroup(g, on)
	local s = ns.db.settings
	if type(s.restore) ~= "table" then s.restore = nil end
	if not on then
		local was = {}
		for _, k in ipairs(g.members) do
			local m = byKey[k]
			for _, raw in ipairs(m.keys) do was[raw] = { v = s[raw] } end
			if m.mute then m.mute() else m.set(false) end
		end
		s.restore = s.restore or {}
		s.restore[g.key] = was
		return
	end
	local was = s.restore and s.restore[g.key]
	if s.restore then
		s.restore[g.key] = nil
		if next(s.restore) == nil then s.restore = nil end
	end
	if type(was) == "table" then
		for _, k in ipairs(g.members) do
			local m = byKey[k]
			for _, raw in ipairs(m.keys) do
				if type(was[raw]) == "table" then s[raw] = was[raw].v end
			end
			if m.after then m.after() end
		end
		if anyOn(g) then return end
	end
	for _, k in ipairs(g.members) do byKey[k].set(true) end
end

for _, it in ipairs(O.ITEMS) do
	if it.members then
		local g = it
		g.state = function() return anyOn(g) end
		g.set = function(on) setGroup(g, on) end
	end
end

function O.State(key)
	local it = item(key)
	return it ~= nil and it.state() == true
end

-- Sets a switch, silently.
function O.Set(key, on)
	local it = item(key)
	if not (it and ns.db) then return false end
	it.set(on and true or false)
	-- One of a main switch's own set by hand: what the main switch would
	-- put back is no longer what the player wants.
	local restore = ns.db.settings.restore
	if it.group and type(restore) == "table" then
		restore[it.group] = nil
		if next(restore) == nil then ns.db.settings.restore = nil end
	end
	return O.State(key)
end

-- Flips a switch, or moves a choice to the next one (a click on the page,
-- or its command). Returns the new state; the page follows.
function O.Toggle(key)
	local it = item(key)
	if not it then return false end
	if it.cycle then it.cycle() else O.Set(key, not O.State(key)) end
	O.Refresh()
	return O.State(key)
end

-- A switch in the page's words, for its command's answer: «Cosa fare nei
-- tooltip: acceso».
function O.Said(key)
	if key == "lang" then return tr(LANG.label) .. ": " .. O.LanguageText() end
	local it = item(key)
	if not it then return "" end
	return tr(it.label) .. ": " .. (it.text and it.text() or O.State(key) and ns.T("acceso", "on") or ns.T("spento", "off"))
end

-- What a row's hover says: its name, then all it does and its command.
function O.Tip(key)
	local it = record(key)
	if not it then return nil end
	local body = tr(it.help)
	local cmd = key == "lang" and ("lang " .. O.LanguageUsage()) or it.cmd
	if cmd then body = body .. "\n|cffb3a998/ac " .. cmd .. "|r" end
	return tr(it.label), body
end

-- ------------------------------------------------------------- language
-- Stored as /ac lang stores it: "it", "en", a catalogue's code, or nil to
-- follow the app, else the game.

function O.Language()
	local l = settings().lang
	return (type(l) == "string" and ns.LanguageShipped(l)) and l or "auto"
end

function O.LanguageText()
	local l = O.Language()
	if l ~= "auto" then return ns.LanguageName(l) end
	return ns.T("Automatica (italiano)", "Automatic (English)")
end

-- `lang`: "it", "en", a catalogue's code or "auto". Returns the language
-- spoken now; one that waits for the next load says so in the chat.
function O.SetLanguage(lang)
	if ns.db then ns.db.settings.lang = (lang ~= "auto" and ns.LanguageShipped(lang)) and lang or nil end
	local now = ns.SetLanguage(settings().lang)
	O.Refresh()
	local later = ns.LanguageAfterReload()
	if later then ns.Print(string.format(ns.T("%s: dopo /reload.", "%s: after /reload."), ns.LanguageName(later))) end
	return now
end

-- Automatic → Italiano → English → each catalogue the addon can load →
-- Automatic. Returns the new choice.
function O.CycleLanguage()
	local codes = { "auto" }
	for _, code in ipairs(ns.LanguageCodes()) do
		if ns.LanguageLoadable(code) then codes[#codes + 1] = code end
	end
	local now, nextOne = O.Language(), "auto"
	for i, code in ipairs(codes) do
		if code == now then nextOne = codes[i + 1] or "auto" end
	end
	O.SetLanguage(nextOne)
	return O.Language()
end

-- "it|en|auto", with the catalogues the addon ships between.
function O.LanguageUsage()
	return table.concat(ns.LanguageCodes(), "|") .. "|auto"
end

-- ------------------------------------------------- path, terminal size

-- How sure the path's shopping list is: the average, 95 or 99 in 100.
local SURE = { { 0, "media", { "le creazioni medie", "the average crafts" } }, { 0.95, "95", { "95 volte su 100", "95 times in 100" } }, { 0.99, "99", { "99 volte su 100", "99 times in 100" } } }
function O.SureText()
	local now = ns.Leveling and ns.Leveling.Sure() or 0.95
	for _, s in ipairs(SURE) do
		if math.abs(s[1] - now) < 0.001 then return ns.T(s[3][1], s[3][2]) end
	end
	return tostring(now)
end

function O.CycleSure()
	local now = ns.Leveling and ns.Leveling.Sure() or 0.95
	local nextOne = SURE[1]
	for i, s in ipairs(SURE) do
		if math.abs(s[1] - now) < 0.001 then nextOne = SURE[i % #SURE + 1] end
	end
	if ns.Command then ns.Command("level " .. nextOne[2]) end
	O.Refresh()
	return ns.Leveling and ns.Leveling.Sure() or nextOne[1]
end

-- «Professioni che non sali: Cucina, Pesca».
function O.LevelsText()
	local names = {}
	for _, slug in ipairs(ns.Leveling and ns.Leveling.OffList() or {}) do names[#names + 1] = ns.ProfessionLabel(slug) end
	return string.format(ns.T("Professioni che non sali: %s", "Professions you are not levelling: %s"), #names > 2 and #names or #names > 0 and table.concat(names, ", ") or ns.T("nessuna", "none"))
end

-- The size of the terminal: 80 % to 130 %.
function O.Scale()
	local v = tonumber(settings().terminalScale) or 1
	return math.max(0.8, math.min(1.3, v))
end

function O.SetScale(v)
	if not ns.db then return 1 end
	v = math.floor((math.max(0.8, math.min(1.3, tonumber(v) or 1))) * 10 + 0.5) / 10
	ns.db.settings.terminalScale = v
	if ns.Terminal and ns.Terminal.ApplyScale then ns.Terminal.ApplyScale() end
	-- The next-step bar follows the terminal's size.
	if ns.Hud and ns.Hud.ApplyScale then ns.Hud.ApplyScale() end
	O.Refresh()
	return v
end

-- ----------------------------------------------------------------- page
-- 620 wide, and no taller than the game's options canvas (about 600): the
-- rows are placed from their measured height, so a line that wraps pushes
-- the next row down instead of running into it.

O.WIDTH, O.MAX_HEIGHT = 620, 600
local TOP = -86 -- under the title, its line and the tabs
local GAP, CLOSE = 8, 4 -- between two rows; two by two, many and short, closer
local COLUMN = 300 -- the second column
-- The text beside each box: across the page, or in two columns; the row of
-- a choice leaves room for its button.
local WIDE, NARROW, CHOICE = 550, 262, 380
local BACKDROP = BackdropTemplateMixin and "BackdropTemplate" or nil

-- The tabs: the page each opens, its name, where it stands.
local TABS = {
	{ page = "main", label = { "Principali", "Main" }, x = 16, w = 120 },
	{ page = "game", label = { "Nelle finestre del gioco", "In the game's windows" }, x = 142, w = 200 },
	{ page = "advanced", label = { "Avanzate", "Advanced" }, x = 348, w = 120 },
}
-- Without the game's measure (the tests), a line's height is guessed from
-- its length: about this many pixels a character, these many a line.
local LABEL_CHAR, LINE_CHAR, LABEL_H, LINE_H = 6.5, 5.5, 14, 12

local function measured(fs, width, lineHeight, charWidth)
	local h = fs.GetStringHeight and fs:GetStringHeight()
	if type(h) == "number" and h > 0 then return h end
	local text = tostring(fs.GetText and fs:GetText() or "")
	local chars = select(2, text:gsub("[^\128-\191]", ""))
	return lineHeight * math.max(1, math.ceil(chars * charWidth / width))
end

local function rowHeight(r)
	local h = 3 + measured(r.label, r.width, LABEL_H, LABEL_CHAR) + 2 + measured(r.line, r.width, LINE_H, LINE_CHAR)
	return math.max(24, h) + GAP
end

local function place(w, parent, x, y)
	w:ClearAllPoints()
	w:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
end

local function visible(r, on)
	for _, w in ipairs({ r.anchor, r.label, r.line, r.button }) do
		if w then if on then w:Show() else w:Hide() end end
	end
end

-- The rows of a list worth showing now, the others hidden.
local function shownOf(keys)
	local out = {}
	for _, key in ipairs(keys) do
		local it, r = record(key), O.rows[key]
		local on = not (it.hidden and it.hidden())
		visible(r, on)
		if on then out[#out + 1] = key end
	end
	return out
end

-- Rows one under the other, from `y` down; each noted in `out`. Returns
-- where the next thing starts.
local function across(keys, parent, y, out)
	for _, key in ipairs(shownOf(keys)) do
		local r = O.rows[key]
		place(r.anchor, parent, 14, y)
		local h = rowHeight(r)
		out[#out + 1] = { key = key, y = y, h = h }
		y = y - h
	end
	return y
end

-- The same two by two, read row by row.
local function pairwise(keys, parent, y, out)
	local shown = shownOf(keys)
	for i = 1, #shown, 2 do
		local h, cells = 0, {}
		for c = 0, 1 do
			local key = shown[i + c]
			if key then
				local r = O.rows[key]
				place(r.anchor, parent, 14 + c * COLUMN, y)
				h = math.max(h, rowHeight(r) - GAP + CLOSE)
				cells[#cells + 1] = { key = key, y = y, col = c }
			end
		end
		for _, cell in ipairs(cells) do
			cell.h = h
			out[#out + 1] = cell
		end
		y = y - h
	end
	return y
end

-- Places every row of the three pages and the buttons; the footer sits
-- under the longest page, at the same place on all. Returns where each
-- went.
local function layout(f)
	local out = { main = {}, game = {}, advanced = {} }
	out.mainBottom = across(O.MAIN, f.main, TOP, out.main)
	local y = pairwise(O.WINDOWS, f.game, TOP, out.game) - GAP
	y = across(O.WIDE, f.game, y, out.game)
	-- The other addons, under their name; none there, no name.
	local before = #out.game
	local under = pairwise(O.OTHERS, f.game, y - GAP - 20, out.game)
	if #out.game > before then
		place(f.others, f.game, 16, y - GAP)
		f.others:Show()
		y = under
	else
		f.others:Hide()
	end
	out.gameBottom = y
	y = pairwise(O.ADVANCED, f.advanced, TOP, out.advanced) - 4
	out.rowsBottom = y + 4
	place(f.sure, f.advanced, 16, y)
	place(f.smaller, f.advanced, 312, y)
	place(f.scale, f.advanced, 344, y)
	place(f.larger, f.advanced, 498, y)
	y = y - 28
	place(f.windows, f.advanced, 16, y)
	place(f.selftest, f.advanced, 312, y)
	y = y - 26
	place(f.never, f.advanced, 16, y)
	place(f.perf, f.advanced, 312, y)
	y = y - 26
	place(f.levels, f.advanced, 16, y)
	place(f.check, f.advanced, 312, y)
	y = y - 26
	out.advancedBottom = y
	local footer = math.min(out.mainBottom, out.gameBottom, out.advancedBottom) - GAP - 6
	place(f.terminal, f, 16, footer)
	place(f.commands, f, 184, footer)
	place(f.feedback, f, 302, footer)
	-- The card behind the rows of the page shown.
	f.card:Place(8, TOP + 10, O.WIDTH - 16, TOP + 10 - (footer + GAP))
	out.footer = footer
	out.height = 16 - footer + 24
	f:SetHeight(out.height)
	O.layout = out
	return out
end

-- (the page's contents are made when it is first shown: fill, below)
local fill

function O.Layout()
	local f = O.frame
	if not f then return nil end
	fill(f)
	return layout(f)
end

-- Shows one of the pages ("main", "game", "advanced"); it stays as chosen
-- while the game runs.
function O.ShowPage(page)
	O.page = (page == "advanced" or page == "game") and page or "main"
	local f = O.frame
	if f and O.filled then
		for _, t in ipairs(TABS) do
			if t.page == O.page then f[t.page]:Show() else f[t.page]:Hide() end
			ns.Theme.Choose(f.tabs[t.page], t.page == O.page)
		end
		O.Refresh()
	end
	return O.page
end

function O.Refresh()
	local f = O.frame
	if not (f and O.filled) then return end
	for key, box in pairs(O.boxes) do
		if box.SetChecked then box:SetChecked(O.State(key)) end
	end
	-- Every text again: the language may have changed.
	for _, t in ipairs(f.texts) do t[1]:SetText(t[2]()) end
	layout(f)
end

local function showTip(owner, key)
	local title, body = O.Tip(key)
	local t = GameTooltip
	if not (title and type(t) == "table" and t.SetOwner) then return end
	t:SetOwner(owner, "ANCHOR_RIGHT")
	if t.SetText then t:SetText(title, 1, 0.82, 0) else t:AddLine(title) end
	t:AddLine(body, 1, 1, 1, true)
	t:Show()
end

local function hideTip()
	if type(GameTooltip) == "table" and GameTooltip.Hide then GameTooltip:Hide() end
end

-- The page's contents: every row and button, made the first time the page
-- is shown (or laid out), not at login, when the game builds every
-- addon's frames in one frame. Its time counts for /ac perf.
function fill(f)
	if O.filled then return f end
	O.filled = true
	local P = ns.Perf
	local t0 = P and P.Clock()
	f.texts = {}
	local Th = ns.Theme
	f.card = Th.Panel(f)
	local function text(parent, role, get)
		local fs = Th.Text(parent, role, nil, "LEFT")
		f.texts[#f.texts + 1] = { fs, get }
		return fs
	end
	local function button(parent, width, get, run, kind)
		local b = Th.Button(CreateFrame("Button", nil, parent, "UIPanelButtonTemplate"), kind)
		b:SetSize(width, 24)
		b:SetScript("OnClick", function() ns.Safe(run) end)
		f.texts[#f.texts + 1] = { b, get }
		return b
	end

	local title = Th.Text(f, "name")
	title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -16)
	title:SetText("Azeroth Capital")
	f.sub = text(f, "muted", function()
		if O.page == "game" then return ns.T("Ogni finestra ha il suo interruttore: spento, lì l'addon non mostra e non scrive niente.", "Each window has its switch: off, the addon shows and writes nothing there.") end
		return ns.T("Compri, vendi e annulli sempre tu: qui scegli cosa fa l'addon da solo.", "Buying, posting and cancelling are always yours: here you choose what the addon does by itself.")
	end)
	f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -36)
	f.sub:SetWidth(588)

	-- The pages share the frame; only one shows, its tab lit.
	f.tabs = {}
	for _, t in ipairs(TABS) do
		f[t.page] = CreateFrame("Frame", nil, f)
		f[t.page]:SetAllPoints(f)
		local b = Th.Chip(CreateFrame("Button", nil, f, BACKDROP))
		b:SetSize(t.w, 20)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", t.x, -54)
		b:SetScript("OnClick", function() ns.Safe(O.ShowPage, t.page) end)
		f.texts[#f.texts + 1] = { b.label, function() return tr(t.label) end }
		f.tabs[t.page] = b
	end
	f.others = text(f.game, "label", function() return ns.T("Gli altri addon che usi", "The other addons you use") end)

	-- A row: its box (or, for a choice, an empty square of the same size),
	-- its name, its line under it; the hover says the rest.
	local function row(parent, it, width)
		local anchor
		if it == LANG or it.cycle then
			anchor = CreateFrame("Frame", nil, parent)
		else
			anchor = Th.Check(CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate"))
			-- The name is part of what a click and a hover reach.
			anchor:SetHitRectInsets(0, -width, 0, 0)
			anchor:SetScript("OnClick", function() ns.Safe(O.Toggle, it.key) end)
			O.boxes[it.key] = anchor
		end
		anchor:SetSize(24, 24)
		anchor:SetScript("OnEnter", function(self) showTip(self, it.key) end)
		anchor:SetScript("OnLeave", hideTip)
		local label = text(parent, "normal", function() return tr(it.label) end)
		label:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 4, -3)
		label:SetWidth(width)
		local line = text(parent, "small", function() return tr(it.line) end)
		line:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -2)
		line:SetWidth(width)
		local r = { anchor = anchor, label = label, line = line, width = width }
		O.rows[it.key] = r
		return r
	end
	-- A choice: its button says the one in use, a click moves to the next.
	local function choice(parent, it, get, run)
		local r = row(parent, it, CHOICE)
		r.button = button(parent, 170, get, run)
		r.button:SetPoint("TOPLEFT", r.anchor, "TOPLEFT", 416, 0)
		r.button:SetScript("OnEnter", function(self) showTip(self, it.key) end)
		r.button:SetScript("OnLeave", hideTip)
	end
	for _, key in ipairs(O.MAIN) do
		if key == "lang" then choice(f.main, LANG, O.LanguageText, O.CycleLanguage) else row(f.main, item(key), WIDE) end
	end
	for _, key in ipairs(O.WINDOWS) do row(f.game, item(key), NARROW) end
	for _, key in ipairs(O.WIDE) do
		local it = item(key)
		if it.cycle then choice(f.game, it, it.text, function() O.Toggle(key) end) else row(f.game, it, WIDE) end
	end
	for _, key in ipairs(O.OTHERS) do row(f.game, item(key), NARROW) end
	for _, key in ipairs(O.ADVANCED) do row(f.advanced, item(key), NARROW) end

	-- Advanced's buttons: the path's shopping list (a click moves to the
	-- next choice), the terminal's size, the windows, the self-test.
	f.sure = button(f.advanced, 280, function() return ns.T("Spesa del percorso: ", "Path shopping: ") .. O.SureText() end, O.CycleSure)
	f.smaller = button(f.advanced, 28, function() return "-" end, function() O.SetScale(O.Scale() - 0.1) end)
	f.scale = button(f.advanced, 150, function() return string.format(ns.T("Finestra al %d%%", "Window at %d%%"), math.floor(O.Scale() * 100 + 0.5)) end, function() O.SetScale(1) end)
	f.larger = button(f.advanced, 28, function() return "+" end, function() O.SetScale(O.Scale() + 0.1) end)
	f.windows = button(f.advanced, 280, function() return ns.T("Rimetti le finestre al loro posto", "Put the windows back in their places") end, function() if ns.Command then ns.Command("windows") end end)
	f.selftest = button(f.advanced, 214, function() return ns.T("Autodiagnosi ed errori", "Self-test and errors") end, function() ns.Selftest() end)
	-- The items never offered (Never.lua), to offer one again.
	f.never = button(f.advanced, 280, function() return string.format(ns.T("Oggetti mai proposti: %d", "Items never offered: %d"), ns.Never and #ns.Never.List() or 0) end,
		function() if ns.Never then ns.Never.ShowList() end end)
	-- The professions not raised (Leveling.lua L.Off): a click opens their
	-- cards, where each is left out or raised again.
	f.levels = button(f.advanced, 280, O.LevelsText, function() if ns.Terminal then ns.Terminal.ShowTab("professions") end end)
	-- The addon goes through itself (Checkup.lua), as /ac check does.
	f.check = button(f.advanced, 214, function() return ns.T("Controllo completo dell'addon", "Full check of the addon") end, function()
		if not ns.Waits("Checkup") then ns.Checkup.Start() end
	end)
	-- What the addon costs (Perf.lua): the report, as /ac perf gives it.
	f.perf = button(f.advanced, 214, function() return ns.T("Prestazioni dell'addon", "Addon performance") end, function()
		if ns.Typed then ns.Typed("perf") elseif ns.Perf then ns.Perf.Show() end
	end)
	-- Under every page: the terminal, every command as a button, feedback.
	-- (Over the game's options, which stay open under it.)
	local function terminal(show)
		local Te = ns.Terminal
		if not Te then return end
		show(Te)
		if Te.frame and Te.frame:IsShown() and Te.frame.Raise then Te.frame:Raise() end
	end
	f.terminal = button(f, 160, function() return ns.T("Apri Azeroth Capital", "Open Azeroth Capital") end, function() terminal(function(Te) Te.Show() end) end, "primary")
	f.commands = button(f, 110, function() return ns.T("Comandi", "Commands") end, function() terminal(function(Te) Te.ShowTab("commands") end) end)
	f.feedback = button(f, 166, function() return ns.T("Feedback e Discord", "Feedback and Discord") end, function() ns.ShowFeedback() end)

	O.ShowPage(O.page)
	if P then P.Add("options", P.Clock() - t0) end
	return f
end

-- The page itself, registered in the game's options at login so it is in
-- their list before it is first opened; its contents wait (fill).
local function build()
	local f = CreateFrame("Frame", "AzerothCapitalOptions", UIParent)
	f:SetSize(O.WIDTH, 560)
	f:Hide()
	-- As a window of its own (no game options list) it needs a ground and
	-- a close button; in the game's options the canvas has both.
	f.bg = ns.Theme.Block(f, "BACKGROUND", "canvas", 0.97, 10, -8)
	f.bg:Hide()
	ns.Theme.Close(f):Hide()
	f:SetScript("OnShow", function()
		ns.Safe(fill, f)
		ns.Safe(O.Refresh)
	end)
	O.frame = f
	-- In the game's options, under AddOns.
	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		local ok, category = pcall(Settings.RegisterCanvasLayoutCategory, f, "Azeroth Capital")
		if ok and category then
			pcall(Settings.RegisterAddOnCategory, category)
			O.category = category
		end
	elseif InterfaceOptions_AddCategory then
		f.name = "Azeroth Capital"
		pcall(InterfaceOptions_AddCategory, f)
	end
	return f
end

-- Opens the page: in the game's options when it is registered there, else
-- as a window of its own.
function O.Open()
	local f = O.frame or build()
	fill(f)
	local id = O.category and (O.category.GetID and O.category:GetID() or O.category.ID)
	if id and Settings and Settings.OpenToCategory then
		local ok = pcall(Settings.OpenToCategory, id)
		if ok then return "settings" end
	end
	if not O.category then
		f:ClearAllPoints()
		f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
		f:SetFrameStrata("DIALOG")
		f.bg:Show()
		f.close:Show()
		if ns.Windows and ns.Windows.Escape then ns.Windows.Escape("AzerothCapitalOptions") end
		f:Show()
		O.Refresh()
		return "window"
	end
	return "none"
end

-- Registered once the game is in, so the page is in the options list even
-- before it is first opened.
ns.On("PLAYER_LOGIN", function() if not O.frame then ns.Safe(build) end end)
