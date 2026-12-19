-- Azeroth Capital — slash commands (/ac, /azerothcapital), and the buttons
-- the terminal's Commands tab makes of them (ns.COMMAND_GROUPS). A typed
-- command's long answer goes to the terminal, not the chat (Results.lua).

local _, ns = ...

local RULESETS = { auto = true, normal = true, pvp = true, rp = true, ["rp-pvp"] = true, hardcore = true }

-- Which help the last command printed ("short", "all" or nil): the short
-- help goes to the chat as well as to the terminal.
local lastHelp

-- /ac help: the five commands worth remembering (the rest is in the game's
-- own windows and the options page); /ac help all for every one, under a
-- few headings. Those that work only with the free desktop app say so, and
-- those the options page also switches say that too, so a player learns
-- the page instead of the command.
local function help(all)
	local T = ns.T
	lastHelp = all and "all" or "short"
	if not all then
		ns.Print(T("i comandi da ricordare (il resto è nelle finestre del gioco e nelle opzioni):", "the commands to remember (the rest is in the game's own windows and the options):"))
		print("  /ac — " .. T("il terminale: Oggi, Mercato, Produzione, Vendi, Arbitraggio, Servizi, Comandi", "the terminal: Today, Market, Production, Sell, Vendor flip, Services, Commands"))
		print("  /ac options — " .. T("le opzioni, ognuna con la sua spiegazione", "the options, each with what it does"))
		print("  /ac price <" .. T("oggetto", "item") .. "> — " .. T("prezzo dalla tua scansione", "price from your scan"))
		print("  /ac close — " .. T("chiude tutte le finestre dell'addon; di nuovo, le riapre", "closes every window of the addon; again, reopens them"))
		print("  /ac feedback — " .. T("un problema o un'idea? Il link per scrivercelo e il Discord", "a problem or an idea? The link to tell us, and the Discord"))
		print("  /ac help all — " .. T("tutti i comandi", "every command"))
		return
	end
	local APP = " " .. T("(app)", "(app)")
	local OPT = " " .. T("(anche nelle Opzioni)", "(also in Options)")
	local function heading(it, en) print("|cffd9b866" .. T(it, en) .. "|r") end
	ns.Print(T("tutti i comandi; (app): serve l'app desktop gratuita, ", "every command; (app): needs the free desktop app, ") .. ns.APP_URL)
	print("  /ac — " .. T("apre o chiude il terminale (Oggi, Mercato, Produzione, Vendi, Arbitraggio, Servizi, Comandi: ogni comando come pulsante, la risposta lì e non in chat)",
		"opens or closes the terminal (Today, Market, Production, Sell, Vendor flip, Services, Commands: every command as a button, its answer there and not in the chat)"))
	print("  /ac help — " .. T("i comandi da ricordare; /ac help all: questo elenco", "the commands to remember; /ac help all: this list"))
	print("  /ac options — " .. T("la pagina delle opzioni: ogni interruttore con la sua spiegazione", "the options page: every switch with what it does"))
	heading("Asta", "Auction house")
	print("  /ac scan — " .. T("scansione completa della casa d'aste (alla casa d'aste, una ogni 15 min)", "full auction house scan (at the auction house, one every 15 min)"))
	print("  /ac autoscan — " .. T("scansione da sola quando apri la casa d'aste on/off", "scan by itself when the auction house opens on/off") .. OPT)
	print("  /ac price <" .. T("oggetto", "item") .. "> — " .. T("prezzo dalla tua scansione", "price from your scan"))
	print("  /ac guard — " .. T("il prezzo giusto quando vendi on/off", "the right price when you post on/off") .. OPT)
	print("  /ac sound — " .. T("suono degli avvisi on/off", "alert sound on/off") .. OPT)
	print("  /ac rivals [" .. T("nome", "name") .. "] — " .. T("chi vende sotto le tue aste: quante volte, su cosa, quando; con un nome, un sussurro pronto nella chat (lo mandi tu)", "who sells under your auctions: how often, on what, when; with a name, a whisper ready in the chat box (you send it)"))
	print("  /ac ah — " .. T("Pannello asta on/off", "Auction panel on/off"))
	print("  /ac vendor [diag|alerts|sound|reserve|bags] — " .. T("arbitraggio NPC: la lista, i numeri dell'ultima scansione, avvisi on/off, suono on/off, riserva di oro, limite alle borse (avvisi e suono anche nelle Opzioni)",
		"vendor flipping: the list, the last scan's numbers, alerts on/off, sound on/off, gold reserve, bag limit (alerts and sound also in Options)"))
	print("  /ac notices — " .. T("avvisi dell'app sulle tue aste", "the app's notices on your auctions") .. APP)
	heading("Professioni", "Professions")
	print("  /ac craft — " .. T("Pannello professione on/off", "Profession panel on/off"))
	print("  /ac level <" .. T("media", "average") .. "|95|99> — " .. T("quanto è sicura la spesa del percorso: la media, o quanto basta 95 o 99 volte su 100", "how sure the path's shopping is: the average, or what is enough 95 or 99 times in 100") .. OPT)
	print("  /ac shop — " .. T("lista della spesa del piano", "the plan's shopping list") .. APP)
	print("  /ac recipes — " .. T("ricette in vendita che si ripagano per le tue professioni", "recipes on sale that pay for themselves for your professions") .. APP)
	heading("Mondo", "World")
	print("  /ac go <" .. T("nome|zona|banca|posta|asta|mercante|istruttore", "name|zone|bank|mail|auction|merchant|trainer") .. "> — " .. T("ti porta al luogo con TomTom (o il segnalino della mappa)", "takes you to the place with TomTom (or the map pin)"))
	print("  /ac farm [n] — " .. T("i 5 posti migliori dove farmare al tuo livello qui e nelle zone vicine; con n ti porta al posto n", "the 5 best spots to farm at your level here and in the nearby zones; with n takes you to spot n"))
	print("  /ac mark <" .. T("nome", "name") .. "> [" .. T("tipo", "type") .. "] — " .. T("segna la tua posizione sulla mappa", "marks your position on the map"))
	print("  /ac pins — " .. T("punti e percorsi sulla mappa del mondo on/off", "points and routes on the world map on/off") .. OPT)
	print("  /ac nodes — " .. T("segna da sola i nodi di raccolta on/off", "records gathering nodes by itself on/off") .. OPT)
	print("  /ac route [zona|next|clear|list] — " .. T("percorso di raccolta (TomTom o segnalino della mappa)", "gathering route (TomTom or map pin)") .. APP)
	heading("Incantamenti", "Enchanting")
	print("  /ac ench — " .. T("le richieste di incantamento dalla chat: chi chiede, materiali, prezzo e risposta pronta; /ac ench ad: l'annuncio per Commercio; /ac ench cerco: cerchi un incantamento, il costo, chi lo offre e la richiesta pronta; /ac ench tariffa <incantamento> <importo>: la tua tariffa (vuoto o 0 la toglie)",
		"enchanting requests from chat: who asks, materials, price and a reply ready; /ac ench ad: the ad for Trade; /ac ench buy: looking for an enchant, its cost, who offers it and a request ready; /ac ench fee <enchant> <amount>: your fee (empty or 0 clears it)"))
	print("  /ac " .. T("servizi", "services") .. " — " .. T("il terminale sulla scheda Servizi: le richieste di incantamento adesso, la settimana contata, i tuoi servizi",
		"the terminal on its Services tab: the enchanting requests now, the week counted, your services"))
	heading("Addon", "Addon")
	print("  /ac start — " .. T("i quattro passi per cominciare, fino alla tua prima opportunità (anche: Maiusc+clic sul pulsante della minimappa)",
		"the four steps to start, up to your first opportunity (also: Shift-click on the minimap button)"))
	print("  /ac panels — " .. T("i pannelli dell'addon si aprono da soli on/off (spenti di base)", "the addon's panels open by themselves on/off (off by default)") .. OPT)
	print("  /ac tooltip — " .. T("cosa fare nei tooltip on/off", "what to do in tooltips on/off") .. OPT)
	print("  /ac minimap — " .. T("pulsante sulla minimappa on/off", "minimap button on/off") .. OPT)
	print("  /ac hud — " .. T("apre o chiude Oggi, con il prossimo passo in cima (anche: clic sul pulsante della minimappa); con i pannelli accesi, la scheda Prossimo passo",
		"opens or closes Today, with the next step at the top (also: a click on the minimap button); with the panels on, the Next step card"))
	print("  /ac windows — " .. T("rimette al loro posto le finestre spostate", "puts the windows you moved back in their places"))
	print("  /ac close — " .. T("chiude tutte le finestre dell'addon, di nuovo le riapre (anche un tasto: Opzioni del gioco › Tasti rapidi › AddOn)", "closes every window of the addon, again reopens them (a key too: the game's Options › Keybindings › AddOns)"))
	print("  /ac lang <" .. ns.Options.LanguageUsage() .. "> — " .. T("lingua dell'addon (automatica: quella dell'app se c'è, se no quella del gioco)", "addon language (automatic: the app's if there is one, else the game's)") .. OPT)
	print("  /ac ruleset <auto|normal|pvp|rp|rp-pvp> — " .. T("il tipo di reame, se non riconosciuto", "the realm type, if not detected"))
	print("  /ac status — " .. T("cosa è stato registrato", "what has been recorded"))
	print("  /ac selftest — " .. T("verifica l'addon e mostra gli errori registrati, in una finestra da copiare", "checks the addon and shows the errors recorded, in a window to copy"))
	print("  /ac perf [reset] — " .. T("quanto costa l'addon: memoria, tempi del suo lavoro, processore; reset azzera i conteggi", "what the addon costs: memory, the time of its work, CPU; reset zeroes the counts"))
	print("  /ac feedback — " .. T("un problema o un'idea: il link della pagina per scrivercelo (con versione e client) e il Discord, da copiare", "a problem or an idea: the link of the page to tell us (with version and client) and the Discord, to copy"))
	print("  /ac discord — " .. T("il link d'invito al Discord di Azeroth Capital, da copiare", "the invite to the Azeroth Capital Discord, to copy"))
	print("  /ac about — " .. T("versione e da dove vengono i dati", "version and where the data comes from"))
	print("  /ac version — " .. T("questa versione e se ne è uscita una nuova (dall'app o da chi usa l'addon in gilda e nel gruppo)", "this version and whether a newer one is out (from the app or from players using the addon in the guild and the group)"))
	print("  /ac sync — " .. T("scambia i dati con l'app (salva e ricarica)", "exchanges data with the app (saves and reloads)") .. APP)
end

-- A switch of the options page flipped by its command, which answers in
-- the page's words («Cosa fare nei tooltip: acceso»), so what the player
-- reads in chat is what the page calls it. `hint`: said only when turned
-- off, for a switch that hides the way back.
local function switch(key, hint)
	local O = ns.Options
	if not O then return end
	local on = O.Toggle(key)
	ns.Print(O.Said(key) .. ((not on and hint) and (". " .. hint) or ""))
	return on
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
	elseif cmd == "start" or cmd == "inizia" then
		-- The welcome's four steps (Welcome.lua), whatever its state.
		if ns.Welcome then ns.Welcome.Show(true) end
	elseif cmd == "sync" then
		ns.Sync()
	elseif cmd == "minimap" then
		switch("minimap", ns.T("Lo riaccendi in /ac options", "/ac options brings it back"))
	elseif cmd == "recipes" then
		if ns.RecipeItems then ns.RecipeItems.Print(8) end
	elseif cmd == "guard" then
		switch("guard")
	elseif cmd == "rivals" or cmd == "rivali" then
		-- Who sold under your auctions; with a name, a whisper to them in
		-- the chat box, never sent by the addon.
		if ns.Rivals then ns.Rivals.Command(rest) end
	elseif cmd == "autoscan" then
		switch("autoscan")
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
		switch("tooltip")
	elseif cmd == "ah" then
		local on = ns.AuctionUI.Toggle()
		ns.Print(on and ns.T("Pannello asta attivo.", "Auction panel on.") or ns.T("Pannello asta disattivato.", "Auction panel off."))
	elseif cmd == "hud" then
		-- With the panels off (the default) the home: the terminal on Today,
		-- whose Next line is the step; opened, it says itself what it is.
		-- With them on, the Next step card.
		local on = ns.Session.Toggle()
		if not ns.PanelsOn() then
			if not on and not ns.InCombat() then
				ns.Print(ns.T("Oggi chiuso: un clic sul pulsante della minimappa o /ac hud lo riapre.", "Today closed: a click on the minimap button or /ac hud opens it again."))
			end
		else
			ns.Print(on and ns.T("Scheda Prossimo passo attiva (trascinala dove vuoi).", "Next step card on (drag it where you like).")
				or ns.T("Scheda Prossimo passo nascosta: /ac hud la riporta. Il prossimo passo resta in cima a Oggi, nel terminale.", "Next step card hidden: /ac hud brings it back. The next step stays at the top of Today, in the terminal."))
		end
	elseif cmd == "panels" or cmd == "pannelli" then
		-- Showing and hiding the panels is the switch's own work (Options.lua).
		switch("panels", ns.T("Il terminale resta sul clic destro della minimappa e /ac", "The terminal stays on the minimap's right click and /ac"))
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
		switch("pins")
	elseif cmd == "nodes" then
		switch("nodes")
	elseif cmd == "selftest" or cmd == "log" or cmd == "errors" then
		ns.Selftest()
	elseif cmd == "perf" or cmd == "prestazioni" then
		-- What the addon costs (Perf.lua); reset: measured again from now.
		if (rest or ""):lower() == "reset" or (rest or ""):lower() == "azzera" then
			ns.Perf.Reset()
			ns.Print(ns.T("Conteggi delle prestazioni azzerati: /ac perf più tardi dice quanto è costato da adesso.", "Performance counts reset: /ac perf later tells what it cost from now."))
		else
			ns.Perf.Show()
		end
	elseif cmd == "feedback" or cmd == "bug" or cmd == "segnala" then
		ns.ShowFeedback()
	elseif cmd == "discord" then
		ns.ShowDiscord()
	elseif cmd == "lang" then
		-- The same choice as the options' Language row, stored the same way.
		local want = (rest or ""):lower():gsub("^zh%-(%a%a)$", function(r) return "zh-" .. r:upper() end)
		if want ~= "auto" and not ns.LanguageShipped(want) then
			ns.Print("/ac lang " .. ns.Options.LanguageUsage())
			return
		end
		-- A catalogue's table is kept only for the client's language or the
		-- app's (Locale.lua): another is not chosen, it could not be spoken.
		if want ~= "auto" and not ns.LanguageLoadable(want) then
			ns.Print(string.format(ns.T("%s si carica con il client del gioco in questa lingua, o quando l'app la sceglie.", "%s loads with a game client in this language, or when the app chooses it."), ns.LanguageName(want)))
			return
		end
		ns.Options.SetLanguage(want)
		if want ~= "auto" and ns.Language() ~= want and not ns.pseudo then
			-- Chosen, its table dropped after login: back at the next load.
			ns.Print(string.format(ns.T("%s: dopo /reload.", "%s: after /reload."), ns.LanguageName(want)))
			return
		end
		ns.Print(ns.Options.Said("lang") .. ". " .. ns.T("I pannelli già aperti cambiano al prossimo caricamento.", "Panels already open change at the next load."))
	elseif cmd == "sound" then
		switch("sound")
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
			switch("vendorAlerts")
		elseif arg == "sound" or arg == "suono" then
			switch("vendorSound")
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
	elseif cmd == "debug" and (rest or ""):lower() == "pseudo" then
		-- The pseudo-locale for this session (docs/TRANSLATING.md): every
		-- text that goes through a catalogue shows accented and longer.
		ns.pseudo = not ns.pseudo
		ns.SetPseudo(ns.pseudo)
		ns.Print("pseudo-locale " .. tostring(ns.pseudo))
	elseif cmd == "debug" then
		ns.debug = not ns.debug
		ns.Print("debug " .. tostring(ns.debug))
	else
		help()
	end
end

-- ------------------------------------------------------------ the buttons
-- The terminal's Commands tab (Terminal.lua): every command a click can
-- run, under the headings of /ac help all. Each: `cmd` what it runs (as
-- typed after /ac), `usage` what the button writes small under its name
-- when it takes words ({ it, en }; else `cmd`), `label`, `tip`. A switch:
-- `option` (one of the options page's: its state and its own words on
-- hover) or `on` (its state); it flips by its own command, so a click and
-- the command typed are one thing. `value`: what the button says beside
-- its name (a setting's value). `arg`: an input box, { hint, optional (a
-- click runs it without one) }. `picks`: a short list, each { word, { it,
-- en } }, `state` the word chosen now, `bare` a click on the row runs the
-- command alone. None buys, posts, cancels or sends a chat line: a click
-- here may not (a whisper or an ad is written in the chat box, never sent).

local function option(key) return function() return ns.Options ~= nil and ns.Options.State(key) end end

ns.COMMAND_GROUPS = {
	{ key = "auction", label = { "Asta", "Auction house" }, items = {
		{ cmd = "scan", label = { "Scansiona l'asta", "Scan the auction house" },
			tip = { "Scansione completa della casa d'aste dove sei: legge tutti i prezzi, una ogni 15 minuti circa.", "A full scan of the auction house you stand at: reads every price, one about every 15 minutes." } },
		{ cmd = "autoscan", option = "autoscan", label = { "Scansione da sola", "Scan by itself" } },
		{ cmd = "guard", option = "guard", label = { "Prezzo giusto", "Price check" } },
		{ cmd = "sound", option = "sound", label = { "Suono degli avvisi", "Alert sound" } },
		{ cmd = "ah", label = { "Pannello asta", "Auction panel" }, on = function() return ns.AuctionUI ~= nil and ns.AuctionUI.Enabled() end,
			tip = { "Il pannello dell'addon alla casa d'aste. Acceso, riaccende i pannelli.", "The addon's own panel at the auction house. Turned on, it turns the panels back on." } },
		{ cmd = "notices", label = { "Avvisi dell'app", "The app's notices" },
			tip = { "Gli avvisi dell'app sulle tue aste, dalla sua ultima esportazione (serve l'app).", "The app's notices on your auctions, from its last export (needs the app)." } },
		{ cmd = "vendor", label = { "Arbitraggio NPC", "Vendor flip" },
			tip = { "Il terminale sulla scheda Arbitraggio: le inserzioni sotto il prezzo del mercante.", "The terminal on its Vendor flip tab: listings under the merchant's price." } },
		{ cmd = "vendor diag", label = { "Numeri della scansione", "The scan's numbers" },
			tip = { "Arbitraggio NPC, l'ultima scansione: inserzioni lette, prezzi del mercante noti e mancanti, copertura, richieste ed errori.", "Vendor flipping, the last scan: listings read, merchant prices known and missing, coverage, requests and errors." } },
		{ cmd = "vendor alerts", option = "vendorAlerts", label = { "Avvisi arbitraggio", "Flip alerts" } },
		{ cmd = "vendor sound", option = "vendorSound", label = { "Suono arbitraggio", "Flip sound" } },
		{ cmd = "vendor bags", label = { "Arbitraggio nelle borse", "Flips fit the bags" }, on = function() return ns.Vendor ~= nil and ns.Vendor.BagsOn() end,
			tip = { "Il piano dell'arbitraggio sta nelle borse libere; spento, gli acquisti arrivano per posta.", "The vendor flip plan fits in the free bag slots; off, purchases arrive by mail." } },
		{ cmd = "vendor reserve", label = { "Riserva di oro", "Gold reserve" }, value = function() return ns.Vendor and (ns.Vendor.ReservePct() .. " %") or "" end,
			tip = { "Arbitraggio NPC: l'oro che resta da parte (0, 10, 25, 50 %). Un clic passa al successivo.", "Vendor flipping: the gold kept aside (0, 10, 25, 50 %). A click moves to the next." } },
		{ cmd = "price", usage = { "price <oggetto>", "price <item>" }, label = { "Prezzo di un oggetto", "Price of an item" }, arg = { hint = { "nome, link o ID", "name, link or ID" } },
			tip = { "Il prezzo più basso, il valore di mercato e le vendite al giorno, e da dove vengono (la tua scansione, l'app, Auctionator).", "The lowest price, the market value and sales a day, and where they come from (your scan, the app, Auctionator)." } },
		{ cmd = "rivals", usage = { "rivals [nome]", "rivals [name]" }, label = { "Chi ti batte", "Who undercuts you" }, arg = { hint = { "un nome (facoltativo)", "a name (optional)" }, optional = true },
			tip = { "Chi ha venduto sotto le tue aste negli ultimi 30 giorni: quante volte, su cosa, quando. Con un nome, un sussurro a quel giocatore nella chat: lo scrivi e lo mandi tu.",
				"Who sold under your auctions in the last 30 days: how often, on what, when. With a name, a whisper to that player in the chat box: you write and send it." } },
	} },
	{ key = "professions", label = { "Professioni", "Professions" }, items = {
		{ cmd = "shop", label = { "Lista della spesa", "Shopping list" },
			tip = { "La spesa del piano per set completi, con la creazione di ogni riga; senza l'app, la lista sopra la ricerca della casa d'aste.", "The plan's shopping by complete sets, each line with its craft; without the app, the list over the auction house's search." } },
		{ cmd = "recipes", label = { "Ricette che rendono", "Recipes that pay" },
			tip = { "Le ricette in vendita che si ripagano prima, per le tue professioni (serve l'app).", "Recipes on sale that pay for themselves soonest, for your professions (needs the app)." } },
		{ cmd = "craft", label = { "Pannello professione", "Profession panel" }, on = function() return ns.PanelsOn() and ns.db.settings.craftPanel ~= false end,
			tip = { "Il pannello dell'addon accanto alla professione. Acceso, riaccende i pannelli.", "The addon's own panel beside the profession. Turned on, it turns the panels back on." } },
		{ cmd = "level", label = { "Spesa del percorso", "Path shopping" },
			picks = { { "media", { "media", "average" } }, { "95", { "95 su 100", "95 in 100" } }, { "99", { "99 su 100", "99 in 100" } } },
			state = function()
				local sure = ns.db and ns.db.settings.levelSure
				if sure == 0 then return "media" end
				if sure == 0.99 then return "99" end
				return "95"
			end,
			tip = { "Quanto è sicura la spesa del percorso fino a 300: le creazioni medie, o quanto basta 95 o 99 volte su 100 in ogni tratto.", "How sure the path's shopping to 300 is: the average crafts, or what is enough 95 or 99 times in 100 on every stretch." } },
	} },
	{ key = "world", label = { "Mondo", "World" }, items = {
		{ cmd = "pins", option = "pins", label = { "Punti sulla mappa", "Map points" } },
		{ cmd = "nodes", option = "nodes", label = { "Registra i nodi", "Record nodes" } },
		{ cmd = "farm", usage = { "farm [n]", "farm [n]" }, label = { "Dove farmare", "Where to farm" }, bare = true,
			picks = { { "1", { "1", "1" } }, { "2", { "2", "2" } }, { "3", { "3", "3" } }, { "4", { "4", "4" } }, { "5", { "5", "5" } } },
			tip = { "Un clic: i 5 posti migliori dove farmare al tuo livello, qui e nelle zone vicine, ai prezzi di questa casa d'aste. Un numero: ti porta a quel posto.",
				"A click: the 5 best spots to farm at your level, here and in the nearby zones, at this auction house's prices. A number: takes you to that spot." } },
		{ cmd = "go", usage = { "go <luogo>", "go <place>" }, label = { "Portami a…", "Take me to…" }, arg = { hint = { "nome o zona", "name or zone" } },
			picks = { { "bank", { "banca", "bank" } }, { "mail", { "posta", "mail" } }, { "auction", { "asta", "auction" } }, { "merchant", { "mercante", "merchant" } }, { "trainer", { "istruttore", "trainer" } } },
			tip = { "Il luogo più vicino con TomTom (o il segnalino della mappa). I luoghi si segnano da soli quando ne apri la finestra.", "The nearest place with TomTom (or the map pin). Places are noted by themselves when you open their window." } },
		{ cmd = "mark", usage = { "mark <nome> [tipo]", "mark <name> [type]" }, label = { "Segna qui", "Mark this spot" }, arg = { hint = { "nome [tipo]", "name [type]" } },
			tip = { "Segna la tua posizione sulla mappa con un nome, per esempio Peacebloom [herb].", "Marks where you stand on the map with a name, for example Peacebloom [herb]." } },
		{ cmd = "route", usage = { "route [zona]", "route [zone]" }, label = { "Percorso di raccolta", "Gathering route" }, arg = { hint = { "zona (facoltativa)", "zone (optional)" }, optional = true },
			picks = { { "list", { "elenco", "list" } }, { "next", { "prossimo", "next" } }, { "clear", { "togli", "clear" } } },
			tip = { "Il percorso di raccolta dell'app (serve l'app): con TomTom ogni punto, se no il segnalino della mappa.", "The app's gathering route (needs the app): every point with TomTom, else the map pin." } },
	} },
	{ key = "enchanting", label = { "Incantamenti", "Enchanting" }, items = {
		{ cmd = "ench", label = { "Richieste", "Requests" },
			tip = { "Il pannello delle richieste di incantamento dalla chat: chi chiede, i materiali, il prezzo e la risposta pronta.", "The panel of enchanting requests from chat: who asks, the materials, the price and a reply ready." } },
		{ cmd = "ench ad", label = { "Annuncio per Commercio", "Ad for Trade" },
			tip = { "Scrive l'annuncio dei tuoi incantamenti nella chat: lo mandi tu, con Invio.", "Writes the ad of your enchants in the chat box: you send it, with Enter." } },
		{ cmd = "ench buy", label = { "Cerco un incantamento", "Looking for an enchant" },
			tip = { "Cosa costa un incantamento oggi, chi lo offre e la richiesta pronta per Commercio.", "What an enchant costs today, who offers it and a request ready for Trade." } },
		{ cmd = "servizi", label = { "Scheda Servizi", "Services tab" },
			tip = { "Il terminale sulla scheda Servizi: le richieste adesso, la settimana contata, i tuoi servizi.", "The terminal on its Services tab: the requests now, the week counted, your services." } },
		{ cmd = "ench fee", usage = { "ench fee <incantamento> <importo>", "ench fee <enchant> <amount>" }, label = { "La tua tariffa", "Your fee" }, arg = { hint = { "incantamento importo", "enchant amount" } },
			tip = { "La tua tariffa per un incantamento che sai fare, per nome, parte del nome o link (crusader 3g). Senza importo, o 0, la togli.", "Your fee for an enchant you know, by its name, part of it or its link (crusader 3g). No amount, or 0, clears it." } },
	} },
	{ key = "addon", label = { "Addon", "Addon" }, items = {
		{ cmd = "start", label = { "Per cominciare", "To start" },
			tip = { "I quattro passi per cominciare: il personaggio, le professioni, la casa d'aste e la tua prima opportunità, con il pulsante che la avvia.",
				"The four steps to start: your character, your professions, the auction house and your first opportunity, with the button that starts it." } },
		{ cmd = "status", label = { "Cosa è registrato", "What is recorded" },
			tip = { "Borse, banca, posta, aste e ricette registrate, e quando; i dati dall'app.", "Bags, bank, mail, auctions and recipes recorded, and when; the app's data." } },
		{ cmd = "version", label = { "Versione", "Version" },
			tip = { "Questa versione, e se ne è uscita una nuova.", "This version, and whether a newer one is out." } },
		{ cmd = "about", label = { "Informazioni", "About" },
			tip = { "La versione e da dove vengono i dati.", "The version and where the data comes from." } },
		{ cmd = "selftest", label = { "Autodiagnosi", "Self-test" },
			tip = { "Verifica l'addon e mostra gli errori registrati, in una finestra da copiare.", "Checks the addon and shows the errors recorded, in a window to copy." } },
		{ cmd = "perf", label = { "Prestazioni", "Performance" },
			tip = { "Quanto costa l'addon: la sua memoria, il tempo del suo lavoro più pesante, il processore se lo misuri. Salvato anche per l'app.", "What the addon costs: its memory, the time of its heaviest work, the CPU if you measure it. Also saved for the app." } },
		{ cmd = "feedback", label = { "Problema o idea", "Problem or idea" },
			tip = { "Il link della pagina per scrivercelo (con versione e client) e il Discord, da copiare.", "The link of the page to tell us (with version and client) and the Discord, to copy." } },
		{ cmd = "discord", label = { "Discord", "Discord" }, tip = { "L'invito al Discord di Azeroth Capital, da copiare.", "The invite to the Azeroth Capital Discord, to copy." } },
		{ cmd = "options", label = { "Opzioni", "Options" }, tip = { "La pagina delle opzioni, ogni interruttore con la sua spiegazione.", "The options page, every switch with what it does." } },
		{ cmd = "hud", label = { "Prossimo passo", "Next step" },
			tip = { "Oggi, con il prossimo passo in cima; con i pannelli accesi, la scheda Prossimo passo.", "Today, with the next step at the top; with the panels on, the Next step card." } },
		{ cmd = "windows", label = { "Rimetti le finestre", "Reset the windows" },
			tip = { "Rimette al loro posto le finestre spostate, e il terminale alla sua misura.", "Puts the windows you moved back in their places, and the terminal at its size." } },
		{ cmd = "close", label = { "Chiudi tutto", "Close everything" },
			tip = { "Chiude tutte le finestre dell'addon; di nuovo, le riapre.", "Closes every window of the addon; again, reopens them." } },
		{ cmd = "sync", label = { "Sincronizza con l'app", "Sync with the app" },
			tip = { "Salva e ricarica il gioco per scambiare i dati con l'app desktop (facoltativa).", "Saves and reloads the game to exchange data with the desktop app (optional)." } },
		{ cmd = "help", label = { "Comandi da ricordare", "Commands to remember" }, tip = { "I cinque comandi da ricordare.", "The five commands to remember." } },
		{ cmd = "help all", label = { "Tutti i comandi", "Every command" }, tip = { "Ogni comando, sotto i suoi titoli.", "Every command, under its headings." } },
		{ cmd = "panels", option = "panels", label = { "Pannelli", "Panels" } },
		{ cmd = "tooltip", option = "tooltip", label = { "Consigli nei tooltip", "Tooltip advice" } },
		{ cmd = "minimap", option = "minimap", label = { "Pulsante minimappa", "Minimap button" } },
		{ cmd = "lang", label = { "Lingua", "Language" },
			-- Italiano, English, each catalogue the addon can load, automatic.
			picks = (function()
				local out = {}
				for _, code in ipairs(ns.LanguageCodes()) do
					if ns.LanguageLoadable(code) then out[#out + 1] = { code, { ns.LanguageName(code), ns.LanguageName(code) } } end
				end
				out[#out + 1] = { "auto", { "automatica", "automatic" } }
				return out
			end)(),
			state = function() return ns.Options and ns.Options.Language() or "auto" end,
			tip = { "La lingua dell'addon. Automatica: quella dell'app se c'è, se no quella del gioco. I pannelli già aperti cambiano al prossimo caricamento.",
				"The addon's language. Automatic: the app's if there is one, else the game's. Panels already open change at the next load." } },
		{ cmd = "ruleset", label = { "Tipo di reame", "Realm type" },
			picks = { { "auto", { "auto", "auto" } }, { "normal", { "normal", "normal" } }, { "pvp", { "pvp", "pvp" } }, { "rp", { "rp", "rp" } }, { "rp-pvp", { "rp-pvp", "rp-pvp" } } },
			state = function() return ns.db and ns.db.settings.ruleset or "auto" end,
			tip = { "Il tipo di reame, se l'addon non lo riconosce da solo.", "The realm type, if the addon does not detect it by itself." } },
	} },
}
for _, g in ipairs(ns.COMMAND_GROUPS) do
	for _, e in ipairs(g.items) do
		e.on = e.on or (e.option and option(e.option)) or nil
		if e.option and ns.Options then
			-- The options page's own words on hover.
			e.tipFn = function() local _, body = ns.Options.Tip(e.option) return body end
		end
	end
end

-- Other words for the same command (the Italian ones, the old ones).
local SAME = {
	aiuto = "help", tutti = "all", rivali = "rivals", vai = "go", chiudi = "close", versione = "version", info = "about",
	opzioni = "options", config = "options", pannelli = "panels", npc = "vendor", arbitraggio = "vendor", avvisi = "alerts",
	suono = "sound", riserva = "reserve", borse = "bags", enchant = "ench", incanti = "ench", richieste = "ench",
	services = "servizi", bug = "feedback", segnala = "feedback", log = "selftest", errors = "selftest", prestazioni = "perf",
	cerco = "buy", annuncio = "ad", tariffa = "fee", inizia = "start",
}

-- The name of what a typed command answers, for its result's title: the
-- button's own label («Cosa è registrato» for /ac status), nil for a
-- command with no button.
function ns.CommandTitle(msg)
	local words = {}
	for w in tostring(msg or ""):lower():gmatch("%S+") do words[#words + 1] = SAME[w] or w end
	if #words == 0 then return nil end
	local best, length
	for _, g in ipairs(ns.COMMAND_GROUPS) do
		for _, e in ipairs(g.items) do
			local mine = {}
			for w in e.cmd:gmatch("%S+") do mine[#mine + 1] = w end
			local match = #mine <= #words
			for i, w in ipairs(mine) do
				if words[i] ~= w then match = false end
			end
			if match and (not length or #mine > length) then best, length = e, #mine end
		end
	end
	return best and ns.T(best.label[1], best.label[2]) or nil
end

-- ------------------------------------------------------------ typed
-- What the player types: its answer caught (Results.lua). Three lines or
-- more go to the terminal's Commands tab (in combat, where the terminal
-- stays closed, a window of their own) and nothing to the chat, where
-- Trade would bury them; the short help goes to the chat too, where
-- players expect it. A shorter answer stays in the chat, and is in the
-- tab's history as well. An error is always said in the chat.
local function typed(msg)
	local R = ns.Results
	if not R then return handler(msg) end
	lastHelp = nil
	local result = R.Run(msg)
	if not result then return end
	-- A word it does not know answers with the short help: titled so.
	if lastHelp == "short" and result.title == "/ac " .. result.cmd then
		result.title = ns.CommandTitle("help")
		R.Changed()
	end
	if #result.lines < R.LONG then
		R.Echo(result)
		return
	end
	if not R.Present() or lastHelp == "short" then
		-- (no window could open: the chat, as before)
		R.Echo(result)
	elseif result.error then
		R.Echo(result, true)
	end
end

SLASH_AZEROTHCAPITAL1 = "/ac"
SLASH_AZEROTHCAPITAL2 = "/azerothcapital"
SlashCmdList.AZEROTHCAPITAL = function(msg) ns.Safe(typed, msg) end
-- The commands as such: what each prints goes to the chat (the options
-- page's buttons, the Commands tab through Results.lua).
ns.Command = handler
ns.Typed = typed

-- The last file of the addon: its files are loaded (Perf.lua).
if ns.Perf then ns.Perf.FilesLoaded() end
