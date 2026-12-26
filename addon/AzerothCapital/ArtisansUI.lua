-- Azeroth Capital — the terminal's Crafters view («Artigiani», in the
-- Services tab): on the left a thing to search for, or a profession; on
-- the right what having it made costs today against buying it made, the
-- crafters of the book who can make it (Artisans.lua) with a whisper ready
-- on a click, and the requests read in chat the account can fulfil. The
-- network of the addon's copies (Network.lua) has its card under the
-- search. Nothing is sent from here: every text goes in the chat box and
-- the player presses Enter.

local _, ns = ...
local T = ns.Terminal
local A = ns.Artisans
local U = {}
ns.ArtisansUI = U

-- Where the parts sit; the right column takes the width left.
local P = { x = 12, w = 340, rx = 372, listTop = -34, rows = 24, netH = 74, right = 100, crafters = 14, asks = 8 }
U.P = P

U.text = ""        -- what is searched
U.entry = nil      -- the recipe chosen ({ spell, name, out, slug }), the profession ({ slug }) or the crafter ({ who, name })
U.at = { list = 0, crafters = 0, asks = 0 } -- how far each list is scrolled

local function W() return T.W end

local function tipLines(owner, lines)
	if not (GameTooltip and lines and lines[1]) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	for i, line in ipairs(lines) do
		if i == 1 then GameTooltip:AddLine(tostring(line), 0.85, 0.72, 0.4) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
	end
	GameTooltip:Show()
end
local function hideTip() if GameTooltip then GameTooltip:Hide() end end

-- «adesso», «12 min fa», «2 g fa».
local function ago(at)
	local s = ns.Now() - (tonumber(at) or 0)
	if s < 60 then return ns.T("adesso", "now") end
	if s < 3600 then return string.format(ns.T("%d min fa", "%d min ago"), math.floor(s / 60)) end
	return ns.AgoText(s)
end

local function open() return T.frame ~= nil and T.frame:IsShown() and T.tab == "crafters" and not T.IsMini() end

function U.Refresh()
	if open() then T.Refresh() end
end

-- Whether a recipe is what the player is looking at now.
function U.Showing(spell) return open() and U.entry ~= nil and U.entry.spell == spell end

-- What is chosen on the left, from the top of its lists.
function U.Choose(e)
	U.entry = e
	U.at.crafters = 0
	U.Refresh()
end

function U.Search(text)
	text = tostring(text or "")
	if text == U.text then return end
	U.text, U.at.list = text, 0
	U.Refresh()
end

-- The view on an item (its number or link), a recipe or a name; false when
-- the window cannot open (in combat).
function U.Open(what)
	what = what ~= nil and tostring(what) or ""
	if what ~= "" then
		local found = A.Find(what, 40)
		-- An item goes by its name in the box; one recipe is chosen at once.
		local id = tonumber(what:match("item:(%d+)")) or tonumber(what:match("^%s*(%d+)%s*$"))
		U.text = found[1] and (id or what:find("|H", 1, true)) and found[1].name or not id and ns.Plain(what) or ""
		U.at.list, U.at.crafters = 0, 0
		U.entry = (#found == 1 or id) and found[1] or nil
		-- No recipe, one crafter: them.
		local who = #found == 0 and A.FindNames(what, 2) or {}
		if #who == 1 then U.entry = who[1] end
	end
	local shown = T.ShowTab("crafters")
	local p = T.panes and T.panes.crafters
	if p and p.search and p.search:GetText() ~= U.text then p.search:SetText(U.text) end
	return shown
end

-- ------------------------------------------------------------- the lines

-- The crafters known for sure for an entry.
local function sure(e)
	local n = 0
	for _, c in ipairs(A.For(e)) do if c.sure then n = n + 1 end end
	return n
end

local function count(n)
	if n == 0 then return W().GREY .. "–|r" end
	return n == 1 and ns.T("1 artigiano", "1 crafter") or string.format(ns.T("%d artigiani", "%d crafters"), n)
end

-- The left list: the recipes and then the crafters found, else the
-- professions. Returns the lines, the title, and the sentence of an empty list.
function U.ListLines(limit)
	local lines = {}
	if #(U.text:gsub("%s", "")) >= 2 then
		local found = A.Find(U.text, 40)
		for _, who in ipairs(A.FindNames(U.text, 10)) do found[#found + 1] = who end
		U.at.list = math.max(0, math.min(U.at.list, #found - limit))
		for k = U.at.list + 1, math.min(#found, U.at.list + limit) do
			local e = found[k]
			local on = U.entry and U.entry.spell == e.spell and U.entry.who == e.who
			if e.who then
				lines[#lines + 1] = { on and (W().GOLD_TEXT .. e.name .. "|r") or e.name, W().GREY .. ns.T("artigiano", "crafter") .. "|r", false,
					{ e.name, ns.T("Clic: cosa sa fare e come scrivergli.", "Click: what they can make, and how to write to them.") }, function() U.Choose(e) end }
			else lines[#lines + 1] = { on and (W().GOLD_TEXT .. e.name .. "|r") or e.name, count(sure(e)), e.out or false, not e.out and { e.name, ns.ProfessionLabel(e.slug) } or false, function() U.Choose(e) end } end
		end
		local ix = A.index
		return lines, #found > limit and string.format(ns.T("Trovati: %d", "Found: %d"), #found) or ns.T("Trovati", "Found"),
			ix and ix.reading and ns.T("Leggo le ricette del gioco: un momento.", "Reading the game's recipes: one moment.")
			or ns.T("Nessuna ricetta e nessun artigiano con questo nome. Scrivi una parte del nome, come lo mostra il gioco.", "No recipe and no crafter with this name. Type part of it, as the game shows it.")
	end
	local by, total = A.Professions()
	for _, slug in ipairs(A.CRAFTS) do
		local on = U.entry and not U.entry.spell and U.entry.slug == slug
		local name = ns.ProfessionLabel(slug)
		lines[#lines + 1] = { on and (W().GOLD_TEXT .. name .. "|r") or name, count(by[slug] or 0), false,
			{ name, ns.T("Clic: chi ha questa professione.", "Click: who has this profession.") }, function() U.Choose({ slug = slug, name = name }) end }
	end
	return lines, string.format(ns.T("La rubrica: %d in 30 giorni", "The book: %d in 30 days"), total)
end

-- The crafters on the right: for what is chosen, else the last seen.
function U.CrafterLines(limit, m)
	local e = U.entry
	local list = e and A.For(e) or A.Latest()
	U.at.crafters = math.max(0, math.min(U.at.crafters, #list - limit))
	local lines, w = {}, W()
	for k = U.at.crafters + 1, math.min(#list, U.at.crafters + limit) do
		local c = list[k]
		local skills, said = {}, nil
		for _, slug in ipairs(A.CRAFTS) do
			local n = type(c.r.p) == "table" and c.r.p[slug]
			if n then
				local s = ns.ProfessionLabel(slug) .. (n > 0 and (" " .. n) or "")
				skills[#skills + 1] = s
				if e and e.slug == slug then said = s end
			end
		end
		local what
		if e and e.spell then
			what = c.sure and (w.GREEN .. ns.T("lo sa fare", "can make it") .. "|r") or (w.GREY .. string.format(ns.T("%s: chiedi", "%s: ask"), said or ns.ProfessionLabel(e.slug)) .. "|r")
		else
			what = w.GREY .. (said or table.concat(skills, ", ")) .. "|r"
		end
		local tip = { c.name }
		if #skills > 0 then tip[#tip + 1] = table.concat(skills, ", ") end
		tip[#tip + 1] = c.answered and ns.T("Ha risposto alla tua domanda: è in linea e dice di saperlo fare.", "Answered your question: they are online and say they can make it.")
			or c.online and ns.T("In linea adesso, con questo addon.", "Online now, with this addon.")
			or c.heard and string.format(ns.T("Sentito sulla rete: %s. Forse è ancora in linea: «Chiedi alla rete» lo conferma.", "Heard on the network: %s. Maybe still online: “Ask the network” tells for sure."), ago(ns.Now() - c.heard))
			or string.format(tonumber(c.r.n) and c.r.n >= (tonumber(c.r.t) or 0) - A.FRESH and ns.T("Incontrato sulla rete: %s.", "Met on the network: %s.") or ns.T("Visto in chat: %s.", "Seen in chat: %s."), ago(c.r.t))
		-- On the network now, and a thing to make: the order is a click away.
		local order = ns.Orders and ns.OrdersUI and ns.Orders.On() and (c.heard or c.answered) and true or false
		local good = ns.Orders and ns.Orders.Good(c.name) or 0
		if good > 0 then tip[#tip + 1] = string.format(ns.T("Ordini andati a buon fine con lui: %d.", "Orders that went well with them: %d."), good) end
		tip[#tip + 1] = w.GREY .. (order and (e and e.spell and ns.T("Clic: l'ordine pronto, con il prezzo. Lo mandi tu.", "Click: the order ready, with its price. You send it.") or ns.T("Clic: la chat con questo artigiano.", "Click: the chat with this crafter."))
			or ns.T("Clic: scrive un sussurro nella chat. Lo mandi tu, con Invio.", "Click: writes a whisper in the chat box. You send it, with Enter.")) .. "|r"
		tip[#tip + 1] = w.GREY .. ns.T("Clic destro: toglilo dalla rubrica.", "Right click: take them off the book.") .. "|r"
		lines[#lines + 1] = { c.name .. "  " .. what, c.answered and (w.GREEN .. ns.T("ha risposto", "has answered") .. "|r") or c.online and (w.GREEN .. ns.T("in linea", "online") .. "|r")
			or c.heard and ago(ns.Now() - c.heard) or (w.GREY .. ago(c.r.t) .. "|r"), false, tip,
			function() if order then ns.Orders.Open(c.name, e) else A.Whisper(c.name, e or {}, m) end end, function()
				A.Hide(c.name)
				if e and e.who then U.Choose(nil) end
			end }
	end
	local title = e and e.who and ns.T("In rubrica", "In the book") or e and ns.T("Chi può farlo", "Who can make it") or ns.T("Visti per ultimi", "Last seen")
	if #list > limit then title = title .. " · " .. #list end
	-- A character of the account who can: no need to ask anybody.
	if e and e.spell then
		local own, me = A.Own(e.spell)
		if me then title = title .. " · " .. ns.T("lo sai fare tu", "you can make it")
		elseif own[1] then title = title .. " · " .. string.format(ns.T("lo sa fare %s, tuo", "%s, yours, can make it"), own[1]) end
	end
	local empty = e and ns.T("Nessuno in rubrica, per ora: chiedi in chat col pulsante qui sopra.", "Nobody in the book yet: ask in chat with the button above.")
		or ns.T("La rubrica si riempie da sola con chi offre i suoi servizi in chat: resta in città, nel canale Commercio.", "The book fills by itself with those who offer their services in chat: stay in a city, in the Trade channel.")
	return lines, title, empty
end

-- The requests of other players the account can fulfil.
function U.AskLines(limit)
	local list, lines, w = {}, {}, W()
	-- The orders open first (Orders.lua), then who asked.
	for _, o in ipairs(ns.Orders and ns.OrdersUI and ns.Orders.List() or {}) do if ns.Orders.IsOpen(o) then list[#list + 1] = { order = o } end end
	for _, a in ipairs(A.Asks()) do list[#list + 1] = a end
	U.at.asks = math.max(0, math.min(U.at.asks, #list - limit))
	local function orderLine(o)
		local v = ns.Orders.Where(o)
		local text = string.format(o.mine and ns.T("Ordine a %s: %s", "Order to %s: %s") or ns.T("Ordine da %s: %s", "Order from %s: %s"), o.who, ns.Orders.What(o))
		local answer = o.state == "new" and not o.mine or o.state == "price" and o.mine
		return { answer and (w.GOLD_TEXT .. text .. "|r") or text, ns.Coins(o.ask or o.pay), false,
			{ text, ns.Orders.Terms(o), v.text, w.GREY .. ns.T("Clic: apre l'ordine.", "Click: opens the order.") .. "|r" }, function() ns.Orders.Show(o.who) end }
	end
	local function askLine(a)
		local text = A.AskText(a)
		local tip = { text, a.text }
		if not a.me then tip[#tip + 1] = string.format(ns.T("Lo sa fare %s, non questo personaggio.", "%s can make it, not this character."), table.concat(a.can, ", ")) end
		tip[#tip + 1] = w.GREY .. ns.T("Clic: scrive la risposta nella chat. La mandi tu, con Invio.", "Click: writes the reply in the chat box. You send it, with Enter.") .. "|r"
		tip[#tip + 1] = w.GREY .. ns.T("Clic destro: togli la richiesta.", "Right click: remove the request.") .. "|r"
		return { a.me and text or (w.GREY .. text .. "|r"), a.answered and (ns.TICK .. " " .. ns.T("risposto", "answered")) or (w.GREY .. ago(a.last) .. "|r"), a.item or false, tip,
			function() A.Reply(a) end, function() A.Dismiss(a) end }
	end
	for k = U.at.asks + 1, math.min(#list, U.at.asks + limit) do
		lines[#lines + 1] = list[k].order and orderLine(list[k].order) or askLine(list[k])
	end
	return lines, string.format(ns.T("Cercano te · %d", "Looking for you · %d"), #list),
		ns.T("Nessuna richiesta che i tuoi personaggi sanno esaudire negli ultimi 15 minuti.", "No request your characters can fulfil in the last 15 minutes.")
end

-- ------------------------------------------------------------- the view

local function button(p, width, height, click, tip)
	local b = ns.Theme.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	b:SetSize(width, height)
	b:SetScript("OnClick", function() ns.Safe(click) end)
	b:SetScript("OnEnter", function(self) ns.Safe(function() tipLines(self, tip()) end) end)
	b:SetScript("OnLeave", hideTip)
	return b
end

local function wheel(col, key)
	for _, b in ipairs(col.rows) do
		if b.EnableMouseWheel then b:EnableMouseWheel(true) end
		b:SetScript("OnMouseWheel", function(_, delta)
			U.at[key] = math.max(0, U.at[key] - delta)
			ns.Safe(U.Refresh)
		end)
	end
end

local function wrapped(p, lines)
	local fs = W().text(p, "GameFontHighlightSmall", 372)
	if fs.SetWordWrap then fs:SetWordWrap(true) end
	if fs.SetMaxLines then fs:SetMaxLines(lines) end
	if fs.SetJustifyV then fs:SetJustifyV("TOP") end
	return fs
end

function U.Build(p)
	local w = W()
	p.search = CreateFrame("EditBox", "AzerothCapitalCrafterSearch", p, "InputBoxTemplate")
	p.search:SetSize(200, 22)
	p.search:SetPoint("TOPLEFT", p, "TOPLEFT", P.x + 8, -6)
	p.search:SetAutoFocus(false)
	p.search:SetText(U.text)
	p.search:SetScript("OnTextChanged", function(self, byHand)
		if byHand then ns.Debounce("craftersearch", 0.25, function() U.Search(self:GetText()) end) end
	end)
	p.search:SetScript("OnEnterPressed", function(self)
		if self.ClearFocus then self:ClearFocus() end
		U.Search(self:GetText())
	end)
	p.search:SetScript("OnEscapePressed", function(self)
		self:SetText("")
		if self.ClearFocus then self:ClearFocus() end
		U.Search("")
	end)
	p.hint = w.text(p, "GameFontDisableSmall", P.w - 220)
	p.hint:SetPoint("LEFT", p.search, "RIGHT", 10, 0)
	p.hint:SetText(ns.T("cosa, o chi", "what, or who"))
	p.list = w.column(p, "", P.x, P.listTop, P.w, P.rows, P.right)
	wheel(p.list, "list")

	-- The network's card (Network.lua).
	p.netTitle = w.text(p, "GameFontNormalSmall", P.w - 176)
	p.net = wrapped(p, 3)
	p.net:SetWidth(P.w)
	p.netRule = w.hairline(p, P.x, -300, P.w)
	p.netButton = button(p, 76, 20, function() if ns.Network then ns.Network.Press() end end, function() return ns.Network and ns.Network.CardTip() end)
	-- Everybody's chat and the orders, in their own window (OrdersUI.lua).
	p.netChat = button(p, 86, 20, function() if ns.OrdersUI then ns.Orders.Show() end end, function()
		return { ns.T("Chat e ordini", "Chat and orders"), ns.T("La finestra della rete: la chat di chi ha questo addon, a parte da quella del gioco, e gli ordini con gli artigiani: prezzo, risposta e dove trovarvi.",
			"The network's window: the chat of those with this addon, apart from the game's, and the orders with the crafters: the price, the answer and where to meet.") }
	end)

	p.name = w.text(p, "GameFontNormalLarge", 372)
	p.name:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx, -8)
	p.cost = wrapped(p, 2)
	p.cost:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx, -30)
	p.verdict = wrapped(p, 2)
	p.verdict:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx, -58)
	-- What is chosen, asked in the Trade channel; with the book off, on.
	p.ask = button(p, 160, 22, function()
		if not A.On() then
			A.SetOn(true)
			U.Refresh()
		elseif U.entry then
			A.PrepareRequest(U.entry, p.m)
		end
	end, function()
		if not A.On() then return { ns.T("Accendi la rubrica", "Turn the book on"), U.About() } end
		if not U.entry then return nil end
		return { ns.T("Chiedi in chat", "Ask in chat"), ns.T("Scrive la richiesta per il canale Commercio nella chat: la mandi tu, con Invio.", "Writes the request for the Trade channel in the chat box: you send it, with Enter."),
			w.GREY .. "«" .. A.RequestText(U.entry, p.m) .. "»|r" }
	end)
	p.ask:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx, -88)
	-- The same, asked to the copies of the addon online: a hidden message,
	-- nothing in the chat.
	p.askNet = button(p, 160, 22, function()
		if ns.Network and U.entry then ns.Network.Ask(U.entry) end
		U.Refresh()
	end, function()
		return { ns.T("Chiedi alla rete", "Ask the network"),
			ns.T("Lo chiede a chi è in linea con questo addon, con un messaggio nascosto: in chat non compare niente. Chi lo sa fare risponde da solo e compare qui sotto; per mezz'ora anche chi arriva dopo.",
				"Asks those online with this addon, with a hidden message: nothing shows in the chat. Those who can make it answer by themselves and show up below; for half an hour, those who come later too.") }
	end)
	p.askNet:SetPoint("LEFT", p.ask, "RIGHT", 8, 0)
	p.crafters = w.column(p, "", P.rx, -120, 372, P.crafters, 90)
	wheel(p.crafters, "crafters")
	p.asks = w.column(p, "", P.rx, -270, 372, P.asks, 90)
	wheel(p.asks, "asks")
end

-- What the book is, in two sentences.
function U.About()
	return ns.T("Legge chi offre i suoi servizi nei canali di chat e lo tiene qui per 30 giorni, solo sul tuo computer. Non scrive a nessuno.",
		"Reads who offers their services in the chat channels and keeps them here for 30 days, on your computer only. It writes to nobody.")
end

-- The view at the pane's size: the left column as it is, the right one as
-- wide as what is left; the rows by the height, the requests a third.
function U.Layout(p, w, h)
	p.w, p.h = w, h
	local net = ns.Network ~= nil and P.netH or 0
	p.list:Place(P.listTop, math.max(3, math.min(P.rows, math.floor((h + P.listTop - 20 - net - 6) / 20))))
	p.netRule:ClearAllPoints()
	p.netRule:SetPoint("TOPLEFT", p, "TOPLEFT", P.x, -(h - net))
	p.net:ClearAllPoints()
	p.net:SetPoint("TOPLEFT", p, "TOPLEFT", P.x, -(h - net) - 32)
	p.netTitle:ClearAllPoints()
	p.netTitle:SetPoint("TOPLEFT", p, "TOPLEFT", P.x, -(h - net) - 11)
	p.netButton:ClearAllPoints()
	p.netButton:SetPoint("TOPLEFT", p, "TOPLEFT", P.x + P.w - 76, -(h - net) - 7)
	p.netChat:ClearAllPoints()
	p.netChat:SetPoint("RIGHT", p.netButton, "LEFT", -4, 0)
	local rw = math.max(240, w - P.rx - 12)
	p.name:SetWidth(rw)
	p.cost:SetWidth(rw)
	p.verdict:SetWidth(rw)
	local half = math.min(180, math.floor((rw - 8) / 2))
	p.ask:SetWidth(half)
	p.askNet:SetWidth(half)
	-- (Two titles of 20 and a gap of 10 over the rows of both.)
	local rows = math.max(4, math.floor((h - 120 - 50) / 20))
	local asks = math.max(2, math.min(P.asks, math.floor(rows / 3)))
	local crafters = math.max(2, math.min(P.crafters, rows - asks))
	p.crafters:Resize(P.rx, rw)
	p.crafters:Place(-120, crafters)
	p.asks:Resize(P.rx, rw)
	p.asks:Place(-120 - 20 - crafters * 20 - 10, asks)
end

function U.Fill(p)
	local w = W()
	if not p.h then U.Layout(p, 760, 364) end
	A.Index()
	local on = A.On()
	local lines, title, empty = U.ListLines(p.list:Capacity())
	p.list:SetTitle(title)
	p.list:Fill(lines, empty)

	local e = U.entry
	local price = e and e.spell and A.Price(e) or nil
	p.m = price and price.m or nil
	if not on then
		p.name:SetText(ns.T("La rubrica è spenta", "The book is off"))
		p.cost:SetText(w.GREY .. U.About() .. "|r")
		p.verdict:SetText("")
	elseif not e then
		p.name:SetText(ns.T("Chi te lo crea", "Who can make it for you"))
		p.cost:SetText(w.GREY .. ns.T("Cerca un oggetto o un incantamento: vedi quanto valgono i materiali, a quanto si compra già fatto e chi lo sa fare.",
			"Search an item or an enchant: see what its materials are worth, what it costs already made and who can make it.") .. "|r")
		p.verdict:SetText("")
	else
		p.name:SetText(e.name or ns.ProfessionLabel(e.slug) or "")
		if e.spell then
			local first, second = A.PriceLines(price)
			p.cost:SetText(first or "")
			p.verdict:SetText(second and (w.GOLD_TEXT .. second .. "|r") or "")
		elseif e.who then
			local r = A.Book()[e.who]
			local n = type(r) == "table" and A.Recipes(r) or 0
			p.cost:SetText(w.GREY .. (n == 0 and ns.T("Non ha ancora mostrato ricette: chiedigli cosa sa fare.", "They have shown no recipe yet: ask what they can make.")
				or n == 1 and ns.T("Una ricetta vista di questo artigiano.", "One recipe of this crafter seen.")
				or string.format(ns.T("Ricette viste di questo artigiano: %d.", "Recipes of this crafter seen: %d."), n)) .. "|r")
			p.verdict:SetText("")
		else
			p.cost:SetText(w.GREY .. ns.T("Chi ha questa professione, visto in chat. Per il prezzo, cerca la cosa che vuoi.", "Who has this profession, seen in chat. For the price, search the thing you want.") .. "|r")
			p.verdict:SetText("")
		end
	end
	p.unnamed = price ~= nil and p.cost:GetText() ~= nil and p.cost:GetText():find("#%d") ~= nil
	p.ask:SetText(on and ns.T("Chiedi in chat", "Ask in chat") or ns.T("Accendi la rubrica", "Turn the book on"))
	if on and (not e or e.who) then p.ask:Hide() else p.ask:Show() end
	local N = ns.Network
	local _, answers, waiting = nil, 0, false
	if N and e and e.spell then _, answers, waiting = N.Asked(e.spell) end
	p.askNet:SetText(waiting and ((answers or 0) == 0 and ns.T("Chiesto", "Asked") or string.format(ns.T("Risposte: %d", "Answers: %d"), answers)) or ns.T("Chiedi alla rete", "Ask the network"))
	if N and N.On() and e and e.spell then p.askNet:Show() else p.askNet:Hide() end

	lines, title, empty = U.CrafterLines(p.crafters:Capacity(), p.m)
	p.crafters:SetTitle(title)
	p.crafters:Fill(on and lines or {}, on and empty or ns.T("Spenta, non ricorda nessuno.", "Off, it remembers nobody."))
	lines, title, empty = U.AskLines(p.asks:Capacity())
	p.asks:SetTitle(title)
	p.asks:Fill(on and lines or {}, on and empty or ns.T("Spenta, non legge le richieste.", "Off, it does not read requests."))

	if N then
		local head, label, text = N.Card()
		p.netTitle:SetText(head)
		p.netButton:SetText(label)
		p.net:SetText(w.GREY .. text .. "|r")
	end
	for _, x in ipairs({ p.net, p.netTitle, p.netButton, p.netRule }) do if N then x:Show() else x:Hide() end end
	local unread = ns.Orders and ns.Orders.Unread() + ns.Orders.Waiting() or 0
	p.netChat:SetText(unread > 0 and string.format(ns.T("Chat (%d)", "Chat (%d)"), math.min(99, unread)) or ns.T("Chat", "Chat"))
	if N and N.On() and ns.OrdersUI then p.netChat:Show() else p.netChat:Hide() end
end

if T and T.TABS then
	-- After the enchanting requests, in their tab (Terminal.lua T.GROUPS).
	for i, tab in ipairs(T.TABS) do
		if tab.id == "services" then
			table.insert(T.TABS, i + 1, { id = "crafters", label = { "Artigiani", "Crafters" }, build = U.Build, fill = U.Fill, layout = U.Layout })
			break
		end
	end
end
A.OnChange(U.Refresh)
-- A material's name the client had not loaded yet.
ns.On("GET_ITEM_INFO_RECEIVED", function()
	local p = T.panes and T.panes.crafters
	if p and p.unnamed then ns.Debounce("crafternames", 0.3, U.Refresh) end
end)
