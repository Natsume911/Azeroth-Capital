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
		print("  /ac — " .. T("la finestra di Azeroth Capital: Oggi, Mercato, Professioni, Compravendita, Artigiani", "the Azeroth Capital window: Today, Market, Professions, Trade, Crafters"))
		print("  /ac options — " .. T("le opzioni, ognuna con la sua spiegazione; da lì, ogni comando come pulsante", "the options, each with what it does; from there, every command as a button"))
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
	print("  /ac — " .. T("apre o chiude la finestra di Azeroth Capital (Oggi, Mercato, Professioni, Compravendita, Artigiani; dalle opzioni, ogni comando come pulsante, con la risposta lì e non in chat)",
		"opens or closes the Azeroth Capital window (Today, Market, Professions, Trade, Crafters; from the options, every command as a button, its answer there and not in the chat)"))
	print("  /ac help — " .. T("i comandi da ricordare; /ac help all: questo elenco", "the commands to remember; /ac help all: this list"))
	print("  /ac options — " .. T("la pagina delle opzioni: ogni interruttore con la sua spiegazione", "the options page: every switch with what it does"))
	heading("Asta", "Auction house")
	print("  /ac scan — " .. T("scansione completa della casa d'aste (alla casa d'aste, una ogni 15 min)", "full auction house scan (at the auction house, one every 15 min)"))
	print("  /ac autoscan — " .. T("scansione da sola quando apri la casa d'aste on/off", "scan by itself when the auction house opens on/off") .. OPT)
	print("  /ac price <" .. T("oggetto", "item") .. "> — " .. T("prezzo dalla tua scansione", "price from your scan"))
	print("  /ac guard — " .. T("il prezzo giusto quando vendi on/off", "the right price when you post on/off") .. OPT)
	print("  /ac keep [" .. T("oggetto", "item") .. "] — " .. T("lo tieni: la lista di vendita, gli angoli verdi e il tasto Prossimo passo non lo propongono più; senza oggetto, quelli che tieni; /ac unkeep <oggetto> lo ripropone",
		"you keep it: the sell list, the green corners and the Next step key no longer offer it; with no item, what you keep; /ac unkeep <item> offers it again"))
	print("  /ac never [" .. T("oggetto", "item") .. "] — " .. T("mai più proposto, né da comprare né da vendere né da creare; di nuovo, lo ripropone; senza oggetto, l'elenco",
		"never offered again, to buy, to sell or to make; once more, offered again; with no item, the list"))
	print("  /ac sound — " .. T("suono degli avvisi on/off", "alert sound on/off") .. OPT)
	print("  /ac rivals [" .. T("nome", "name") .. "] — " .. T("chi vende sotto le tue aste: quante volte, su cosa, quando; con un nome, un sussurro pronto nella chat (lo mandi tu)", "who sells under your auctions: how often, on what, when; with a name, a whisper ready in the chat box (you send it)"))
	print("  /ac vendor [diag|alerts|sound|reserve|bags] — " .. T("sotto il prezzo del mercante: la lista, i numeri dell'ultima scansione, avvisi on/off, suono on/off, riserva di oro, limite alle borse (avvisi e suono anche nelle Opzioni)",
		"under merchant price: the list, the last scan's numbers, alerts on/off, sound on/off, gold reserve, bag limit (alerts and sound also in Options)"))
	print("  /ac gold — " .. T("il tuo oro: da dove viene e dove va, giorno per giorno, quello che hai venduto e quanto ci hai guadagnato", "your gold: where it comes from and goes, day by day, what you sold and what you gained"))
	print("  /ac notices — " .. T("avvisi dell'app sulle tue aste", "the app's notices on your auctions") .. APP)
	heading("Professioni", "Professions")
	print("  /ac level <" .. T("media", "average") .. "|95|99> — " .. T("quanto è sicura la spesa del percorso: la media, o quanto basta 95 o 99 volte su 100", "how sure the path's shopping is: the average, or what is enough 95 or 99 times in 100") .. OPT)
	print("  /ac shop — " .. T("lista della spesa del piano", "the plan's shopping list") .. APP)
	print("  /ac again — " .. T("rifai quello che hai venduto e che rende ancora: le ricette nella lista della spesa, seguite fino alla vendita", "make again what you sold that still pays: its recipes on the shopping list, followed to the sale"))
	print("  /ac recipes — " .. T("ricette in vendita che si ripagano per le tue professioni", "recipes on sale that pay for themselves for your professions") .. APP)
	print("  /ac recipes all — " .. T("tutte le ricette del gioco: quanto rendono e dove si imparano; al posto di «tutte», una professione o un nome da cercare",
		"every recipe of the game: what it earns and where it is learned; instead of \"all\", a profession or a name to search"))
	print("  /ac crates [writs|rewards] — " .. T("le casse dal Favore più economico, le commesse per quello che costano e pagano, le ricette che compri col Favore; il pulsante apre la mappa sul posto",
		"the crates from the cheapest Favor, the writs by what they cost and pay, the recipes Favor buys; the button opens the map on the place"))
	print("  /ac quests [mine] — " .. T("la merce d'asta che le missioni chiedono, prima quella che sai creare con guadagno; con «mie» le missioni che puoi fare e quello che ti manca",
		"the auction goods quests ask for, first those that pay when you make them; with \"mine\" the quests you can do and what you lack"))
	print("  /ac export — " .. T("la scheda del personaggio da copiare: professioni, ogni ricetta con costo, profitto e vendite al giorno, tempi di ricarica, aste, vendite; senza il tuo nome", "the character's sheet to copy: professions, every recipe with cost, profit and sales a day, cooldowns, auctions, sales; without your name"))
	heading("Mondo", "World")
	print("  /ac go <" .. T("nome|zona|banca|posta|asta|mercante|istruttore", "name|zone|bank|mail|auction|merchant|trainer") .. "> — " .. T("ti porta al luogo con TomTom (o il segnalino della mappa)", "takes you to the place with TomTom (or the map pin)"))
	print("  /ac farm [n] — " .. T("i 5 posti migliori dove farmare al tuo livello qui e nelle zone vicine; con n ti porta al posto n", "the 5 best spots to farm at your level here and in the nearby zones; with n takes you to spot n"))
	print("  /ac mark <" .. T("nome", "name") .. "> [" .. T("tipo", "type") .. "] — " .. T("segna la tua posizione sulla mappa", "marks your position on the map"))
	print("  /ac pins — " .. T("punti e percorsi sulla mappa del mondo on/off", "points and routes on the world map on/off") .. OPT)
	print("  /ac nodes — " .. T("segna da sola i nodi di raccolta on/off", "records gathering nodes by itself on/off") .. OPT)
	print("  /ac route [zona|next|clear|list] — " .. T("percorso di raccolta (TomTom o segnalino della mappa)", "gathering route (TomTom or map pin)") .. APP)
	heading("Servizi", "Services")
	print("  /ac ench — " .. T("le richieste di incantamento dalla chat: chi chiede, materiali, prezzo e risposta pronta; /ac ench ad: l'annuncio per Commercio; /ac ench cerco: cerchi un incantamento, il costo, chi lo offre e la richiesta pronta; /ac ench tariffa <incantamento> <importo>: la tua tariffa (vuoto o 0 la toglie)",
		"enchanting requests from chat: who asks, materials, price and a reply ready; /ac ench ad: the ad for Trade; /ac ench buy: looking for an enchant, its cost, who offers it and a request ready; /ac ench fee <enchant> <amount>: your fee (empty or 0 clears it)"))
	print("  /ac " .. T("servizi", "services") .. " — " .. T("la scheda Servizi: le richieste di incantamento adesso, la settimana contata, i tuoi servizi",
		"the Services tab: the enchanting requests now, the week counted, your services"))
	print("  /ac crafters [" .. T("oggetto", "item") .. "] — " .. T("chi sa creare una cosa, quanto valgono i materiali e a quanto si compra già fatta; la richiesta e il sussurro pronti nella chat (li mandi tu)",
		"who can make a thing, what its materials are worth and what it costs already made; the request and the whisper ready in the chat box (you send them)"))
	print("  /ac network [on|off|status] — " .. T("chi ha questo addon si trova da solo: chi è in linea e sa fare ciò che cerchi. Spenta finché non la accendi", "players with this addon find each other: who is online and can make what you need. Off until you turn it on"))
	print("  /ac chat — " .. T("la finestra della rete: la chat di chi ha questo addon, e i tuoi ordini", "the network's window: the chat of those with this addon, and your orders"))
	heading("Addon", "Addon")
	print("  /ac start — " .. T("apre Oggi: i passi per cominciare finché non ci sono prezzi, poi cosa fare adesso", "opens Today: the steps to start while there are no prices, then what to do now"))
	print("  /ac tooltip — " .. T("cosa fare nei tooltip on/off", "what to do in tooltips on/off") .. OPT)
	print("  /ac minimap — " .. T("pulsante sulla minimappa on/off", "minimap button on/off") .. OPT)
	print("  /ac today — " .. T("apre o chiude Oggi, con la mossa migliore in cima (anche: /ac oggi, o un clic sul pulsante della minimappa)",
		"opens or closes Today, with the best move at the top (also: a click on the minimap button)"))
	print("  /ac hud — " .. T("la barra del prossimo passo sullo schermo on/off", "the next-step bar on screen on/off") .. OPT)
	print("  /ac theme [classic|obsidian] — " .. T("lo stile delle finestre dell'addon: Obsidian (scuro e oro) o Classico (le cornici del gioco)", "the style of the addon's windows: Obsidian (dark and gold) or Classic (the game's own frames)") .. OPT)
	print("  /ac windows — " .. T("rimette al loro posto le finestre spostate", "puts the windows you moved back in their places"))
	print("  /ac close — " .. T("chiude tutte le finestre dell'addon, di nuovo le riapre (anche un tasto: Opzioni del gioco › Tasti rapidi › AddOn)", "closes every window of the addon, again reopens them (a key too: the game's Options › Keybindings › AddOns)"))
	print("  /ac lang <" .. ns.Options.LanguageUsage() .. "> — " .. T("lingua dell'addon (automatica: quella dell'app se c'è, se no quella del gioco)", "addon language (automatic: the app's if there is one, else the game's)") .. OPT)
	print("  /ac ruleset <auto|normal|pvp|rp|rp-pvp> — " .. T("il tipo di reame, se non riconosciuto", "the realm type, if not detected"))
	print("  /ac status — " .. T("cosa è stato registrato", "what has been recorded"))
	print("  /ac selftest — " .. T("verifica l'addon e mostra gli errori registrati, in una finestra da copiare", "checks the addon and shows the errors recorded, in a window to copy"))
	print("  /ac check — " .. T("il controllo completo: ogni pagina, i conti sui tuoi dati, cosa l'addon tocca nel gioco, in un testo da copiare", "the full check: every page, the sums on your data, what the addon touches in the game, in one text to copy"))
	print("  /ac perf [reset] — " .. T("quanto costa l'addon: memoria, tempi del suo lavoro, processore; reset azzera i conteggi", "what the addon costs: memory, the time of its work, CPU; reset zeroes the counts"))
	print("  /ac feedback — " .. T("un problema o un'idea: il link della pagina per scrivercelo (con versione e client) e il Discord, da copiare", "a problem or an idea: the link of the page to tell us (with version and client) and the Discord, to copy"))
	print("  /ac share — " .. T("i tuoi risultati della settimana, senza nomi, da copiare e inviare tu su azerothcapital.com/it/share", "your week's results, with no names, to copy and send yourself on azerothcapital.com/share"))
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
	local d = ns.AppFile()
	if d then
		local n = 0
		for _ in pairs(d.prices) do n = n + 1 end
		-- The market in the player's words (Scan.lua S.MarketText).
		local market = ns.Scan and ns.Scan.MarketText and ns.Scan.MarketText(d.market) or tostring(d.market)
		print(string.format("  %s: %d %s, %s %s", ns.T("Dati dall'app", "App data"), n, ns.T("prezzi", "prices"), market, age(ns.AppPriced(d))))
	else
		print("  " .. ns.T("App: non collegata (facoltativa)", "App: not connected (optional)"))
	end
	if ns.lastError then print("  |cffff5555" .. ns.lastError .. "|r") end
end

-- /ac price <link, ID or name>: the item's name, its prices and where they
-- come from (your scan, the app, Auctionator, the starting prices).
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
	-- A starting price: what it usually sold for, not what one asks today.
	if source == "pack" then
		local line = ns.SalesLine(id, sold)
		ns.Print(string.format(ns.T("%s: di solito %s · %s", "%s: usually %s · %s"), name, ns.Money(min), ns.Pack.SourceText()) .. (line and (" · " .. line) or ""))
		return
	end
	local from = (source == "scan" and ns.Scan and ns.Scan.AgeText and string.format(ns.T("dalla tua %s", "from your %s"), ns.Scan.AgeText() or ns.T("scansione", "scan")))
		or (source == "auctionator" and ns.T("da Auctionator", "from Auctionator"))
		or (source == "app" and ns.T("dall'app", "from the app")) or nil
	ns.Print(string.format("%s: %s %s · %s %s%s%s", name, ns.T("minimo", "lowest"), ns.Money(min), ns.T("mercato", "market"), ns.Money(market),
		sold and string.format(" · %.1f %s", sold, ns.T("venduti al giorno", "sold a day")) or "", from and (" (" .. from .. ")") or ""))
end

-- /ac keep [item], /ac unkeep <item>: what the player keeps, never offered
-- for sale (NativeAuction.lua A.Keep); with no item, the list. What is never
-- to be offered at all is Never.lua's (/ac never).
local function keep(arg, on)
	local A = ns.NativeAuction
	if not (A and A.Keep) then return end
	local T = ns.T
	local id = arg and arg ~= "" and ns.Terminal and ns.Terminal.Find and ns.Terminal.Find(arg) or nil
	if not (arg and arg ~= "") then
		if not on then
			ns.Print(T("Uso: /ac unkeep <oggetto, link o ID>", "Usage: /ac unkeep <item, link or ID>"))
			return
		end
		local items = A.KeptItems()
		if #items == 0 then
			ns.Print(T("Non tieni niente: tutto quello che rende può esserti proposto. /ac keep <oggetto> per tenerne uno.", "You keep nothing: whatever pays can be offered. /ac keep <item> keeps one."))
			return
		end
		local names = {}
		for _, i in ipairs(items) do names[#names + 1] = A.ItemName(i) end
		ns.Print(T("Tieni, mai proposti per la vendita: ", "You keep, never offered for sale: ") .. table.concat(names, ", ") .. ". " .. T("/ac unkeep <oggetto> lo ripropone.", "/ac unkeep <item> offers it again."))
		return
	end
	if not id then
		ns.Print(string.format(T("Non trovo «%s»: scrivi il nome come nel gioco, il suo link o il suo ID.", "“%s” not found: type its name as the game writes it, its link or its ID."), ns.Plain(arg)))
		return
	end
	local name = A.ItemName(id)
	if on then
		A.Keep(id, true)
		ns.Print(string.format(T("«%s»: lo tieni, non te lo propongo più per la vendita. /ac unkeep lo ripropone.", "“%s”: you keep it, no longer offered for sale. /ac unkeep offers it again."), name))
	elseif A.Kept(id) then
		A.Keep(id, false)
		if ns.Never and ns.Never.Is(id) then ns.Never.Set(id, false) end
		ns.Print(string.format(T("«%s»: di nuovo proposto per la vendita, quando rende.", "“%s”: offered for sale again, when it pays."), name))
	else
		ns.Print(string.format(T("«%s» non è tra quelli che tieni.", "“%s” is not among what you keep."), name))
	end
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
		-- The welcome (Welcome.lua): Today, with its steps while there is no price.
		if ns.Welcome then ns.Welcome.Show(true) end
	elseif cmd == "sync" then
		ns.Sync()
	elseif cmd == "minimap" then
		switch("minimap", ns.T("Lo riaccendi in /ac options", "/ac options brings it back"))
	elseif cmd == "recipes" or cmd == "ricette" then
		-- Alone: those on sale that pay for themselves; with a word, the
		-- page of every recipe, on a profession or on what is searched.
		local word = (rest or ""):lower()
		if word == "" then
			if ns.RecipeItems then ns.RecipeItems.Print(8) end
		elseif not ns.Waits("RecipesUI") then
			ns.RecipesUI.Show((word == "all" or word == "tutte") and "" or rest)
		end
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
	elseif cmd == "keep" or cmd == "tieni" then
		keep(rest, true)
	elseif cmd == "unkeep" then
		keep(rest, false)
	elseif cmd == "never" or cmd == "mai" then
		if ns.Never then ns.Never.Command(rest) end
	elseif cmd == "shop" then
		shop()
	elseif cmd == "mark" then
		local name, kind = rest:match("^(.-)%s+%[(%w+)%]$")
		ns.Mark(name or rest, kind)
	elseif cmd == "go" or cmd == "vai" then
		if ns.Places then ns.Places.Command(rest) end
	elseif cmd == "farm" then
		if ns.World then ns.World.Farm(rest) end
	elseif cmd == "goal" or cmd == "obiettivo" then
		if ns.Goal then ns.Goal.Command(rest) end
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
	elseif cmd == "ah" or cmd == "craft" or cmd == "panels" or cmd == "pannelli" then
		-- The addon's own Auction and Profession panels (and the switch that
		-- opened them) are retired: where everything is now.
		ns.Print(ns.RetiredPanels())
	elseif cmd == "today" or cmd == "oggi" then
		-- The home: the terminal on Today, whose top is the one action now;
		-- opened, it says itself what it is.
		local on = ns.Session.Toggle()
		if not on and not ns.InCombat() then
			ns.Print(ns.T("Oggi chiuso: un clic sul pulsante della minimappa o /ac today lo riapre.", "Today closed: a click on the minimap button or /ac today opens it again."))
		end
	elseif cmd == "hud" then
		-- The next-step bar (Hud.lua), on or off, as the options' switch.
		switch("hud")
	elseif cmd == "theme" or cmd == "tema" or cmd == "stile" then
		-- The style of the addon's windows (Theme.lua).
		local Th = ns.Theme
		local word = Th and Th.Word(rest)
		if not word then
			ns.Print("/ac theme classic|obsidian")
		elseif word == "toggle" then
			Th.Toggle()
		else
			Th.Set(word)
		end
		if word and ns.Options then
			ns.Options.Refresh()
			ns.Print(string.format(ns.T("Stile delle finestre: %s", "Window style: %s"), Th.Label()))
		end
	elseif cmd == "follow" or cmd == "segui" then
		if not ns.Waits("Follow") then ns.Follow.Command(rest) end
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
		if not ns.AppFile() then
			ns.Print(ns.NeedsApp({ "Gli avvisi sulle tue aste a gioco chiuso", "Notices on your auctions while the game is closed" },
				{ "alla casa d'aste, scheda Aste: un'etichetta rossa dice chi vende sotto di te.", "at the auction house, Auctions tab: a red label says who sells below you." }))
		elseif ns.ShowNotices() == 0 then
			ns.Print(ns.T("Nessun avviso dall'app.", "No notices from the app."))
		end
	elseif cmd == "pins" then
		switch("pins")
	elseif cmd == "nodes" then
		switch("nodes")
	elseif cmd == "selftest" or cmd == "log" then
		ns.Selftest()
	elseif cmd == "check" or cmd == "controllo" then
		-- The addon goes through itself, every page and sum (Checkup.lua).
		if not ns.Waits("Checkup") then ns.Checkup.Start() end
	elseif cmd == "errors" or cmd == "errori" then
		ns.ShowErrors()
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
	elseif cmd == "share" or cmd == "condividi" then
		-- The week's results to copy (Share.lua): nothing leaves the game.
		if ns.Share then ns.Share.Command() end
	elseif cmd == "export" or cmd == "esporta" or cmd == "dump" then
		-- The character's sheet to copy (Export.lua): nothing leaves the game.
		if not ns.Waits("Export") then ns.Export.Show() end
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
		-- (Its table dropped after login: said, back at the next load.)
		if ns.LanguageAfterReload() then return end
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
			ns.Print(string.format(ns.T("Riserva di oro: %d%% (non si spende sotto il prezzo del mercante).", "Gold reserve: %d%% (not spent under merchant price)."), V.CycleReserve()))
		elseif arg == "bags" or arg == "borse" then
			ns.Print(V.ToggleBags() and ns.T("Il piano sta nelle borse libere.", "The plan fits in the free bag slots.") or ns.T("Il piano non guarda le borse (gli acquisti arrivano per posta).", "The plan ignores the bags (purchases arrive by mail)."))
		elseif not ns.Terminal.ShowTab("vendor") then
			return
		end
	elseif cmd == "servizi" or cmd == "services" then
		-- The terminal on its Services tab: the requests now, the week, your
		-- services (/ac ench keeps the panel).
		ns.Terminal.ShowTab("services")
	elseif cmd == "crafters" or cmd == "artigiani" then
		-- The crafter book, on an item or a recipe when one is given.
		if not ns.Waits("ArtisansUI") then ns.ArtisansUI.Open(rest) end
	elseif cmd == "crates" or cmd == "casse" then
		-- Crates and writs: the view on its list (crates, writs, rewards).
		local word = (rest or ""):lower()
		if not ns.Waits("FavorUI") then ns.FavorUI.Open((word == "writs" or word == "commesse") and "writs" or (word == "rewards" or word == "ricompense") and "goods" or "crates") end
	elseif cmd == "writs" or cmd == "commesse" then
		if not ns.Waits("FavorUI") then ns.FavorUI.Open("writs") end
	elseif cmd == "quests" or cmd == "missioni" then
		-- Quests and goods: what quests ask for, or the character's own.
		local word = (rest or ""):lower()
		if not ns.Waits("QuestsUI") then ns.QuestsUI.Open((word == "mine" or word == "mie") and "mine" or "goods") end
	elseif cmd == "gold" or cmd == "oro" then
		-- My gold: where it comes from and goes.
		if not ns.Waits("EarningsUI") then ns.EarningsUI.Open("sources") end
	elseif cmd == "again" or cmd == "rifai" then
		-- What sold and still pays, back on the shopping list.
		if not ns.Waits("Earnings") then ns.Earnings.MakeAgain() end
	elseif cmd == "network" or cmd == "rete" then
		-- The crafters' network: on, off (its switch), or how it is.
		if ns.Waits("Network") then return end
		local N, word = ns.Network, (rest or ""):lower()
		if word == "on" or word == "off" then
			N.SetOn(word == "on")
		elseif word ~= "status" and word ~= "stato" then
			-- (Off, the page with its question: what the others will see comes
			-- before the yes.)
			if N.On() then N.SetOn(false) elseif not ns.Waits("ArtisansUI") and ns.ArtisansUI.Propose() then return end
		end
		ns.Print(string.format(ns.T("Rete degli artigiani: %s.", "Crafters' network: %s."), N.Status()) .. " " .. N.Shares())
	elseif cmd == "chat" then
		-- The network's window: everybody's chat, the orders.
		if not (ns.Waits("Orders") or ns.Waits("OrdersUI")) then ns.OrdersUI.Toggle() end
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
-- command alone. `main`: one of the commands the tab shows first (a new
-- player's: scan, the price check, an item's price, the shopping list,
-- where to farm, the way to a place, the first steps, the next-step bar,
-- the style, the app's sync, a problem or an idea); the rest wait behind
-- its «Tutti i comandi» / «All commands» switch. None buys, posts,
-- cancels or sends a chat line: a click here may not (a whisper or an ad
-- is written in the chat box, never sent).

local function option(key) return function() return ns.Options ~= nil and ns.Options.State(key) end end

ns.COMMAND_GROUPS = {
	{ key = "auction", label = { "Asta", "Auction house" }, items = {
		{ cmd = "scan", main = true, label = { "Scansiona l'asta", "Scan the auction house" },
			tip = { "Scansione completa della casa d'aste dove sei: legge tutti i prezzi, una ogni 15 minuti circa.", "A full scan of the auction house you stand at: reads every price, one about every 15 minutes." } },
		{ cmd = "autoscan", option = "autoscan", label = { "Scansione da sola", "Scan by itself" } },
		{ cmd = "guard", main = true, option = "guard", label = { "Prezzo giusto", "Price check" } },
		{ cmd = "sound", option = "sound", label = { "Suono degli avvisi", "Alert sound" } },
		{ cmd = "notices", label = { "Avvisi dell'app", "The app's notices" },
			tip = { "Gli avvisi dell'app sulle tue aste, dalla sua ultima esportazione (serve l'app).", "The app's notices on your auctions, from its last export (needs the app)." } },
		{ cmd = "vendor", label = { "Sotto il prezzo del mercante", "Under merchant price" },
			tip = { "In Compravendita: le inserzioni che costano meno di quanto paga un mercante.", "Under Trade: the listings that cost less than a merchant pays." } },
		{ cmd = "vendor diag", label = { "Numeri della scansione", "The scan's numbers" },
			tip = { "Sotto il prezzo del mercante, l'ultima scansione: inserzioni lette, prezzi del mercante noti e mancanti, copertura, richieste ed errori.", "Under merchant price, the last scan: listings read, merchant prices known and missing, coverage, requests and errors." } },
		{ cmd = "vendor alerts", option = "vendorAlerts", label = { "Avvisi sotto il mercante", "Under merchant: alerts" } },
		{ cmd = "vendor sound", option = "vendorSound", label = { "Suono sotto il mercante", "Under merchant: sound" } },
		{ cmd = "vendor bags", label = { "Quanto sta nelle borse", "Only what fits the bags" }, on = function() return ns.Vendor ~= nil and ns.Vendor.BagsOn() end,
			tip = { "Sotto il prezzo del mercante: il piano sta nelle borse libere; spento, gli acquisti arrivano per posta.", "Under merchant price: the plan fits in the free bag slots; off, purchases arrive by mail." } },
		{ cmd = "vendor reserve", label = { "Riserva di oro", "Gold reserve" }, value = function() return ns.Vendor and (ns.Vendor.ReservePct() .. " %") or "" end,
			tip = { "Sotto il prezzo del mercante: l'oro che resta da parte (0, 10, 25, 50 %). Un clic passa al successivo.", "Under merchant price: the gold kept aside (0, 10, 25, 50 %). A click moves to the next." } },
		{ cmd = "price", main = true, usage = { "price <oggetto>", "price <item>" }, label = { "Prezzo di un oggetto", "Price of an item" }, arg = { hint = { "nome, link o ID", "name, link or ID" } },
			tip = { "Il prezzo più basso, il valore di mercato e le vendite al giorno, e da dove vengono (la tua scansione, l'app, Auctionator).", "The lowest price, the market value and sales a day, and where they come from (your scan, the app, Auctionator)." } },
		{ cmd = "keep", usage = { "keep [oggetto]", "keep [item]" }, label = { "Tieni, non vendere", "Keep, don't sell" }, arg = { hint = { "nome, link o ID", "name, link or ID" }, optional = true },
			tip = { "Un oggetto che tieni: la lista di vendita, gli angoli verdi e il tasto Prossimo passo non lo propongono più. Senza oggetto, quelli che tieni; /ac unkeep lo ripropone.",
				"An item you keep: the sell list, the green corners and the Next step key no longer offer it. With no item, what you keep; /ac unkeep offers it again." } },
		{ cmd = "never", usage = { "never [oggetto]", "never [item]" }, label = { "Mai questo oggetto", "Never this item" }, arg = { hint = { "nome, link o ID", "name, link or ID" }, optional = true },
			tip = { "Un oggetto che non vuoi più vedere proposto, né da comprare né da vendere né da creare (anche: clic destro su una riga). Senza oggetto, l'elenco, per riproporli.",
				"An item you never want offered again, to buy, to sell or to craft (also: right-click a row). With no item, the list, to offer them again." } },
		{ cmd = "gold", label = { "Il mio oro", "My gold" },
			tip = { "Da dove viene il tuo oro e dove va, giorno per giorno, di tutti i tuoi personaggi: aste, mercanti, missioni, bottino, riparazioni, voli. E quello che hai venduto, con quanto ci hai guadagnato.",
				"Where your gold comes from and goes, day by day, for all your characters: auctions, merchants, quests, loot, repairs, flights. And what you sold, with what you gained." } },
		{ cmd = "rivals", usage = { "rivals [nome]", "rivals [name]" }, label = { "Chi ti batte", "Who undercuts you" }, arg = { hint = { "un nome (facoltativo)", "a name (optional)" }, optional = true },
			tip = { "Chi ha venduto sotto le tue aste negli ultimi 30 giorni: quante volte, su cosa, quando. Con un nome, un sussurro a quel giocatore nella chat: lo scrivi e lo mandi tu.",
				"Who sold under your auctions in the last 30 days: how often, on what, when. With a name, a whisper to that player in the chat box: you write and send it." } },
	} },
	{ key = "professions", label = { "Professioni", "Professions" }, items = {
		{ cmd = "shop", main = true, label = { "Lista della spesa", "Shopping list" },
			tip = { "La spesa del piano per set completi, con la creazione di ogni riga; senza l'app, la lista sopra la ricerca della casa d'aste.", "The plan's shopping by complete sets, each line with its craft; without the app, the list over the auction house's search." } },
		{ cmd = "again", label = { "Rifai quello che si vende", "Make again what sells" },
			tip = { "Mette nella lista della spesa le ricette di quello che hai venduto e che rende ancora, quante conviene farne adesso, e ti segue fino alla vendita.",
				"Puts on the shopping list the recipes of what you sold that still pays, as many as pay now, and follows you to the sale." } },
		{ cmd = "recipes", label = { "Ricette che rendono", "Recipes that pay" },
			tip = { "Le ricette in vendita che si ripagano prima, per le tue professioni (serve l'app).", "Recipes on sale that pay for themselves soonest, for your professions (needs the app)." } },
		{ cmd = "recipes all", usage = { "recipes [tutte|nome]", "recipes [all|name]" }, label = { "Tutte le ricette", "All recipes" },
			tip = { "Ogni ricetta del gioco, professione per professione: quanto rende qui, che abilità chiede, dove si impara, che materiali vuole. Si cerca per nome o per materiale.",
				"Every recipe of the game, profession by profession: what it earns here, the skill it asks, where it is learned, the materials it takes. Search by name or by material." } },
		{ cmd = "quests", usage = { "quests [mie]", "quests [mine]" }, label = { "Missioni e merce", "Quests and goods" }, bare = true,
			picks = { { "goods", { "da vendere", "to sell" } }, { "mine", { "per te", "for you" } } },
			tip = { "La merce d'asta che le missioni chiedono e da quale livello: prima quella che sai creare con guadagno. Oppure le missioni che puoi fare tu, con quello che ti manca e quanto costa.",
				"The auction goods quests ask for and from which level: first what you can craft at a profit. Or the quests you can do, with what you lack and what it costs." } },
		{ cmd = "export", label = { "Scheda da copiare", "Sheet to copy" },
			tip = { "Professioni, ogni ricetta che sai con costo, prezzo, profitto e vendite al giorno, tempi di ricarica, aste, vendite e merce, in un testo solo da copiare. Senza il tuo nome.",
				"Professions, every recipe you know with cost, price, profit and sales a day, cooldowns, auctions, sales and goods, in one text to copy. Without your name." } },
		{ cmd = "crates", usage = { "crates [casse|commesse|ricompense]", "crates [crates|writs|rewards]" }, label = { "Casse e commesse", "Crates and writs" }, bare = true,
			picks = { { "crates", { "casse", "crates" } }, { "writs", { "commesse", "writs" } }, { "rewards", { "ricompense", "rewards" } } },
			tip = { "Le casse dal Favore più economico, le commesse per quello che costano e pagano, le ricette che compri col Favore. Col pulsante che apre la mappa sul posto.",
				"The crates from the cheapest Favor, the writs by what they cost and pay, the recipes Favor buys. With the button that opens the map on the place." } },
		{ cmd = "follow", usage = { "follow [professione|stop]", "follow [profession|stop]" }, label = { "Portami a 300", "Take me to 300" }, bare = true,
			picks = { { "stop", { "stop", "stop" } } },
			tip = { "Segue una professione fino a 300, un passo alla volta nella barra sullo schermo: cosa comprare, dove andare, cosa creare. «stop» smette.", "Follows a profession to 300, one step at a time in the bar on screen: what to buy, where to go, what to craft. \"stop\" ends it." } },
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
		{ cmd = "farm", main = true, usage = { "farm [n]", "farm [n]" }, label = { "Dove farmare", "Where to farm" }, bare = true,
			picks = { { "1", { "1", "1" } }, { "2", { "2", "2" } }, { "3", { "3", "3" } }, { "4", { "4", "4" } }, { "5", { "5", "5" } } },
			tip = { "Un clic: i 5 posti migliori dove farmare al tuo livello, prima qui e nelle zone vicine, ai prezzi della casa d'aste della tua fazione. Un numero: ti porta a quel posto.",
				"A click: the 5 best spots to farm at your level, here and in the nearby zones first, at the prices of your faction's auction house. A number: takes you to that spot." } },
		{ cmd = "go", main = true, usage = { "go <luogo>", "go <place>" }, label = { "Portami a…", "Take me to…" }, arg = { hint = { "nome o zona", "name or zone" } },
			picks = { { "bank", { "banca", "bank" } }, { "mail", { "posta", "mail" } }, { "auction", { "asta", "auction" } }, { "merchant", { "mercante", "merchant" } }, { "trainer", { "istruttore", "trainer" } } },
			tip = { "Il luogo più vicino con TomTom (o il segnalino della mappa). I luoghi si segnano da soli quando ne apri la finestra.", "The nearest place with TomTom (or the map pin). Places are noted by themselves when you open their window." } },
		{ cmd = "mark", usage = { "mark <nome> [tipo]", "mark <name> [type]" }, label = { "Segna qui", "Mark this spot" }, arg = { hint = { "nome [tipo]", "name [type]" } },
			tip = { "Segna la tua posizione sulla mappa con un nome, per esempio Peacebloom [herb].", "Marks where you stand on the map with a name, for example Peacebloom [herb]." } },
		{ cmd = "route", usage = { "route [zona]", "route [zone]" }, label = { "Percorso di raccolta", "Gathering route" }, arg = { hint = { "zona (facoltativa)", "zone (optional)" }, optional = true },
			picks = { { "list", { "elenco", "list" } }, { "next", { "prossimo", "next" } }, { "clear", { "togli", "clear" } } },
			tip = { "Il percorso di raccolta dell'app (serve l'app): con TomTom ogni punto, se no il segnalino della mappa.", "The app's gathering route (needs the app): every point with TomTom, else the map pin." } },
	} },
	{ key = "enchanting", label = { "Servizi", "Services" }, items = {
		{ cmd = "ench", label = { "Richieste", "Requests" },
			tip = { "Il pannello delle richieste di incantamento dalla chat: chi chiede, i materiali, il prezzo e la risposta pronta.", "The panel of enchanting requests from chat: who asks, the materials, the price and a reply ready." } },
		{ cmd = "ench ad", label = { "Annuncio per Commercio", "Ad for Trade" },
			tip = { "Scrive l'annuncio dei tuoi incantamenti nella chat: lo mandi tu, con Invio.", "Writes the ad of your enchants in the chat box: you send it, with Enter." } },
		{ cmd = "ench buy", label = { "Cerco un incantamento", "Looking for an enchant" },
			tip = { "Cosa costa un incantamento oggi, chi lo offre e la richiesta pronta per Commercio.", "What an enchant costs today, who offers it and a request ready for Trade." } },
		{ cmd = "servizi", label = { "Scheda Servizi", "Services tab" },
			tip = { "La scheda Servizi: le richieste adesso, la settimana contata, i tuoi servizi.", "The Services tab: the requests now, the week counted, your services." } },
		{ cmd = "crafters", usage = { "crafters [oggetto]", "crafters [item]" }, label = { "Artigiani", "Crafters" }, arg = { hint = { "oggetto o ricetta (facoltativo)", "item or recipe (optional)" }, optional = true },
			tip = { "Chi sa creare una cosa, quanto valgono i materiali e a quanto si compra già fatta. La richiesta e il sussurro pronti nella chat: li mandi tu.",
				"Who can make a thing, what its materials are worth and what it costs already made. The request and the whisper ready in the chat box: you send them." } },
		{ cmd = "network", option = "network", label = { "Rete degli artigiani", "Crafters' network" } },
		{ cmd = "chat", label = { "Chat e ordini", "Chat and orders" },
			tip = { "La finestra della rete: la chat di chi ha questo addon, a parte da quella del gioco, e gli ordini con gli artigiani: prezzo, risposta e dove trovarvi.",
				"The network's window: the chat of those with this addon, apart from the game's, and the orders with the crafters: the price, the answer and where to meet." } },
		{ cmd = "ench fee", usage = { "ench fee <incantamento> <importo>", "ench fee <enchant> <amount>" }, label = { "La tua tariffa", "Your fee" }, arg = { hint = { "incantamento importo", "enchant amount" } },
			tip = { "La tua tariffa per un incantamento che sai fare, per nome, parte del nome o link (crusader 3g). Senza importo, o 0, la togli.", "Your fee for an enchant you know, by its name, part of it or its link (crusader 3g). No amount, or 0, clears it." } },
	} },
	{ key = "addon", label = { "Addon", "Addon" }, items = {
		{ cmd = "start", main = true, label = { "Per cominciare", "To start" },
			tip = { "Apre Oggi: i passi per cominciare finché non ci sono prezzi, poi cosa fare adesso, con il pulsante che lo avvia.",
				"Opens Today: the steps to start while there are no prices, then what to do now, with the button that starts it." } },
		{ cmd = "status", label = { "Cosa è registrato", "What is recorded" },
			tip = { "Borse, banca, posta, aste e ricette registrate, e quando; i dati dall'app.", "Bags, bank, mail, auctions and recipes recorded, and when; the app's data." } },
		{ cmd = "version", label = { "Versione", "Version" },
			tip = { "Questa versione, e se ne è uscita una nuova.", "This version, and whether a newer one is out." } },
		{ cmd = "about", label = { "Informazioni", "About" },
			tip = { "La versione e da dove vengono i dati.", "The version and where the data comes from." } },
		{ cmd = "selftest", label = { "Autodiagnosi", "Self-test" },
			tip = { "Verifica l'addon e mostra gli errori registrati, in una finestra da copiare.", "Checks the addon and shows the errors recorded, in a window to copy." } },
		{ cmd = "check", label = { "Controllo completo", "Full check" },
			tip = { "L'addon controlla se stesso: apre ogni pagina, rifà i conti sui tuoi dati, cerca cosa ha toccato nel gioco e mette tutto in un testo da copiare. Non compra, non vende e non invia niente.",
				"The addon checks itself: it opens every page, does the sums again on your data, looks for what it touched in the game and puts it all in one text to copy. It buys, sells and sends nothing." } },
		{ cmd = "perf", label = { "Prestazioni", "Performance" },
			tip = { "Quanto costa l'addon: la sua memoria, il tempo del suo lavoro più pesante, il processore se lo misuri. Salvato anche per l'app.", "What the addon costs: its memory, the time of its heaviest work, the CPU if you measure it. Also saved for the app." } },
		{ cmd = "feedback", main = true, label = { "Problema o idea", "Problem or idea" },
			tip = { "Il link della pagina per scrivercelo (con versione e client) e il Discord, da copiare.", "The link of the page to tell us (with version and client) and the Discord, to copy." } },
		{ cmd = "share", label = { "Condividi i risultati", "Share your results" },
			tip = { "La scheda dei tuoi risultati della settimana, senza nomi, da copiare: la invii tu dalla pagina azerothcapital.com/it/share. L'addon non invia niente.",
				"The card of your week's results, with no names, to copy: you send it from the page azerothcapital.com/share. The addon sends nothing." } },
		{ cmd = "discord", label = { "Discord", "Discord" }, tip = { "L'invito al Discord di Azeroth Capital, da copiare.", "The invite to the Azeroth Capital Discord, to copy." } },
		{ cmd = "options", label = { "Opzioni", "Options" }, tip = { "La pagina delle opzioni, ogni interruttore con la sua spiegazione.", "The options page, every switch with what it does." } },
		{ cmd = "goal", usage = { "goal [oro] [tempo] [ritmo]", "goal [gold] [span] [pace]" }, label = { "Obiettivo da zero", "Goal from nothing" }, bare = true,
			picks = { { "50", { "50 oro", "50 gold" } }, { "100", { "100 oro", "100 gold" } }, { "250", { "250 oro", "250 gold" } }, { "500", { "500 oro", "500 gold" } }, { "clear", { "togli", "clear" } } },
			tip = { "Un obiettivo d'oro anche partendo da zero: quanto è probabile entro la scadenza, il giorno in cui è probabile, cosa lo cambia e i prossimi passi. Da solo, l'obiettivo di adesso; poi week, 2weeks o month e short, usual o long.",
				"A gold goal even from nothing: how likely it is by the deadline, the day by which it is likely, what changes it and the next steps. Alone, the goal now; then week, 2weeks or month and short, usual or long." } },
		{ cmd = "today", label = { "Oggi", "Today" },
			tip = { "Oggi, con la mossa migliore in cima e tutte le opportunità (anche: clic sul pulsante della minimappa).", "Today, with the best move at the top and every opportunity (also: a click on the minimap button)." } },
		{ cmd = "hud", main = true, option = "hud", label = { "Barra del prossimo passo", "Next-step bar" } },
		{ cmd = "theme", main = true, label = { "Stile delle finestre", "Window style" },
			picks = { { "obsidian", { "Obsidian", "Obsidian" } }, { "classic", { "Classico", "Classic" } } },
			state = function() return ns.Theme and ns.Theme.Name() or "obsidian" end,
			tip = { "Lo stile delle finestre dell'addon: Obsidian, scuro e oro come l'app, o Classico, con le cornici del gioco.", "The style of the addon's windows: Obsidian, dark and gold like the app, or Classic, with the game's own frames." } },
		{ cmd = "windows", label = { "Rimetti le finestre", "Reset the windows" },
			tip = { "Rimette al loro posto le finestre spostate, e la finestra di Azeroth Capital alla sua misura.", "Puts the windows you moved back in their places, and the Azeroth Capital window at its size." } },
		{ cmd = "close", label = { "Chiudi tutto", "Close everything" },
			tip = { "Chiude tutte le finestre dell'addon; di nuovo, le riapre.", "Closes every window of the addon; again, reopens them." } },
		{ cmd = "sync", main = true, label = { "Sincronizza con l'app", "Sync with the app" },
			tip = { "Salva e ricarica il gioco per scambiare i dati con l'app desktop (facoltativa).", "Saves and reloads the game to exchange data with the desktop app (optional)." } },
		{ cmd = "help", label = { "Comandi da ricordare", "Commands to remember" }, tip = { "I cinque comandi da ricordare.", "The five commands to remember." } },
		{ cmd = "help all", label = { "Tutti i comandi", "Every command" }, tip = { "Ogni comando, sotto i suoi titoli.", "Every command, under its headings." } },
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
	opzioni = "options", config = "options", npc = "vendor", arbitraggio = "vendor", avvisi = "alerts",
	suono = "sound", riserva = "reserve", borse = "bags", enchant = "ench", incanti = "ench", richieste = "ench",
	services = "servizi", bug = "feedback", segnala = "feedback", log = "selftest", controllo = "check", errori = "errors", prestazioni = "perf", esporta = "export", dump = "export",
	oro = "gold", rifai = "again", casse = "crates", missioni = "quests", ricette = "recipes", tutte = "all", cerco = "buy", annuncio = "ad", tariffa = "fee", inizia = "start", oggi = "today", tema = "theme", stile = "theme", tieni = "keep", artigiani = "crafters", rete = "network", ordini = "chat", orders = "chat",
}

-- Whether a word is a command's own, not the player's.
local WORDS
function ns.IsCommand(word)
	if not WORDS then
		WORDS = {}
		for other in pairs(SAME) do WORDS[other] = true end
		for _, g in ipairs(ns.COMMAND_GROUPS) do for _, e in ipairs(g.items) do WORDS[e.cmd:match("^%S+")] = true end end
		for _, w in ipairs({ "unkeep", "debug", "terminal", "ah", "craft", "panels", }) do WORDS[w] = true end
	end
	return WORDS[word] == true
end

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
