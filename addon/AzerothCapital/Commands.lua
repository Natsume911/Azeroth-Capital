-- Azeroth Capital — slash commands (/ac, /azerothcapital).

local _, ns = ...

local RULESETS = { auto = true, normal = true, pvp = true, rp = true, ["rp-pvp"] = true, hardcore = true }

local function help()
	ns.Print(ns.T("comandi:", "commands:"))
	print("  " .. ns.T("Tutto è nelle finestre del gioco: tooltip, professione, casa d'aste. Il piano di oggi è nel tooltip del pulsante sulla minimappa.", "Everything is in the game's own windows: tooltips, the profession window, the auction house. Today's plan is in the minimap button's tooltip."))
	print("  /ac — " .. ns.T("apre o chiude il terminale (Oggi, Mercato, Produzione, Vendi)", "opens or closes the terminal (Today, Market, Production, Sell)"))
	print("  /ac help — " .. ns.T("questo elenco", "this list"))
	print("  /ac panels — " .. ns.T("i pannelli dell'addon si aprono da soli on/off (spenti di base)", "the addon's panels open by themselves on/off (off by default)"))
	print("  /ac options — " .. ns.T("la pagina delle opzioni: ogni interruttore con la sua spiegazione", "the options page: every switch with what it does"))
	print("  /ac sync — " .. ns.T("salva e ricarica per scambiare i dati con l'app (due volte: manda, poi riceve)", "save and reload to exchange data with the app (twice: send, then receive)"))
	print("  /ac scan — " .. ns.T("scansione completa della casa d'aste (all'asta, una ogni 15 min)", "full auction house scan (at the auction house, one every 15 min)"))
	print("  /ac autoscan — " .. ns.T("scansione automatica all'apertura dell'asta on/off", "automatic scan when opening the auction house on/off"))
	print("  /ac minimap — " .. ns.T("pulsante sulla minimappa on/off", "minimap button on/off"))
	print("  /ac recipes — " .. ns.T("ricette in vendita che conviene comprare per le tue professioni", "recipes on sale worth buying for your professions"))
	print("  /ac guard — " .. ns.T("guardia del venditore (avviso sul prezzo quando pubblichi) on/off", "seller's guard (a warning on the price when you post) on/off"))
	print("  /ac status — " .. ns.T("cosa è stato registrato", "what has been recorded"))
	print("  /ac price <item> — " .. ns.T("prezzi dall'app", "prices from the app"))
	print("  /ac shop — " .. ns.T("lista della spesa del piano di produzione", "shopping list of the production plan"))
	print("  /ac mark <nome> [tipo] — " .. ns.T("segna la posizione per le mappe", "mark your position for maps"))
	print("  /ac route [zona|next|clear|list] — " .. ns.T("percorso di farming (TomTom o pin della mappa)", "farming route (TomTom or map pin)"))
	print("  /ac go <" .. ns.T("nome|zona|banca|posta|asta|mercante|istruttore", "name|zone|bank|mail|auction|merchant|trainer") .. "> — " .. ns.T("ti porta al luogo con TomTom (o il pin della mappa)", "takes you to the place with TomTom (or the map pin)"))
	print("  /ac ruleset <auto|normal|pvp|rp|rp-pvp> — " .. ns.T("forza il ruleset se non rilevato", "force the ruleset if not detected"))
	print("  /ac tooltip — " .. ns.T("attiva/disattiva i prezzi nei tooltip", "toggle tooltip prices"))
	print("  /ac hud — " .. ns.T("mostra/nascondi Prossimo passo (anche: clic sul pulsante della minimappa)", "show/hide Next step (also: a click on the minimap button)"))
	print("  /ac windows — " .. ns.T("rimette al loro posto le finestre spostate", "puts the windows you moved back in their places"))
	print("  /ac ah — " .. ns.T("attiva/disattiva il Pannello asta", "toggle the Auction panel"))
	print("  /ac notices — " .. ns.T("avvisi dell'app (aste superate…)", "notices from the app (undercut auctions…)"))
	print("  /ac sound — " .. ns.T("attiva/disattiva il suono degli avvisi", "toggle the alert sound"))
	print("  /ac craft — " .. ns.T("attiva/disattiva il Pannello professione", "toggle the Profession panel"))
	print("  /ac lang <it|en|auto> — " .. ns.T("lingua dell'addon (automatica: quella dell'app)", "addon language (automatic: the app's)"))
	print("  /ac selftest — " .. ns.T("verifica l'addon e mostra gli errori registrati, in una finestra da copiare", "check the addon and show the errors recorded, in a window to copy"))
	print("  /ac pins — " .. ns.T("punti e percorsi sulla mappa del mondo on/off", "points and routes on the world map on/off"))
	print("  /ac nodes — " .. ns.T("registrazione automatica dei nodi di raccolta on/off", "automatic gathering node recording on/off"))
	print("  " .. ns.T("I dati arrivano all'app dopo /reload o logout.", "Data reaches the app after /reload or logout."))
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
		print("  " .. ns.T("Nessun dato dall'app: esporta dall'app e /reload.", "No app data: export from the app and /reload."))
	end
	if ns.lastError then print("  |cffff5555" .. ns.lastError .. "|r") end
end

local function price(arg)
	local id = tonumber(arg) or (arg and tonumber(arg:match("item:(%d+)")))
	if not id then
		ns.Print(ns.T("Uso: /ac price <link o ID>", "Usage: /ac price <link or ID>"))
		return
	end
	local min, market, sold = ns.GetPrice(id)
	if not min then
		ns.Print(ns.T("Nessun prezzo per questo oggetto.", "No price for this item."))
		return
	end
	ns.Print(string.format("#%d  %s %s  %s %s%s", id, ns.T("mercato", "market"), ns.Money(market), ns.T("min", "min"), ns.Money(min), sold and string.format("  %.1f/%s", sold, ns.T("giorno", "day")) or ""))
end

local function shop()
	local d = ns.AppData()
	local shopping = ns.Lists().shopping
	if not d or type(shopping) ~= "table" or #shopping == 0 then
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
	if #ns.Sets.All(sets) == 0 and #sets.why == 0 then print("    |cff55ff55✓|r " .. ns.T("niente da comprare", "nothing to buy")) end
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
	elseif cmd == "help" then
		help()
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
			ns.Print(ns.T("Le opzioni sono in Esc → Opzioni → AddOns → Azeroth Capital.", "The options are in Esc → Options → AddOns → Azeroth Capital."))
		end
	elseif cmd == "windows" then
		ns.Windows.Reset()
		ns.Print(ns.T("Finestre rimesse al loro posto. Ogni pannello si trascina dalla barra del titolo e resta dove lo lasci.", "Windows back in their places. Every panel drags by its title bar and stays where you leave it."))
	elseif cmd == "notices" then
		if ns.ShowNotices() == 0 then ns.Print(ns.T("Nessun avviso dall'app.", "No notices from the app.")) end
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
