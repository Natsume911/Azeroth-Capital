-- Azeroth Capital — slash commands (/ac, /azerothcapital).

local _, ns = ...

local RULESETS = { auto = true, normal = true, pvp = true, rp = true, ["rp-pvp"] = true, hardcore = true }

-- /ac help: the few commands a player needs, in nine lines; /ac help all
-- for the rest. Those that work only with the free desktop app say so.
local function help(all)
	if not all then
		ns.Print(ns.T("comandi (il resto è nelle finestre del gioco: tooltip, professione, casa d'aste):", "commands (the rest is in the game's own windows: tooltips, the profession window, the auction house):"))
		print("  /ac — " .. ns.T("il terminale: Oggi, Mercato, Produzione, Vendi, Arbitraggio (/ac vendor), Servizi", "the terminal: Today, Market, Production, Sell, Vendor flip (/ac vendor), Services"))
		print("  /ac options — " .. ns.T("le opzioni, ognuna con la sua spiegazione", "the options, each with what it does"))
		print("  /ac scan — " .. ns.T("legge tutti i prezzi della casa d'aste (alla casa d'aste)", "reads every price of the auction house (at the auction house)"))
		print("  /ac price <" .. ns.T("oggetto", "item") .. "> — " .. ns.T("prezzo dalla tua scansione", "price from your scan"))
		print("  /ac go <" .. ns.T("asta|banca|posta|mercante|istruttore", "auction|bank|mail|merchant|trainer") .. "> — " .. ns.T("ti porta al luogo", "takes you to the place"))
		print("  /ac selftest — " .. ns.T("verifica l'addon, in una finestra da copiare", "checks the addon, in a window to copy"))
		print("  /ac feedback — " .. ns.T("un problema o un'idea? Il link per scrivercelo e il Discord", "a problem or an idea? The link to tell us, and the Discord"))
		print("  /ac help all — " .. ns.T("tutti i comandi", "every command"))
		return
	end
	local APP = " " .. ns.T("(app)", "(app)")
	ns.Print(ns.T("tutti i comandi; (app): serve l'app desktop gratuita, ", "every command; (app): needs the free desktop app, ") .. ns.APP_URL)
	print("  /ac — " .. ns.T("apre o chiude il terminale (Oggi, Mercato, Produzione, Vendi, Arbitraggio, Servizi)", "opens or closes the terminal (Today, Market, Production, Sell, Vendor flip, Services)"))
	print("  /ac help — " .. ns.T("i comandi principali; /ac help all: questo elenco", "the main commands; /ac help all: this list"))
	print("  /ac options — " .. ns.T("la pagina delle opzioni: ogni interruttore con la sua spiegazione", "the options page: every switch with what it does"))
	print("  /ac panels — " .. ns.T("i pannelli dell'addon si aprono da soli on/off (spenti di base)", "the addon's panels open by themselves on/off (off by default)"))
	print("  /ac scan — " .. ns.T("scansione completa della casa d'aste (alla casa d'aste, una ogni 15 min)", "full auction house scan (at the auction house, one every 15 min)"))
	print("  /ac vendor [diag|alerts|sound|reserve|bags] — " .. ns.T("arbitraggio NPC: la lista, i numeri dell'ultima scansione, avvisi on/off, suono on/off, riserva di oro, limite alle borse",
		"vendor flipping: the list, the last scan's numbers, alerts on/off, sound on/off, gold reserve, bag limit"))
	print("  /ac autoscan — " .. ns.T("scansione da sola quando apri la casa d'aste on/off", "scan by itself when the auction house opens on/off"))
	print("  /ac price <" .. ns.T("oggetto", "item") .. "> — " .. ns.T("prezzo dalla tua scansione", "price from your scan"))
	print("  /ac status — " .. ns.T("cosa è stato registrato", "what has been recorded"))
	print("  /ac guard — " .. ns.T("guardia del venditore (il prezzo giusto quando vendi) on/off", "seller's guard (the right price when you post) on/off"))
	print("  /ac rivals [" .. ns.T("nome", "name") .. "] — " .. ns.T("chi vende sotto le tue aste: quante volte, su cosa, quando; con un nome, un sussurro pronto nella chat (lo mandi tu)", "who sells under your auctions: how often, on what, when; with a name, a whisper ready in the chat box (you send it)"))
	print("  /ac tooltip — " .. ns.T("cosa fare nei tooltip on/off", "what to do in tooltips on/off"))
	print("  /ac minimap — " .. ns.T("pulsante sulla minimappa on/off", "minimap button on/off"))
	print("  /ac hud — " .. ns.T("mostra/nascondi Prossimo passo (anche: clic sul pulsante della minimappa)", "show/hide Next step (also: a click on the minimap button)"))
	print("  /ac ah — " .. ns.T("Pannello asta on/off", "Auction panel on/off"))
	print("  /ac craft — " .. ns.T("Pannello professione on/off", "Profession panel on/off"))
	print("  /ac windows — " .. ns.T("rimette al loro posto le finestre spostate", "puts the windows you moved back in their places"))
	print("  /ac close — " .. ns.T("chiude tutte le finestre dell'addon, di nuovo le riapre (anche un tasto: Opzioni del gioco › Tasti rapidi › AddOn)", "closes every window of the addon, again reopens them (a key too: the game's Options › Keybindings › AddOns)"))
	print("  /ac go <" .. ns.T("nome|zona|banca|posta|asta|mercante|istruttore", "name|zone|bank|mail|auction|merchant|trainer") .. "> — " .. ns.T("ti porta al luogo con TomTom (o il segnalino della mappa)", "takes you to the place with TomTom (or the map pin)"))
	print("  /ac farm [n] — " .. ns.T("i 5 posti migliori dove farmare al tuo livello qui e nelle zone vicine; con n ti porta al posto n", "the 5 best spots to farm at your level here and in the nearby zones; with n takes you to spot n"))
	print("  /ac mark <" .. ns.T("nome", "name") .. "> [" .. ns.T("tipo", "type") .. "] — " .. ns.T("segna la tua posizione sulla mappa", "marks your position on the map"))
	print("  /ac pins — " .. ns.T("punti e percorsi sulla mappa del mondo on/off", "points and routes on the world map on/off"))
	print("  /ac nodes — " .. ns.T("segna da sola i nodi di raccolta on/off", "records gathering nodes by itself on/off"))
	print("  /ac ench — " .. ns.T("le richieste di incantamento dalla chat: chi chiede, materiali, prezzo e risposta pronta; /ac ench ad: l'annuncio per Commercio; /ac ench cerco: cerchi un incantamento, il costo, chi lo offre e la richiesta pronta; /ac ench tariffa <incantamento> <importo>: la tua tariffa (vuoto o 0 la toglie)",
		"enchanting requests from chat: who asks, materials, price and a reply ready; /ac ench ad: the ad for Trade; /ac ench buy: looking for an enchant, its cost, who offers it and a request ready; /ac ench fee <enchant> <amount>: your fee (empty or 0 clears it)"))
	print("  /ac " .. ns.T("servizi", "services") .. " — " .. ns.T("il terminale sulla scheda Servizi: le richieste di incantamento adesso, la settimana contata, i tuoi servizi",
		"the terminal on its Services tab: the enchanting requests now, the week counted, your services"))
	print("  /ac sound — " .. ns.T("suono degli avvisi on/off", "alert sound on/off"))
	print("  /ac lang <it|en|auto> — " .. ns.T("lingua dell'addon (automatica: quella dell'app se c'è, se no quella del gioco)", "addon language (automatic: the app's if there is one, else the game's)"))
	print("  /ac ruleset <auto|normal|pvp|rp|rp-pvp> — " .. ns.T("il tipo di reame, se non riconosciuto", "the realm type, if not detected"))
	print("  /ac selftest — " .. ns.T("verifica l'addon e mostra gli errori registrati, in una finestra da copiare", "checks the addon and shows the errors recorded, in a window to copy"))
	print("  /ac feedback — " .. ns.T("un problema o un'idea: il link della pagina per scrivercelo (con versione e client) e il Discord, da copiare", "a problem or an idea: the link of the page to tell us (with version and client) and the Discord, to copy"))
	print("  /ac discord — " .. ns.T("il link d'invito al Discord di Azeroth Capital, da copiare", "the invite to the Azeroth Capital Discord, to copy"))
	print("  /ac about — " .. ns.T("versione e da dove vengono i dati", "version and where the data comes from"))
	print("  /ac version — " .. ns.T("questa versione e se ne è uscita una nuova (dall'app o da chi usa l'addon in gilda e nel gruppo)", "this version and whether a newer one is out (from the app or from players using the addon in the guild and the group)"))
	print("  /ac sync — " .. ns.T("scambia i dati con l'app (salva e ricarica)", "exchanges data with the app (saves and reloads)") .. APP)
	print("  /ac shop — " .. ns.T("lista della spesa del piano", "the plan's shopping list") .. APP)
	print("  /ac recipes — " .. ns.T("ricette in vendita che si ripagano per le tue professioni", "recipes on sale that pay for themselves for your professions") .. APP)
	print("  /ac notices — " .. ns.T("avvisi dell'app sulle tue aste", "the app's notices on your auctions") .. APP)
	print("  /ac route [zona|next|clear|list] — " .. ns.T("percorso di raccolta (TomTom o segnalino della mappa)", "gathering route (TomTom or map pin)") .. APP)
end

local function age(ts)
	if not ts then return ns.T("mai", "never") end
	local m = math.floor((ns.Now() - ts) / 60)
	if m < 60 then return m .. " min" end
	if m < 2880 then return math.floor(m / 60) .. " h" end
	return math.floor(m / 1440) .. " d"
end

local function status()
	local c = ns.Char()
	if not c then return end
	local function count(list) return list and #list or 0 end
	local recipes = 0
	for _ in pairs(c.recipes or {}) do recipes = recipes + 1 end
	ns.Print(string.format("%s — %s %s — %s", tostring(c.name), tostring(c.region or "?"), tostring(c.ruleset or "?"), tostring(c.faction)))
	print(string.format("  %s: %s", ns.T("Borse", "Bags"), count(c.bags) .. " (" .. age(c.seen.bags) .. ")"))
	print(string.format("  %s: %s", ns.T("Banca", "Bank"), count(c.bank) .. " (" .. age(c.seen.bank) .. ")"))
	print(string.format("  %s: %s", ns.T("Posta", "Mail"), count(c.mail) .. " (" .. age(c.seen.mail) .. ")"))
	print(string.format("  %s: %s", ns.T("Aste", "Auctions"), count(c.auctions) .. " (" .. age(c.seen.auctions) .. ")"))
	print(string.format("  %s: %d", ns.T("Ricette note", "Known recipes"), recipes))
	print(string.format("  %s: %d", ns.T("Fatture d'asta", "Auction invoices"), count(c.invoices)))
	local d = ns.AppData()
	if d then
		local n = 0
		for _ in pairs(d.prices) do n = n + 1 end
		print(string.format("  %s: %d %s, %s %s", ns.T("Dati dall'app", "App data"), n, ns.T("prezzi", "prices"), tostring(d.market), age(d.generated)))
	else
		print("  " .. ns.T("App: non collegata (facoltativa)", "App: not connected (optional)"))
	end
	if ns.lastError then print("  |cffff5555" .. ns.lastError .. "|r") end
end

-- /ac price <link, ID or name>: the item's name, its prices and where they
-- come from (your scan, the app, Auctionator).
local function price(arg)
	local id = tonumber(arg) or (arg and tonumber(arg:match("item:(%d+)")))
	if not id and arg and arg ~= "" and ns.Terminal and ns.Terminal.Find then id = ns.Terminal.Find(arg) end
	if not id then
		ns.Print(ns.T("Uso: /ac price <oggetto, link o ID>", "Usage: /ac price <item, link or ID>"))
		return
	end
	local name = (ns.Items and ns.Items.Name(id)) or ("#" .. id)
	local min, market, sold = ns.GetPrice(id)
	if not min then
		ns.Print(string.format(ns.T("%s: nessun prezzo. Apri la casa d'aste: leggo tutti i prezzi in pochi secondi.", "%s: no price. Open the auction house: I read all its prices in a few seconds."), name))
		return
	end
	local source = ns.PriceSource and ns.PriceSource(id)
	local from = (source == "scan" and ns.Scan and ns.Scan.AgeText and string.format(ns.T("dalla tua %s", "from your %s"), ns.Scan.AgeText() or ns.T("scansione", "scan")))
		or (source == "auctionator" and ns.T("da Auctionator", "from Auctionator"))
		or (source == "app" and ns.T("dall'app", "from the app")) or nil
	ns.Print(string.format("%s: %s %s · %s %s%s%s", name, ns.T("minimo", "lowest"), ns.Money(min), ns.T("mercato", "market"), ns.Money(market),
		sold and string.format(" · %.1f %s", sold, ns.T("venduti al giorno", "sold a day")) or "", from and (" (" .. from .. ")") or ""))
end

local function shop()
	local d = ns.AppData()
	local shopping = ns.Lists().shopping
	if not d then
		-- Without the app: what the auction house's list holds (the path to
		-- 300, the bargains of your scans), else where the plan comes from.
		local A = ns.NativeAuction
		local lines = A and A.ToBuy and A.ToBuy() or {}
		if #lines == 0 then
			ns.Print(ns.NeedsApp({ "La lista della spesa del piano di produzione", "The production plan's shopping list" },
				{ "apri la tua professione: quello che serve per salire va nella lista sopra la ricerca della casa d'aste.", "open your profession: what leveling needs goes on the list over the auction house's search." }))
			return
		end
		ns.Print(ns.T("Da comprare alla casa d'aste:", "To buy at the auction house:"))
		for _, e in ipairs(lines) do
			print(string.format("  %s × %d, max %s · %s", tostring(e.name or ("#" .. e.i)), e.need, ns.Money(e.max), A.PurposeTag(e)))
		end
		return
	end
	if type(shopping) ~= "table" or #shopping == 0 then
		ns.Print(ns.T("Lista vuota: crea un piano di produzione nell'app ed esportalo.", "Empty list: create a production plan in the app and export it."))
		return
	end
	-- What to buy now: complete sets only, a craft's reagents together,
	-- within the gold less the plan's reserve (Sets.lua).
	local sets = ns.Sets.Compute()
	ns.Print(ns.T("Lista della spesa:", "Shopping list:"))
	local total = 0
	for _, e in ipairs(ns.Sets.All(sets)) do
		total = total + (e.cost or 0)
		print(string.format("  %s × %d  ≈ %s%s", e.name, e.need, ns.Money(e.cost or 0), e.vendor and ns.T("  [mercante]", "  [vendor]") or ""))
		if e.set then print("    |cff888888" .. ns.Sets.BuyText(e, true) .. "|r") end
	end
	for _, why in ipairs(sets.why) do print("  |cffff9040" .. why .. "|r") end
	if #ns.Sets.All(sets) == 0 and #sets.why == 0 then print("    " .. ns.TICK .. " " .. ns.T("niente da comprare", "nothing to buy")) end
	print(string.format("  %s %s", ns.T("Totale stimato:", "Estimated total:"), ns.Money(total)))
	print("  |cff888888" .. ns.Sets.GoldText(sets) .. "|r")
end

local function handler(msg)
	msg = msg or ""
	local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
	cmd = (cmd or ""):lower()
	if cmd == "" or cmd == "terminal" then
		-- The terminal: everything the app worked out, in one window.
		ns.Terminal.Toggle()
	elseif cmd == "help" or cmd == "aiuto" then
		help((rest or ""):lower() == "all" or (rest or ""):lower() == "tutti")
	elseif cmd == "sync" then
		ns.Sync()
	elseif cmd == "minimap" then
		local on = ns.MinimapButton.Toggle()
		ns.Print(on and ns.T("Pulsante sulla minimappa attivo.", "Minimap button on.") or ns.T("Pulsante sulla minimappa nascosto (le opzioni lo riportano).", "Minimap button hidden (the options bring it back)."))
	elseif cmd == "recipes" then
		if ns.RecipeItems then ns.RecipeItems.Print(8) end
	elseif cmd == "guard" then
		local on = ns.Guard and ns.Guard.Toggle()
		ns.Print(on and ns.T("Guardia del venditore attiva: quando pubblichi, ti avviso se il prezzo sembra un'esca, è sotto il mercante o troppo basso.", "Seller's guard on: when you post, I warn you if the price looks like bait, is under the merchant's or too low.")
			or ns.T("Guardia del venditore spenta (le opzioni la riaccendono).", "Seller's guard off (the options turn it back on)."))
	elseif cmd == "rivals" or cmd == "rivali" then
		-- Who sold under your auctions; with a name, a whisper to them in
		-- the chat box, never sent by the addon.
		if ns.Rivals then ns.Rivals.Command(rest) end
	elseif cmd == "autoscan" then
		ns.db.settings.autoScan = ns.db.settings.autoScan == false
		ns.Print(ns.db.settings.autoScan and ns.T("Scansione automatica all'apertura dell'asta attiva.", "Automatic scan when opening the auction house on.") or ns.T("Scansione automatica disattivata: il terminale (Mercato) la fa a mano.", "Automatic scan off: the terminal (Market) scans by hand."))
	elseif cmd == "scan" then
		ns.Scan.Start()
		ns.Print(ns.Scan.status or "")
	elseif cmd == "status" then
		status()
	elseif cmd == "price" then
		price(rest)
	elseif cmd == "shop" then
		shop()
	elseif cmd == "mark" then
		local name, kind = rest:match("^(.-)%s+%[(%w+)%]$")
		ns.Mark(name or rest, kind)
	elseif cmd == "go" or cmd == "vai" then
		if ns.Places then ns.Places.Command(rest) end
	elseif cmd == "farm" then
		if ns.World then ns.World.Farm(rest) end
	elseif cmd == "about" or cmd == "info" then
		if ns.World then ns.World.About() end
	elseif cmd == "close" or cmd == "chiudi" then
		if ns.Windows then ns.Windows.CloseAll() end
	elseif cmd == "version" or cmd == "versione" then
		if ns.Updates then ns.Updates.Report() end
	elseif cmd == "route" then
		local arg = rest:lower()
		if arg == "clear" then
			ns.ClearRoute()
		elseif arg == "next" then
			ns.NextPoint()
		elseif arg == "list" then
			ns.ListRoutes()
		else
			ns.ShowRoute(rest)
		end
	elseif cmd == "ruleset" then
		local r = rest:lower()
		if RULESETS[r] then
			ns.db.settings.ruleset = r
			local c = ns.Char()
			ns.Print(ns.T("Ruleset: ", "Ruleset: ") .. tostring(c and c.ruleset))
		else
			ns.Print("/ac ruleset auto|normal|pvp|rp|rp-pvp")
		end
	elseif cmd == "tooltip" then
		ns.db.settings.tooltip = not ns.db.settings.tooltip
		ns.Print(ns.db.settings.tooltip and ns.T("Prezzi nei tooltip attivi.", "Tooltip prices on.") or ns.T("Prezzi nei tooltip disattivati.", "Tooltip prices off."))
	elseif cmd == "ah" then
		local on = ns.AuctionUI.Toggle()
		ns.Print(on and ns.T("Pannello asta attivo.", "Auction panel on.") or ns.T("Pannello asta disattivato.", "Auction panel off."))
	elseif cmd == "hud" then
		local on = ns.Session.Toggle()
		ns.Print(on and ns.T("Prossimo passo attivo (trascinalo dove vuoi).", "Next step on (drag it where you like).") or ns.T("Prossimo passo nascosto: un clic sul pulsante della minimappa lo riporta.", "Next step hidden: a click on the minimap button brings it back."))
	elseif cmd == "panels" or cmd == "pannelli" then
		local on = not ns.PanelsOn()
		ns.db.settings.panels = on or nil
		if on then
			if ns.db.settings.hud == false then ns.db.settings.hud = nil end
			if ns.Session and ns.Session.Show then ns.Session.Show() end
			if AuctionHouseFrame and AuctionHouseFrame.IsShown and AuctionHouseFrame:IsShown() and ns.AuctionUI then ns.AuctionUI.Show() end
			if ns.CraftQueue and ns.CraftQueue.open and ns.CraftQueue.Show then ns.CraftQueue.Show() end
		else
			if ns.Session and ns.Session.frame then ns.Session.frame:Hide() end
			if ns.AuctionUI and ns.AuctionUI.frame then ns.AuctionUI.frame:Hide() end
			if ns.CraftQueue and ns.CraftQueue.frame then ns.CraftQueue.frame:Hide() end
		end
		ns.Print(on and ns.T("Pannelli attivi: Prossimo passo, Pannello asta e Pannello professione si aprono da soli.", "Panels on: Next step, the Auction panel and the Profession panel open by themselves.")
			or ns.T("Pannelli spenti: tutto è nelle finestre del gioco. Il terminale resta sul clic destro della minimappa e /ac.", "Panels off: everything is in the game's own windows. The terminal stays on the minimap's right click and /ac."))
	elseif cmd == "level" then
		-- How sure the path's shopping list is to be enough: the average
		-- number of crafts, or what is enough 95 or 99 times in 100.
		local arg = rest:lower()
		local sure = (arg == "99" and 0.99) or ((arg == "media" or arg == "average" or arg == "0") and 0) or 0.95
		ns.db.settings.levelSure = sure
		ns.Print(sure == 0 and ns.T("Spesa del percorso: le creazioni medie (bastano poco più di una volta su due nei tratti non arancioni).", "Path shopping: the average crafts (enough little more than one time in two on stretches that are not orange).")
			or string.format(ns.T("Spesa del percorso: quantità per riuscire %d volte su 100 in ogni tratto.", "Path shopping: quantities to succeed %d times in 100 on every stretch."), math.floor(sure * 100 + 0.5)))
	elseif cmd == "options" or cmd == "opzioni" or cmd == "config" then
		if ns.Options and ns.Options.Open() == "none" then
			ns.Print(ns.T("Le opzioni sono in Esc > Opzioni > AddOns > Azeroth Capital.", "The options are in Esc > Options > AddOns > Azeroth Capital."))
		end
	elseif cmd == "windows" then
		ns.Windows.Reset()
		ns.Print(ns.T("Finestre rimesse al loro posto. Ogni pannello si trascina dalla barra del titolo e resta dove lo lasci.", "Windows back in their places. Every panel drags by its title bar and stays where you leave it."))
	elseif cmd == "notices" then
		if not ns.AppData() then
			ns.Print(ns.NeedsApp({ "Gli avvisi sulle tue aste a gioco chiuso", "Notices on your auctions while the game is closed" },
				{ "alla casa d'aste, scheda Aste: un'etichetta rossa dice chi vende sotto di te.", "at the auction house, Auctions tab: a red label says who sells below you." }))
		elseif ns.ShowNotices() == 0 then
			ns.Print(ns.T("Nessun avviso dall'app.", "No notices from the app."))
		end
	elseif cmd == "craft" then
		ns.db.settings.craftPanel = not (ns.PanelsOn() and ns.db.settings.craftPanel ~= false)
		-- Turned on by name: the panels open by themselves again.
		if ns.db.settings.craftPanel then ns.db.settings.panels = true end
		if not ns.db.settings.craftPanel and ns.CraftQueue.frame then ns.CraftQueue.frame:Hide() end
		ns.Print(ns.db.settings.craftPanel and ns.T("Pannello professione attivo.", "Profession panel on.") or ns.T("Pannello professione disattivato.", "Profession panel off."))
	elseif cmd == "pins" then
		local on = ns.MapPins and ns.MapPins.Toggle()
		ns.Print(on and ns.T("Punti e percorsi sulla mappa del mondo attivi.", "Points and routes on the world map on.") or ns.T("Punti e percorsi sulla mappa del mondo nascosti.", "Points and routes on the world map off."))
	elseif cmd == "nodes" then
		ns.db.settings.autoNodes = ns.db.settings.autoNodes == false
		ns.Print(ns.db.settings.autoNodes and ns.T("Registrazione automatica dei nodi di raccolta attiva.", "Automatic gathering node recording on.") or ns.T("Registrazione automatica dei nodi disattivata.", "Automatic node recording off."))
	elseif cmd == "selftest" or cmd == "log" or cmd == "errors" then
		ns.Selftest()
	elseif cmd == "feedback" or cmd == "bug" or cmd == "segnala" then
		ns.ShowFeedback()
	elseif cmd == "discord" then
		ns.ShowDiscord()
	elseif cmd == "lang" then
		local want = (rest or ""):lower()
		if want == "it" or want == "en" then
			ns.db.settings.lang = want
		elseif want == "auto" then
			ns.db.settings.lang = nil
		else
			ns.Print("/ac lang it|en|auto")
			return
		end
		local now = ns.SetLanguage(ns.db.settings.lang)
		ns.Print(ns.T("Lingua: italiano. I pannelli già aperti cambiano al prossimo caricamento.", "Language: English. Panels already open change at the next load.") .. " (" .. now .. ")")
	elseif cmd == "sound" then
		ns.db.settings.alertSound = ns.db.settings.alertSound == false
		ns.Print(ns.db.settings.alertSound and ns.T("Suono degli avvisi attivo.", "Alert sound on.") or ns.T("Suono degli avvisi disattivato.", "Alert sound off."))
	elseif cmd == "ench" or cmd == "enchant" or cmd == "incanti" or cmd == "richieste" then
		-- The enchanting requests: the panel, or the Trade ad written in the
		-- chat box (the player sends it).
		local S = ns.Services
		if not S then return end
		local arg = (rest or ""):lower()
		-- The player's own fee for an enchant: /ac ench fee <enchant> <amount>.
		local sub, more = (rest or ""):match("^(%S*)%s*(.-)$")
		sub = (sub or ""):lower()
		if sub == "fee" or sub == "tariffa" then
			ns.Print(S.FeeCommand(more))
			return
		end
		if arg == "ad" or arg == "annuncio" then
			S.PrepareAd()
			return
		end
		-- The buyer's tab: an enchant to ask for, for any character.
		if arg == "buy" or arg == "cerco" then
			S.Toggle("buyer")
			return
		end
		if S.Toggle() and not S.Enchanter() then
			ns.Print(ns.T("Questo personaggio non ha Incantamento, o non hai ancora aperto la sua finestra: il pannello apre «Cerco un incantamento», il costo di un incantamento e la richiesta pronta per Commercio.",
				"This character has no Enchanting, or its window was never opened: the panel opens on «Looking for an enchant», what an enchant costs and a request ready for Trade."))
		end
	elseif cmd == "vendor" or cmd == "npc" or cmd == "arbitraggio" then
		local V = ns.Vendor
		local arg = (rest or ""):lower()
		if arg == "diag" then
			for _, line in ipairs(V.DiagLines()) do ns.Print(line) end
		elseif arg == "alerts" or arg == "avvisi" then
			ns.Print(V.ToggleAlerts() and ns.T("Avvisi dell'arbitraggio NPC attivi.", "Vendor flipping alerts on.") or ns.T("Avvisi dell'arbitraggio NPC spenti.", "Vendor flipping alerts off."))
		elseif arg == "sound" or arg == "suono" then
			ns.Print(V.ToggleSound() and ns.T("Suono degli avvisi dell'arbitraggio NPC attivo.", "Vendor flipping alert sound on.") or ns.T("Suono degli avvisi dell'arbitraggio NPC spento.", "Vendor flipping alert sound off."))
		elseif arg == "reserve" or arg == "riserva" then
			ns.Print(string.format(ns.T("Riserva di oro: %d%% (non si spende per l'arbitraggio).", "Gold reserve: %d%% (not spent on vendor flips)."), V.CycleReserve()))
		elseif arg == "bags" or arg == "borse" then
			ns.Print(V.ToggleBags() and ns.T("Il piano sta nelle borse libere.", "The plan fits in the free bag slots.") or ns.T("Il piano non guarda le borse (gli acquisti arrivano per posta).", "The plan ignores the bags (purchases arrive by mail)."))
		elseif not ns.Terminal.ShowTab("vendor") then
			return
		end
	elseif cmd == "servizi" or cmd == "services" then
		-- The terminal on its Services tab: the requests now, the week, your
		-- services (/ac ench keeps the panel).
		ns.Terminal.ShowTab("services")
	elseif cmd == "debug" then
		ns.debug = not ns.debug
		ns.Print("debug " .. tostring(ns.debug))
	else
		help()
	end
end

SLASH_AZEROTHCAPITAL1 = "/ac"
SLASH_AZEROTHCAPITAL2 = "/azerothcapital"
SlashCmdList.AZEROTHCAPITAL = function(msg) ns.Safe(handler, msg) end
ns.Command = handler
