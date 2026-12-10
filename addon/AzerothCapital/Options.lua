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
	{ key = "hud", cmd = "hud", label = { "Prossimo passo", "Next step" },
		help = { "Il riquadro che dice cosa fare adesso, con il pulsante che lo fa.", "The card that says what to do now, with the button that does it." },
		state = function() return settings().hud ~= false end },
	{ key = "auction", cmd = "ah", label = { "Pannello asta", "Auction panel" },
		help = { "Compra, Vendi e Superate accanto alla casa d'aste: cerca da solo, tu clicchi per comprare e vendere.", "Buy, Sell and Undercut beside the auction house: it searches by itself, you click to buy and post." },
		state = function() return ns.AuctionUI ~= nil and ns.AuctionUI.Enabled() == true end },
	{ key = "auctionatorBuy", label = { "Compra con la lista di Auctionator", "Buy with Auctionator's list" },
		help = { "Con Auctionator, il piano si compra dalla sua lista; il Pannello asta resta per vendere.", "With Auctionator, the plan is bought from its list; the Auction panel stays for selling." },
		flip = function() ns.db.settings.auctionatorBuy = not ns.db.settings.auctionatorBuy or nil end,
		state = function() return settings().auctionatorBuy == true end },
	{ key = "craft", cmd = "craft", label = { "Pannello professione", "Profession panel" },
		help = { "Piano, profitto di ogni ricetta e percorso fino a 300.", "The plan, each recipe's profit and the path to 300." },
		state = function() return settings().craftPanel ~= false end },
	{ key = "autoMail", label = { "Ritira la posta delle aste", "Collect the auction mail" },
		help = { "Alla cassetta: oro, acquisti e aste tornate, da sola. Le lettere dei giocatori restano.", "At the mailbox: gold, purchases and returned auctions, by itself. Players' letters stay." },
		flip = errand("mail", "autoMail", true), state = function() return settings().autoMail ~= false end },
	{ key = "autoBank", label = { "Prendi dalla banca", "Take from the bank" },
		help = { "In banca: i reagenti che servono ancora al piano e quello che è da vendere ora.", "At the bank: the reagents the plan still needs and what is to be sold now." },
		flip = errand("bank", "autoBank", true), state = function() return settings().autoBank ~= false end },
	{ key = "autoMerchant", label = { "Compra i reagenti dal mercante", "Buy reagents from the merchant" },
		help = { "Dal mercante: i reagenti del piano appena apri. Spende oro, quindi è spento finché non lo accendi.", "At the merchant: the plan's reagents as soon as you open it. It spends gold, so it is off until you turn it on." },
		flip = errand("merchant", "autoMerchant", false), state = function() return settings().autoMerchant == true end },
	{ key = "autoscan", cmd = "autoscan", label = { "Scansione quando apri l'asta", "Scan when the auction house opens" },
		help = { "Legge da sola tutti i prezzi della casa, se l'ultima scansione ha più di mezz'ora.", "Reads every price of the house by itself, when the last scan is over half an hour old." },
		state = function() return settings().autoScan ~= false end },
	{ key = "tooltip", cmd = "tooltip", label = { "Prezzi e punti nei tooltip", "Prices and points in tooltips" },
		help = { "Valore, minimo, vendite al giorno e punti dell'equipaggiamento sotto ogni oggetto.", "Value, lowest price, sales a day and gear points under every item." },
		state = function() return settings().tooltip == true end },
	{ key = "guard", cmd = "guard", label = { "Guardia del venditore", "Seller's guard" },
		help = { "Quando metti all'asta, avvisa se il prezzo copia un'esca o è troppo basso.", "When you post, it warns if the price copies bait or is too low." },
		state = function() return ns.Guard ~= nil and ns.Guard.Enabled() end },
	{ key = "sound", cmd = "sound", label = { "Suono degli avvisi", "Alert sound" },
		help = { "Un suono con l'avviso delle aste superate.", "A sound with the undercut auctions alert." },
		state = function() return settings().alertSound ~= false end },
	{ key = "minimap", cmd = "minimap", label = { "Pulsante sulla minimappa", "Minimap button" },
		help = { "Clic: il terminale. Clic destro: Prossimo passo.", "Click: the terminal. Right click: Next step." },
		state = function() return settings().minimap ~= false end },
	{ key = "pins", cmd = "pins", label = { "Punti sulla mappa del mondo", "Points on the world map" },
		help = { "Percorsi di farming, nodi e luoghi sulla mappa del gioco.", "Farming routes, nodes and places on the game's map." },
		state = function() return settings().mapPins ~= false end },
	{ key = "nodes", cmd = "nodes", label = { "Registra i nodi di raccolta", "Record gathering nodes" },
		help = { "Segna erbe e vene che raccogli, per i percorsi dell'app.", "Notes the herbs and veins you gather, for the app's routes." },
		state = function() return settings().autoNodes ~= false end },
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
	f:SetSize(620, 560)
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
	f.smaller = button(28, 312, "−", function() O.SetScale(O.Scale() - 0.1) end)
	f.scale = button(150, 344, "", function() O.SetScale(1) end)
	f.larger = button(28, 498, "+", function() O.SetScale(O.Scale() + 0.1) end)
	y = y - 32
	f.windows = button(280, 16, ns.T("Rimetti le finestre al loro posto", "Put the windows back in their places"), function() if ns.Command then ns.Command("windows") end end)
	f.terminal = button(214, 312, ns.T("Apri il terminale", "Open the terminal"), function() if ns.Terminal then ns.Terminal.Show() end end)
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
