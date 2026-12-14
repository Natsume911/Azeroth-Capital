-- Azeroth Capital — the options page: every switch of the addon, as
-- checkboxes that say what they do, and what it does by itself (the
-- errands). It opens from the game's own options (Esc → Options → AddOns →
-- Azeroth Capital), from the terminal's Options button and with /ac
-- options. A switch here and its command, where it has one, are the same
-- thing: either changes the other.

local _, ns = ...
local O = { boxes = {} }
ns.Options = O

local function settings() return ns.db and ns.db.settings or {} end

-- An errand's switch: flipping it back on also lets an errand that failed
-- on this client try again by itself.
local function errand(kind, key, default)
	return function()
		local s = ns.db.settings
		if default then
			if s[key] == false then s[key] = nil else s[key] = false end
		else
			s[key] = not s[key] or nil
		end
		local r = ns.db.auto and ns.db.auto[kind]
		if type(r) == "table" then r.off = nil end
	end
end

-- key, the command that flips it (or its own `flip`), its name, what it
-- does, how to read it.
O.ITEMS = {
	{ key = "panels", cmd = "panels", label = { "Pannelli di Azeroth Capital", "Azeroth Capital panels" },
		help = { "Prossimo passo, Pannello asta e Pannello professione si aprono da soli. Spenti, tutto è nelle finestre del gioco; il terminale resta sul clic destro della minimappa e /ac.",
			"Next step, the Auction panel and the Profession panel open by themselves. Off, everything is in the game's own windows; the terminal stays on the minimap's right click and /ac." },
		state = function() return settings().panels == true end },
	{ key = "auctionatorBuy", label = { "Compra con la lista di Auctionator", "Buy with Auctionator's list" },
		help = { "Con i pannelli e Auctionator, il piano si compra dalla sua lista; il Pannello asta resta per vendere.", "With the panels and Auctionator, the plan is bought from its list; the Auction panel stays for selling." },
		flip = function() ns.db.settings.auctionatorBuy = not ns.db.settings.auctionatorBuy or nil end,
		state = function() return settings().auctionatorBuy == true end },
	{ key = "autoMail", label = { "Ritira la posta delle aste", "Collect the auction mail" },
		help = { "Alla cassetta: oro, acquisti e aste tornate, da sola. Le lettere dei giocatori restano.", "At the mailbox: gold, purchases and returned auctions, by itself. Players' letters stay." },
		flip = errand("mail", "autoMail", true), state = function() return settings().autoMail ~= false end },
	{ key = "autoBank", label = { "Prendi dalla banca", "Take from the bank" },
		help = { "In banca: i reagenti che servono ancora al piano e quello che è da vendere ora. Il piano lo fa l'app desktop gratuita (facoltativa, github.com/Natsume911/Azeroth-Capital); senza app prendi tu quello che ti serve.",
			"At the bank: the reagents the plan still needs and what is to be sold now. The plan comes from the free desktop app (optional, github.com/Natsume911/Azeroth-Capital); without it, take what you need yourself." },
		flip = errand("bank", "autoBank", true), state = function() return settings().autoBank ~= false end },
	{ key = "autoscan", cmd = "autoscan", label = { "Scansione quando apri l'asta", "Scan when the auction house opens" },
		help = { "Legge da sola tutti i prezzi della casa, se l'ultima scansione ha più di mezz'ora.", "Reads every price of the house by itself, when the last scan is over half an hour old." },
		state = function() return settings().autoScan ~= false end },
	{ key = "tooltip", cmd = "tooltip", label = { "Cosa fare nei tooltip", "What to do in tooltips" },
		help = { "Sotto ogni oggetto: cosa farne, il prezzo e le vendite al giorno. Con Maiusc: evento, riferimenti, punti.", "Under every item: what to do with it, its price and sales a day. With Shift: event, references, points." },
		state = function() return settings().tooltip == true end },
	{ key = "guard", cmd = "guard", label = { "Guardia del venditore", "Seller's guard" },
		help = { "Scrive il prezzo giusto nella vendita della casa d'aste e dice perché; avvisa se copia un'esca o è sotto il tuo costo.", "Writes the right price in the auction house's sell window and says why; warns if it copies bait or is under your cost." },
		state = function() return ns.Guard ~= nil and ns.Guard.Enabled() end },
	{ key = "sound", cmd = "sound", label = { "Suono degli avvisi", "Alert sound" },
		help = { "Un suono quando qualcuno vende sotto le tue aste.", "A sound with the undercut auctions alert." },
		state = function() return settings().alertSound ~= false end },
	{ key = "rivals", label = { "Ricorda chi ti batte", "Remember who undercuts you" },
		help = { "Quando qualcuno vende sotto una tua asta, ricorda il suo nome, quante volte e su cosa, per 30 giorni (/ac rivals). Spento, non ricorda nessuno e dimentica chi ricordava.",
			"When someone sells under one of your auctions, remembers their name, how often and on what, for 30 days (/ac rivals). Off, it remembers nobody and forgets who it remembered." },
		flip = function() if ns.Rivals then ns.Rivals.SetOn(not ns.Rivals.On()) end end,
		state = function() return ns.Rivals ~= nil and ns.Rivals.On() end },
	{ key = "minimap", cmd = "minimap", label = { "Pulsante sulla minimappa", "Minimap button" },
		help = { "Il tooltip dice il piano di oggi. Clic: il prossimo passo. Clic destro: il terminale.", "Its tooltip says today's plan. Click: the next step. Right click: the terminal." },
		state = function() return settings().minimap ~= false end },
	{ key = "pins", cmd = "pins", label = { "Punti sulla mappa del mondo", "Points on the world map" },
		help = { "Percorsi di raccolta, nodi e luoghi sulla mappa del gioco.", "Gathering routes, nodes and places on the game's map." },
		state = function() return settings().mapPins ~= false end },
	{ key = "nodes", cmd = "nodes", label = { "Registra i nodi di raccolta", "Record gathering nodes" },
		help = { "Segna erbe e vene che raccogli: punti sulla mappa e, con l'app, percorsi di raccolta.", "Notes the herbs and veins you gather: points on the map and, with the app, gathering routes." },
		state = function() return settings().autoNodes ~= false end },
	{ key = "farmLine", label = { "Riepilogo delle sessioni di farming", "Farming session summary" },
		help = { "Quando una sessione di farming finisce, una riga in chat: minuti, uccisioni, bottino ai prezzi di oggi e oro all'ora. Le sessioni si registrano comunque.",
			"When a farming session ends, one chat line: minutes, kills, loot at today's prices and gold an hour. Sessions are recorded either way." },
		flip = function() if ns.db.settings.farmLine == false then ns.db.settings.farmLine = nil else ns.db.settings.farmLine = false end end,
		state = function() return settings().farmLine ~= false end },
	{ key = "vendorAlerts", label = { "Avvisi dell'arbitraggio NPC", "Vendor flipping alerts" },
		help = { "Dopo una scansione, una riga e un avviso in alto per le inserzioni nuove sotto il prezzo del mercante (soglie nella scheda Arbitraggio del terminale).",
			"After a scan, a line and a notice at the top for new listings under the merchant's price (thresholds in the terminal's Vendor flip tab)." },
		flip = function() if ns.Vendor then ns.Vendor.ToggleAlerts() end end,
		state = function() return ns.Vendor ~= nil and ns.Vendor.AlertsOn() end },
	{ key = "vendorSound", label = { "Suono dell'arbitraggio NPC", "Vendor flipping sound" },
		help = { "Un suono con l'avviso di una nuova opportunità di arbitraggio NPC. Spento di base.", "A sound with the alert of a new vendor flip. Off by default." },
		flip = function() if ns.Vendor then ns.Vendor.ToggleSound() end end,
		state = function() return ns.Vendor ~= nil and ns.Vendor.SoundOn() end },
	{ key = "versionCheck", label = { "Nuove versioni", "New versions" },
		help = { "Una riga quando esce una versione nuova. Per saperlo senza internet, l'addon scambia solo il suo numero di versione con chi lo usa in gilda e nel gruppo (canale nascosto degli addon).",
			"One line when a new version is out. To know it without the internet, the addon exchanges only its version number with players using it in the guild and the group (the hidden addon channel)." },
		flip = function() if ns.Updates then ns.Updates.Toggle() end end,
		state = function() return ns.Updates ~= nil and ns.Updates.On() end },
	{ key = "enchOpen", label = { "Richieste di incantamento", "Enchanting requests" },
		help = { "Quando in chat qualcuno chiede un incantamento che sai fare, si apre il pannello con la risposta pronta (mai in combattimento). Di base acceso se hai Incantamento.",
			"When someone in chat asks for an enchant you can do, the panel opens with a reply ready (never in combat). On by default if you have Enchanting." },
		flip = function() if ns.Services then ns.Services.SetAutoOpen(not ns.Services.AutoOpen()) end end,
		state = function() return ns.Services ~= nil and ns.Services.AutoOpen() end },
	{ key = "enchAlert", label = { "Avviso visivo delle richieste", "Visual alert for requests" },
		help = { "Un breve messaggio in mezzo allo schermo quando qualcuno chiede un incantamento che sai fare (al massimo ogni 20 secondi, mai in combattimento). Di base acceso se hai Incantamento.",
			"A short message in the middle of the screen when someone asks for an enchant you can do (at most every 20 seconds, never in combat). On by default if you have Enchanting." },
		flip = function() if ns.Services then ns.Services.SetAlert(not ns.Services.AlertOn()) end end,
		state = function() return ns.Services ~= nil and ns.Services.AlertOn() end },
	{ key = "enchSound", label = { "Suono delle richieste di incantamento", "Enchanting request sound" },
		help = { "Un suono leggero quando arriva una richiesta che sai fare, insieme all'avviso. Di base acceso se hai Incantamento.",
			"A soft sound when a request you can do arrives, with the alert. On by default if you have Enchanting." },
		flip = function() if ns.Services then ns.Services.SetSound(not ns.Services.SoundOn()) end end,
		state = function() return ns.Services ~= nil and ns.Services.SoundOn() end },
}

local function item(key)
	for _, it in ipairs(O.ITEMS) do
		if it.key == key then return it end
	end
end

function O.State(key)
	local it = item(key)
	return it ~= nil and it.state() == true
end

-- Flips a switch through its command (which says what changed in chat),
-- or its own function. Returns the new state.
function O.Toggle(key)
	local it = item(key)
	if not it then return false end
	if it.flip then
		if ns.db then it.flip() end
	elseif ns.Command and it.cmd then
		ns.Command(it.cmd)
	end
	O.Refresh()
	if ns.Session and ns.Session.Refresh then ns.Safe(ns.Session.Refresh) end
	return O.State(key)
end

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
	O.Refresh()
	return v
end

function O.Refresh()
	local f = O.frame
	if not f then return end
	for key, box in pairs(O.boxes) do
		if box.SetChecked then box:SetChecked(O.State(key)) end
	end
	if f.sure then f.sure:SetText(ns.T("Spesa del percorso: ", "Path shopping: ") .. O.SureText()) end
	if f.scale then f.scale:SetText(string.format(ns.T("Terminale al %d%%", "Terminal at %d%%"), math.floor(O.Scale() * 100 + 0.5))) end
end

local function build()
	local f = CreateFrame("Frame", "AzerothCapitalOptions", UIParent)
	-- As tall as its rows of switches and the buttons under them (below).
	f:SetSize(620, 620)
	f:Hide()
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -16)
	title:SetText("Azeroth Capital")
	local sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -40)
	sub:SetWidth(580)
	sub:SetJustifyH("LEFT")
	sub:SetText(ns.T("Ogni acquisto, vendita e annullamento resta un tuo clic: qui scegli cosa fa l'addon da solo.", "Every purchase, post and cancel stays your click: here you choose what the addon does by itself."))
	-- Two columns of switches.
	local ROW = 52
	for i, it in ipairs(O.ITEMS) do
		local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
		local box = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
		box:SetSize(24, 24)
		box:SetPoint("TOPLEFT", f, "TOPLEFT", 14 + col * 302, -64 - row * ROW)
		box:SetScript("OnClick", function() ns.Safe(O.Toggle, it.key) end)
		local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		label:SetPoint("TOPLEFT", box, "TOPRIGHT", 4, -3)
		label:SetText(ns.T(it.label[1], it.label[2]))
		local help = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		help:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -2)
		help:SetWidth(262)
		help:SetJustifyH("LEFT")
		help:SetText(ns.T(it.help[1], it.help[2]))
		O.boxes[it.key] = box
	end
	local y = -64 - math.ceil(#O.ITEMS / 2) * ROW - 4
	local function button(width, x, text, run)
		local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		b:SetSize(width, 24)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
		b:SetText(text)
		b:SetScript("OnClick", function() ns.Safe(run) end)
		return b
	end
	-- The path's shopping list: a click moves to the next choice.
	f.sure = button(280, 16, "", O.CycleSure)
	f.smaller = button(28, 312, "-", function() O.SetScale(O.Scale() - 0.1) end)
	f.scale = button(150, 344, "", function() O.SetScale(1) end)
	f.larger = button(28, 498, "+", function() O.SetScale(O.Scale() + 0.1) end)
	y = y - 32
	f.windows = button(280, 16, ns.T("Rimetti le finestre al loro posto", "Put the windows back in their places"), function() if ns.Command then ns.Command("windows") end end)
	f.terminal = button(214, 312, ns.T("Apri il terminale", "Open the terminal"), function() if ns.Terminal then ns.Terminal.Show() end end)
	y = y - 32
	f.selftest = button(280, 16, ns.T("Autodiagnosi ed errori", "Self-test and errors"), function() ns.Selftest() end)
	f.feedback = button(214, 312, ns.T("Feedback e Discord", "Feedback and Discord"), function() ns.ShowFeedback() end)
	-- Ten rows of switches push the last buttons past 620: the page grows
	-- with them, so nothing hangs below its frame.
	f:SetHeight(math.max(620, 16 - y + 24))
	f:SetScript("OnShow", function() ns.Safe(O.Refresh) end)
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
	local id = O.category and (O.category.GetID and O.category:GetID() or O.category.ID)
	if id and Settings and Settings.OpenToCategory then
		local ok = pcall(Settings.OpenToCategory, id)
		if ok then return "settings" end
	end
	if not O.category then
		f:ClearAllPoints()
		f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
		f:SetFrameStrata("DIALOG")
		f:Show()
		O.Refresh()
		return "window"
	end
	return "none"
end

-- Registered once the game is in, so the page is in the options list even
-- before it is first opened.
ns.On("PLAYER_LOGIN", function() if not O.frame then ns.Safe(build) end end)
