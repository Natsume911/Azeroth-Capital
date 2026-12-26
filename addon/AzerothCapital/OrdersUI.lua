-- Azeroth Capital — the network's window (Orders.lua): on the left
-- everybody's room and the players with an order or a talk open, on the
-- right the order with its buttons, what was said, the phrases. And the
-- line under the game's trade window, with what was agreed beside what is
-- there.
--
-- Nothing is typed here and nothing is sent to the chat by the addon:
-- «Write» opens the game's own chat box aimed at the room or at the
-- player, who writes and presses Enter. A name's right click opens the
-- game's own menu (whisper, invite, ignore, report).

local _, ns = ...
local O = ns.Orders
local U = { who = nil }
ns.OrdersUI = U

local floor, max, min = math.floor, math.max, math.min
local WIDTH, HEIGHT, LEFT, ROWS = 660, 440, 176, 13
local RX = LEFT + 24
local RW = WIDTH - RX - 12
local STRIP, PHRASES = 118, 6
local WHITE8_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local function T(it, en) return ns.T(it, en) end
local function X(name, text) return ns.Theme.Hex(name) .. text .. "|r" end
local TONE = { good = "gain", bad = "loss" }
local function toned(v) return v.tone and TONE[v.tone] and X(TONE[v.tone], v.text) or v.text end
local function clock() return GetTime and GetTime() or ns.Now() end

local function hideTip() if GameTooltip then GameTooltip:Hide() end end
local function tip(owner, lines)
	if not (GameTooltip and lines and lines[1]) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	for i, line in ipairs(lines) do
		if i == 1 then GameTooltip:AddLine(tostring(line), 0.85, 0.72, 0.4) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
	end
	GameTooltip:Show()
end
local function button(parent, width, height, kind)
	local b = ns.Theme.Button(CreateFrame("Button", nil, parent, "UIPanelButtonTemplate"), kind)
	b:SetSize(width, height or 20)
	b.tips = false
	b:SetScript("OnEnter", function(self) if self.tips then tip(self, self.tips) end end)
	b:SetScript("OnLeave", hideTip)
	return b
end

-- ------------------------------------------------------------ what it says

-- Whether the window shows a player's talk (or the room) now.
function U.Showing(who) return U.frame ~= nil and U.frame:IsShown() and U.who == who end

-- What an order's strip shows for a player: { key, title, item, terms,
-- text, tone, count, side, fee (the steppers: what each shows), buttons =
-- { { label, click, main, tip } … }, place }; nil when there is nothing.
function U.Strip(who)
	if who == O.ALL then return nil end
	-- (What waits for this player's answer comes before what they are
	-- preparing.)
	local list, opens, ask = O.List(who), {}, nil
	for _, o in ipairs(list) do
		if O.IsOpen(o) then
			opens[#opens + 1] = o
			if not ask and (o.state == "new" and not o.mine or o.state == "price" and o.mine) then ask = o end
		end
	end
	local d = not ask and O.drafts[who]
	local s = { buttons = {} }
	local function add(label, click, main, tips) s.buttons[#s.buttons + 1] = { label = label, click = click, main = main, tip = tips } end
	if d then
		local q = O.Quote(d)
		s.key, s.draft = "draft", d
		s.title = string.format(T("Ordina: %s", "Order: %s"), d.name)
		s.item = q.p and q.p.out or nil
		s.count, s.side, s.fee = tostring(d.n), d.side == "b" and T("materiali: miei", "materials: mine") or T("materiali: suoi", "materials: theirs"), ns.Coins(d.fee)
		s.terms = O.Terms({ side = d.side, mine = true, pay = q.pay })
		local lack = q.p and q.p.m and q.p.m.missing or {}
		if q.dear then
			s.text, s.tone = string.format(T("Conti i materiali e fanno %s: già fatto all'asta costa %s.", "With the materials it comes to %s: already made, the auction house asks %s."), ns.Coins(q.total), ns.Coins(q.bought)), "bad"
		elseif q.total and q.bought then
			s.text, s.tone = string.format(T("In tutto %s, materiali compresi: già fatto all'asta costa %s.", "%s in all, materials included: already made, the auction house asks %s."), ns.Coins(q.total), ns.Coins(q.bought)), "good"
		elseif q.total then
			s.text = string.format(T("In tutto %s, materiali compresi.", "%s in all, materials included."), ns.Coins(q.total))
		else
			s.text = T("Il valore dei materiali non è noto: scansiona la casa d'aste per saperlo.", "The materials' value is not known: scan the auction house to learn it.")
		end
		add(T("Manda l'ordine", "Send the order"), function()
			local ok, why = O.Send(who, q.pay)
			if not ok and why then ns.Flash(why) end
		end, true, { T("Manda l'ordine", "Send the order"), T("Solo a questo giocatore, con un messaggio nascosto: la cosa, quante, il prezzo e la zona in cui sei. Risponde con un clic. Non sposta oro né oggetti: quello lo fate voi, con lo scambio del gioco.",
			"To this player only, with a hidden message: the thing, how many, the price and the zone you are in. They answer with a click. It moves no gold and no item: you do that, with the game's trade.") })
		if d.side == "b" and #lack > 0 then
			add(T("Trova i materiali", "Find the materials"), function() ns.Services.FindMaterials({ spell = d.spell }) end, false,
				{ T("Trova i materiali", "Find the materials"), T("All'asta aperta cerca il primo che ti manca; altrimenti ti dà il nome da copiare.", "At the open auction house it searches the first one you lack; otherwise it gives you the name to copy.") })
		end
		add(T("Lascia stare", "Never mind"), function()
			O.drafts[who] = nil
			U.Refresh()
		end)
		return s
	end
	-- The one the player went to with «>», else what waits for an answer.
	local o, nth = ask or list[1], 1
	for _, x in ipairs(opens) do if x == U.picked then o = x end end
	if not o then return nil end
	for i, x in ipairs(opens) do if x == o then nth = i end end
	s.order, s.key = o, o.id .. o.state .. tostring(o.ask or o.pay)
	local rec = ns.Artisans.Record(o.spell)
	s.item = type(rec) == "table" and tonumber(rec.out) or nil
	s.title = string.format(o.mine and T("Il tuo ordine: %s", "Your order: %s") or T("Vuole: %s", "Wants: %s"), O.What(o))
	if #opens > 1 then
		s.title = string.format("%d/%d · %s", nth, #opens, s.title)
		s.next = opens[nth % #opens + 1]
	end
	s.terms = O.Terms(o)
	local v = O.Where(o)
	s.text, s.tone = v.text, v.tone
	local no = function() O.Refuse(o) end
	if U.counter and U.counter.o == o and o.state == "new" and not o.mine then
		local c = U.counter
		s.key, s.fee, s.counter = "counter" .. o.id, ns.Coins(c.pay), c
		s.terms = O.Terms(o, c.pay)
		local w = O.Worth(o, c.pay)
		s.text, s.tone = w.text, w.tone
		add(T("Chiedi questo", "Ask this"), function()
			U.counter = nil
			O.Counter(o, c.pay)
		end, true)
		add(T("Indietro", "Back"), function()
			U.counter = nil
			U.Refresh()
		end)
	elseif o.state == "new" and not o.mine then
		local price = o.pay
		add(T("Accetta", "Accept"), function() O.Accept(o, price) end, true, { T("Accetta", "Accept"), T("Gli dice di sì e in che zona sei. Lo scambio lo fate voi, quando vi trovate.", "Tells them yes, and the zone you are in. You make the trade yourselves, when you meet.") })
		add(T("Altro prezzo", "Another price"), function()
			U.counter = { o = o, pay = O.Step(o.pay, 1) }
			U.Refresh()
		end, false, { T("Altro prezzo", "Another price"), T("Una volta sola per ordine: poi dice sì o no.", "Once for an order: then they say yes or no.") })
		add(T("No", "No"), no)
	elseif o.state == "price" then
		if o.mine then
			local price = o.ask
			add(string.format(T("Va bene %s", "Agree to %s"), ns.Coins(price)), function() O.Accept(o, price) end, true)
			add(T("No", "No"), no)
		else
			add(T("Ritira", "Withdraw"), no)
		end
	elseif o.state == "new" then
		if o.lost then add(T("Scrivigli", "Whisper them"), function() ns.Artisans.Whisper(o.who, { spell = o.spell, name = O.Name(o.spell) }) end, true) end
		add(T("Ritira", "Withdraw"), no)
	elseif o.state == "yes" then
		if o.spot then
			add(T("Portami lì", "Take me there"), function() ns.Places.Go({ map = o.spot.map, x = o.spot.x, y = o.spot.y, n = o.who, z = O.Zone(o.spot.map) }) end, true)
		end
		add(T("Fatto", "Done"), function() O.Done(o) end, not o.spot, { T("Fatto", "Done"), T("Si segna da solo quando lo scambio va a buon fine: premilo se non l'ha fatto.", "It is marked by itself when the trade goes through: press it if it was not.") })
		add(T("Annulla l'ordine", "Call it off"), no)
	else
		if o.mine then
			add(T("Ordina ancora", "Order again"), function()
				O.Draft(who, { spell = o.spell, name = O.Name(o.spell) })
				U.Refresh()
			end)
		end
	end
	return s
end

-- A line of a talk as the window draws it.
function U.LineText(who, l)
	local at = X("muted", date("%H:%M", l.at)) .. " "
	if l.note then return at .. X("accent", l.text) end
	local name = tostring(l.who or "")
	if l.mine then return at .. X("gain", name) .. ": " .. l.text end
	local n = ns.Network and ns.Network.ChannelNumber() or 0
	return at .. X("accent", string.format("|Hplayer:%s:%d:%s:%s|h[%s]|h", name, l.id or 0, who == O.ALL and "CHANNEL" or "WHISPER", who == O.ALL and n or name:upper(), name)) .. ": " .. l.text
end

-- What an empty talk says instead.
function U.Empty(who)
	local N = ns.Network
	if not O.On() then
		return T("La rete degli artigiani è spenta. Accendila per vedere chi è in linea, scrivere a tutti e mandare ordini.", "The crafters' network is off. Turn it on to see who is online, write to everybody and send orders.") .. "\n\n" .. N.Shares()
	elseif who == O.ALL and N.state == "fallback" then
		return T("Il canale nascosto non risponde: la chat di tutti non è disponibile, gli ordini sì.", "The hidden channel does not answer: everybody's chat is not available, orders are.")
	elseif who == O.ALL and N.state ~= "channel" then
		return T("La rete si collega: ci vuole mezzo minuto.", "The network is connecting: it takes half a minute.")
	elseif who == O.ALL then
		return T("Qui leggi chi ha questo addon con la rete accesa. Premi «Scrivi» e la chat del gioco si apre già su questo canale: la riga la mandi tu, con Invio, e la leggono tutti, come in Commercio.",
			"Here you read those with this addon and the network on. Press “Write” and the game's chat opens on this channel: you send the line, with Enter, and everybody reads it, as in Trade.")
	end
	return T("Qui leggi i sussurri con questo giocatore e gli ordini tra voi. Niente viene salvato della chat.", "Here you read the whispers with this player and the orders between you. Nothing of the chat is saved.")
end

-- The left list: { who, text, right, tip } for each row.
function U.Rows()
	local N = ns.Network
	local all = O.Unread(O.ALL)
	local rows = { { who = O.ALL, text = O.On() and N.state == "channel" and string.format(T("Tutti (%d in linea)", "Everyone (%d online)"), N.Count()) or T("Tutti", "Everyone"),
		right = all > 0 and X("accent", tostring(min(99, all))) or "" } }
	for _, x in ipairs(O.People()) do
		local o, right = x.order, ""
		if o and O.IsOpen(o) then
			if o.state == "new" and not o.mine then right = X("accent", T("ordina", "orders"))
			elseif o.state == "price" and o.mine then right = X("accent", ns.Coins(o.ask))
			elseif o.state == "yes" then right = X("gain", T("d'accordo", "agreed"))
			else right = X("muted", T("aspetta", "waiting")) end
		end
		if (x.unread or 0) > 0 and right == "" then right = X("accent", tostring(min(99, x.unread))) end
		rows[#rows + 1] = { who = x.who, text = x.who, right = right }
	end
	return rows
end

-- ------------------------------------------------------------- the window

-- A click counts only when the strip has not just changed under the mouse:
-- a new price never takes the place of the one being accepted.
local function press(b)
	if not b.act or clock() < (U.hold or 0) then return end
	U.own = true
	ns.Safe(b.act)
	U.own = nil
	U.Refresh()
end

-- The game's own menu on a player's name.
local function playerMenu(name, id, kind)
	if type(FriendsFrame_ShowDropdown) ~= "function" then return false end
	return (pcall(FriendsFrame_ShowDropdown, name, 1, id, kind, DEFAULT_CHAT_FRAME))
end

function U.OnLink(link, text, mouse)
	local name, id, kind = tostring(link):match("^player:([^:]+):?(%d*):?(%a*)")
	if name then
		if mouse == "RightButton" then return playerMenu(name, tonumber(id), kind) end
		return O.Open(name)
	end
	if SetItemRef then return (pcall(SetItemRef, link, text, mouse, DEFAULT_CHAT_FRAME)) end
end

function U.Build()
	if U.frame then return U.frame end
	local w = ns.Terminal.W
	local f = CreateFrame("Frame", "AzerothCapitalNetwork", UIParent, WHITE8_TEMPLATE)
	f:SetSize(WIDTH, HEIGHT)
	f:SetFrameStrata("HIGH")
	ns.Theme.Surface(f, "window")
	f:Hide()
	ns.Windows.Attach(f, "network", nil, function(frame) frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40) end)
	ns.Windows.Escape("AzerothCapitalNetwork")
	f.title = w.text(f, "GameFontNormal", WIDTH - 60)
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -9)
	f.title:SetText(T("Rete degli artigiani: chat e ordini", "Crafters' network: chat and orders"))
	f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 2, 2)
	f.close:SetScript("OnClick", function() f:Hide() end)
	w.hairline(f, 12, -28, WIDTH - 24)

	f.rows = {}
	for i = 1, ROWS do
		local b = CreateFrame("Button", nil, f)
		b:SetSize(LEFT, 24)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -34 - (i - 1) * 24)
		if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints(b)
		ns.Theme.Tint(hl, "hover")
		b.on = b:CreateTexture(nil, "BACKGROUND")
		b.on:SetAllPoints(b)
		ns.Theme.Tint(b.on, "hover")
		b.left = w.text(b, "GameFontHighlightSmall", LEFT - 70)
		b.left:SetPoint("LEFT", b, "LEFT", 6, 0)
		b.right = w.text(b, "GameFontHighlightSmall", 60, "RIGHT")
		b.right:SetPoint("RIGHT", b, "RIGHT", -4, 0)
		b.who = false
		b:SetScript("OnClick", function(self, mouse)
			if not self.who then return end
			if mouse == "RightButton" and self.who ~= O.ALL then return playerMenu(self.who, nil, "WHISPER") end
			ns.Safe(U.Select, self.who)
		end)
		b:SetScript("OnEnter", function(self)
			if self.who == O.ALL then
				tip(self, { T("Tutti", "Everyone"), T("La chat di chi ha questo addon con la rete accesa. È un canale aperto: chi ci entra la legge.", "The chat of those with this addon and the network on. It is an open channel: whoever joins it reads it.") })
			elseif self.who then
				local good = O.Good(self.who)
				tip(self, { self.who, good > 0 and string.format(T("Ordini andati a buon fine con lui: %d.", "Orders that went well with them: %d."), good) or T("Nessun ordine concluso insieme, finora.", "No order completed together so far."),
					T("Clic destro: il menu del gioco (invita, ignora, segnala).", "Right click: the game's menu (invite, ignore, report).") })
			end
		end)
		b:SetScript("OnLeave", hideTip)
		f.rows[i] = b
	end
	f.taking = button(f, LEFT, 22)
	f.taking:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 12)
	f.taking:SetScript("OnClick", function()
		ns.Safe(function() if O.On() then O.SetTaking(not O.Taking()) elseif ns.Network then ns.Network.SetOn(true) end end)
		U.Refresh()
	end)

	-- The order.
	local s = CreateFrame("Frame", nil, f, WHITE8_TEMPLATE)
	s:SetSize(RW, STRIP)
	s:SetPoint("TOPLEFT", f, "TOPLEFT", RX, -36)
	ns.Theme.Surface(s, "card")
	s.icon = s:CreateTexture(nil, "ARTWORK")
	s.icon:SetSize(30, 30)
	s.icon:SetPoint("TOPLEFT", s, "TOPLEFT", 8, -8)
	s.title = w.text(s, "GameFontNormal", RW - 90)
	s.title:SetPoint("TOPLEFT", s, "TOPLEFT", 46, -7)
	s.terms = w.text(s, "GameFontHighlightSmall", RW - 58)
	s.terms:SetPoint("TOPLEFT", s, "TOPLEFT", 46, -25)
	s.status = w.text(s, "GameFontHighlightSmall", RW - 16)
	s.status:SetPoint("TOPLEFT", s, "TOPLEFT", 8, -44)
	if s.status.SetWordWrap then s.status:SetWordWrap(true) end
	if s.status.SetMaxLines then s.status:SetMaxLines(2) end
	s.more = button(s, 24, 18)
	s.more:SetText(">")
	s.more:SetPoint("TOPRIGHT", s, "TOPRIGHT", -6, -6)
	s.more:SetScript("OnClick", function()
		U.picked, U.counter, U.own = U.view and U.view.next or nil, nil, true
		U.Refresh()
		U.own = nil
	end)
	-- How many, whose materials, the fee: nothing is typed.
	local function stepper(x, width, change)
		local c = {}
		c.less = button(s, 20, 20)
		c.less:SetText("-")
		c.less:SetPoint("TOPLEFT", s, "TOPLEFT", x, -68)
		c.value = w.text(s, "GameFontHighlight", width, "CENTER")
		c.value:SetPoint("LEFT", c.less, "RIGHT", 2, 0)
		c.more = button(s, 20, 20)
		c.more:SetText("+")
		c.more:SetPoint("LEFT", c.less, "RIGHT", width + 4, 0)
		local function step(way)
			U.own = true
			ns.Safe(change, way)
			U.Refresh()
			U.own = nil
		end
		c.less:SetScript("OnClick", function() step(-1) end)
		c.more:SetScript("OnClick", function() step(1) end)
		return c
	end
	s.count = stepper(8, 28, function(way) if U.view and U.view.draft then O.DraftN(U.view.draft, way) end end)
	s.side = button(s, 150, 20)
	s.side:SetPoint("TOPLEFT", s, "TOPLEFT", 92, -68)
	s.side:SetScript("OnClick", function()
		local d = U.view and U.view.draft
		if d and not O.DraftSide(d) then ns.Flash(T("Il valore dei materiali non è noto: scansiona la casa d'aste.", "The materials' value is not known: scan the auction house.")) end
		U.Refresh()
	end)
	s.fee = stepper(258, 84, function(way)
		local v = U.view or {}
		if v.draft then
			O.DraftFee(v.draft, way)
		elseif v.counter then
			v.counter.pay = max(O.STEPS[1], O.Step(v.counter.pay, way))
		end
	end)
	s.feeName = w.text(s, "GameFontDisableSmall", 60)
	s.feeName:SetPoint("LEFT", s.fee.more, "RIGHT", 6, 0)
	s.buttons = {}
	for i = 1, 4 do
		local b = button(s, 104, 22)
		b.act = false
		b:SetScript("OnClick", press)
		s.buttons[i] = b
	end
	f.strip = s

	-- What was said.
	local m = CreateFrame("ScrollingMessageFrame", nil, f)
	m:SetFontObject(GameFontHighlightSmall)
	m:SetJustifyH("LEFT")
	if m.SetFading then m:SetFading(false) end
	if m.SetMaxLines then m:SetMaxLines(O.ROOM) end
	if m.SetSpacing then m:SetSpacing(2) end
	if m.SetIndentedWordWrap then m:SetIndentedWordWrap(true) end
	if m.SetHyperlinksEnabled then m:SetHyperlinksEnabled(true) end
	m:EnableMouseWheel(true)
	m:SetScript("OnMouseWheel", function(self, delta) if delta > 0 then self:ScrollUp() else self:ScrollDown() end end)
	m:SetScript("OnHyperlinkClick", function(_, link, text, mouse) ns.Safe(U.OnLink, link, text, mouse) end)
	f.lines = m
	f.empty = w.text(f, "GameFontDisableSmall", RW - 20)
	if f.empty.SetWordWrap then f.empty:SetWordWrap(true) end
	if f.empty.SetMaxLines then f.empty:SetMaxLines(9) end

	f.phrases = {}
	local each = floor((RW - (PHRASES - 1) * 4) / PHRASES)
	for i = 1, PHRASES do
		local b = button(f, each, 20)
		b:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", RX + (i - 1) * (each + 4), 40)
		b.act = false
		b:SetScript("OnClick", press)
		f.phrases[i] = b
	end
	f.write = button(f, 150, 22, "primary")
	f.write:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", RX, 12)
	f.write:SetScript("OnClick", function()
		if not O.On() then
			if ns.Network then ns.Network.SetOn(true) end
		elseif not O.Write(U.who) then
			ns.Flash(U.Empty(O.ALL))
		end
		U.Refresh()
	end)
	f.trade = button(f, 110, 22)
	f.trade:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 12)
	f.trade:SetScript("OnClick", function()
		local ok, why = O.Trade(U.who)
		if not ok and why then ns.Flash(why) end
	end)
	f.invite = button(f, 110, 22)
	f.invite:SetPoint("RIGHT", f.trade, "LEFT", -4, 0)
	f.invite:SetScript("OnClick", function()
		-- (In everybody's room: the guild told of the network.)
		if U.who == O.ALL then return ns.Network.InviteGuild() end
		local ok, why = O.Invite(U.who)
		if not ok and why then ns.Flash(why) end
	end)
	f.craft = button(f, 130, 22)
	f.craft:SetPoint("RIGHT", f.invite, "LEFT", -4, 0)
	f.craft:SetScript("OnClick", function() ns.Safe(function() ns.ArtisansUI.Open() end) end)
	f:SetScript("OnShow", function() U.Refresh() end)
	U.frame = f
	return f
end

local function set(b, text, tips)
	b:SetText(text)
	b.tips = tips or false
end
local function show(x, on) if on then x:Show() else x:Hide() end end

-- The talk chosen, drawn again from the start.
local function redraw(f)
	f.lines:Clear()
	local t = O.Talk(U.who)
	for _, l in ipairs(t and t.lines or {}) do f.lines:AddMessage(U.LineText(U.who, l), 1, 1, 1) end
	if f.lines.ScrollToBottom then f.lines:ScrollToBottom() end
	U.drawn = U.who
end

-- A line just added to a talk (Orders.lua).
function U.Line(who, l)
	if U.Showing(who) and U.drawn == who then U.frame.lines:AddMessage(U.LineText(who, l), 1, 1, 1) end
end

local function drawStrip(f)
	local s, v = f.strip, U.Strip(U.who)
	U.view = v
	show(s, v ~= nil)
	if not v then
		-- (One that appears from nothing makes its buttons wait too.)
		U.key, U.drawnStrip = "", U.who
		return false
	end
	-- (Changed by the other side: the buttons wait a moment.)
	-- (What the buttons say is part of it: one more moves the others.)
	local key = tostring(U.who) .. v.key
	for _, b in ipairs(v.buttons) do key = key .. "|" .. b.label end
	if U.key ~= key then
		if U.key and not U.own and U.drawnStrip == U.who then U.hold = clock() + 1 end
		U.key = key
	end
	U.drawnStrip = U.who
	s.title:SetText(v.title)
	s.terms:SetText(v.terms or "")
	s.status:SetText(toned(v))
	local icon = v.item and ns.Terminal.W.iconOf(v.item)
	if icon then s.icon:SetTexture(icon) end
	show(s.icon, icon ~= nil)
	show(s.more, v.next ~= nil)
	for k in pairs({ count = true, fee = true }) do
		for _, part in ipairs({ "less", "more", "value" }) do show(s[k][part], v[k] ~= nil) end
		s[k].value:SetText(v[k] or "")
	end
	show(s.side, v.side ~= nil)
	set(s.side, v.side or "", { T("Di chi sono i materiali", "Whose materials"), T("Tuoi: glieli dai tu, e paghi la tariffa. Suoi: ci pensa lui, e il prezzo comprende quanto valgono oggi.", "Yours: you hand them over, and pay the fee. Theirs: they see to it, and the price includes what they are worth today.") })
	show(s.feeName, v.fee ~= nil)
	s.feeName:SetText(v.counter and T("in tutto", "in all") or T("tariffa", "fee"))
	local x = 8
	for i, b in ipairs(s.buttons) do
		local a = v.buttons[i]
		b.act = a and a.click or false
		show(b, a ~= nil)
		if a then
			ns.Theme.Button(b, a.main and "primary" or "ghost")
			set(b, a.label, a.tip)
			local width = min(170, max(84, 24 + #a.label * 6))
			b:SetWidth(width)
			b:ClearAllPoints()
			b:SetPoint("BOTTOMLEFT", s, "BOTTOMLEFT", x, 6)
			x = x + width + 4
		end
	end
	return true, v
end

function U.Draw()
	local f = U.frame
	if not (f and f:IsShown()) then return end
	local rows = U.Rows()
	for i, b in ipairs(f.rows) do
		local r = rows[i]
		b.who = r and r.who or false
		show(b, r ~= nil)
		if r then
			b.left:SetText(r.text)
			b.right:SetText(r.right)
			show(b.on, r.who == U.who)
		end
	end
	local on = O.On()
	set(f.taking, not on and T("Accendi la rete", "Turn the network on") or O.Taking() and T("Prendi ordini: sì", "Taking orders: yes") or T("Prendi ordini: no", "Taking orders: no"),
		on and { T("Prendere ordini", "Taking orders"), T("Con «no» non ti arrivano ordini e la rete non risponde per te a chi cerca un artigiano. Tu puoi sempre ordinare e chiedere.", "With “no” you get no orders and the network does not answer for you to those looking for a crafter. You can always order and ask.") }
			or { T("Rete degli artigiani", "Crafters' network"), ns.Network and ns.Network.Shares() })
	local strip, v = drawStrip(f)
	local top = strip and 36 + STRIP + 6 or 38
	local person = U.who ~= O.ALL
	local open = person and v and v.order and O.IsOpen(v.order) and on
	f.lines:ClearAllPoints()
	f.lines:SetPoint("TOPLEFT", f, "TOPLEFT", RX + 4, -top)
	f.lines:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, open and 66 or 42)
	f.empty:ClearAllPoints()
	f.empty:SetPoint("TOPLEFT", f, "TOPLEFT", RX + 4, -top - 6)
	if U.drawn ~= U.who then redraw(f) end
	local t = O.Talk(U.who)
	f.empty:SetText(U.Empty(U.who))
	show(f.empty, not on or not (t and #t.lines > 0))
	for i, b in ipairs(f.phrases) do
		show(b, open and O.PHRASES[i] ~= nil)
		if open and O.PHRASES[i] then
			local o = v.order
			set(b, O.PHRASES[i][1](), { O.PHRASES[i][1](), i == O.HERE and T("Gli dice in che punto della zona sei: può farsi portare da te.", "Tells them where in the zone you are: they can be taken to you.")
				or T("Una frase pronta: la legge nella sua lingua.", "A phrase ready: they read it in their own language.") })
			b.act = function() O.Say(o, i) end
		end
	end
	set(f.write, not on and T("Accendi la rete", "Turn the network on") or person and T("Scrivigli", "Whisper them") or T("Scrivi a tutti", "Write to everyone"),
		{ T("Scrivi", "Write"), T("Apre la chat del gioco già sul destinatario giusto: scrivi e mandi tu, con Invio.", "Opens the game's chat already aimed at the right place: you write, and send it with Enter.") })
	show(f.trade, person and on)
	show(f.invite, on and (person or ns.Network.CanInvite()))
	show(f.craft, not person)
	set(f.trade, T("Scambia", "Trade"), { T("Scambia", "Trade"), T("Apre lo scambio del gioco: deve essere vicino, e tuo bersaglio o nel gruppo. Sotto la finestra leggi cosa avete concordato.", "Opens the game's trade: they must be near, and your target or in your group. Under the window you read what you agreed.") })
	-- (In everybody's room there is nobody to trade with: it goes in that place.)
	f.invite:SetWidth(person and 110 or 140)
	f.invite:ClearAllPoints()
	if person then f.invite:SetPoint("RIGHT", f.trade, "LEFT", -4, 0) else f.invite:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 12) end
	if person then set(f.invite, T("Invita", "Invite"), { T("Invita", "Invite"), T("Lo invita nel tuo gruppo: lo vedi sulla mappa e lo scambio si apre senza prenderlo come bersaglio.", "Invites them to your group: you see them on the map, and the trade opens without targeting them.") })
	else set(f.invite, T("Dillo alla gilda", "Tell your guild"), { T("Dillo alla gilda", "Tell your guild"), T("Scrive l'invito nella chat di gilda: lo mandi tu, con Invio, e prima lo cambi come vuoi.", "Writes the invitation in the guild's chat: you send it, with Enter, and change it first as you like."), ns.Network and "«" .. ns.Network.InviteText() .. "»" }) end
	set(f.craft, T("Cerca chi lo fa", "Find a crafter"), { T("Cerca chi lo fa", "Find a crafter"), T("La scheda Artigiani: cerca una cosa, chiedi alla rete e ordinala.", "The Crafters tab: search a thing, ask the network and order it.") })
	O.Read(U.who)
end

local waiting = false
function U.Refresh()
	if not (U.frame and U.frame:IsShown()) then return end
	if U.own or not (C_Timer and C_Timer.After) then return U.Draw() end
	if waiting then return end
	waiting = true
	C_Timer.After(0.05, function()
		waiting = false
		ns.Safe(U.Draw)
	end)
end

function U.Select(who)
	if U.who ~= who then U.picked, U.counter = nil, nil end
	U.who = who
	U.drawn = nil
	U.Draw()
end

-- The window on a player's talk, or on everybody's room.
function U.Show(who)
	local f = U.Build()
	if not f:IsShown() then ns.Windows.Place("network") end
	U.who, U.drawn = who or U.who or O.ALL, nil
	f:Show()
	U.Draw()
	return f
end
function U.Toggle()
	if U.frame and U.frame:IsShown() then
		U.frame:Hide()
		return false
	end
	O.Show()
	return true
end

-- ------------------------------------------------------- the trade window

-- Under the game's trade window, with a player an order is agreed with
-- (`t`: Services.lua S.trade; nil: the trade is over). Returns whether it
-- shows.
function U.AtTrade(t)
	local parts, none = {}, nil
	if t and not t.done then
		-- (The one whose materials were put in by the button, else the one the
		-- window is on.)
		t.chosen = t.order or U.frame and U.frame:IsShown() and U.view and U.view.order or nil
		parts, none = O.Share(t.partner, t.snap, t.cast, t.chosen)
	end
	local f = U.tradeFrame
	if #parts == 0 then
		if f then f:Hide() end
		return false
	end
	if not f then
		f = CreateFrame("Frame", "AzerothCapitalOrderLine", UIParent, WHITE8_TEMPLATE)
		f:SetSize(340, 92)
		f:SetFrameStrata("HIGH")
		ns.Theme.Surface(f, "window")
		f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -7)
		f.text:SetJustifyH("LEFT")
		if f.text.SetJustifyV then f.text:SetJustifyV("TOP") end
		if f.text.SetSpacing then f.text:SetSpacing(2) end
		f.put = button(f, 190, 20)
		f.put:SetPoint("TOPRIGHT", f, "BOTTOMRIGHT", 0, -2)
		f.put:SetScript("OnClick", function(self)
			local list, t = self.list, ns.Services.trade
			if not (list and t and self.order.state == "yes") then return end
			t.order = self.order
			-- (Once: the trade takes a moment to say what is in it.)
			self.list, U.putting = false, clock() + 1
			self:Hide()
			if C_Timer and C_Timer.After then C_Timer.After(1.1, function() if ns.Services.trade then ns.Safe(ns.Services.TradeRefresh) end end) end
			ns.Safe(function() if O.Put(list) == 0 then ns.Flash(T("Mettili tu nello scambio: trascinali dalle borse.", "Put them in yourself: drag them from the bags.")) end end)
		end)
		U.tradeFrame = f
	end
	-- The first, and whoever has a part in what is there; one thing to put in
	-- at a time. (With the first name alone it may be another player: what was
	-- agreed is shown, nothing is offered.)
	local out, held, from = {}, {}, nil
	for i, p in ipairs(parts) do
		local v = O.AtTrade(p.o, p.snap)
		if not from and v.put and not O.noPut and clock() >= (U.putting or 0) and O.Exact(p.o, t.partner) then
			held = O.Held(v.put)
			if #held > 0 then from = p from.what = v.what end
		end
		if i == 1 or p.touched or p == from then
			out[#out + 1] = X("accent", v.head)
			for _, l in ipairs(v.lines) do out[#out + 1] = toned(l) end
		end
	end
	if parts.mutual > 0 then out[#out + 1] = T("Contato anche quello che ti deve per l'altro ordine.", "What you owe each other is counted together.") end
	if #none > 0 then out[#out + 1] = X("loss", O.Extra(none)) end
	f.put.list, f.put.order = from and held or false, from and from.o or false
	set(f.put, from and from.what == "materials" and T("Metti i materiali", "Put the materials in") or T("Metti l'oggetto", "Put the item in"),
		{ T("Mette nello scambio quello che manca, dalle tue borse.", "Puts in the trade what is missing, from your bags."), T("Non accetta e non mette soldi: quello lo fai tu, dopo aver controllato.", "It does not accept and puts no money in: you do that, after checking.") })
	show(f.put, #held > 0)
	f:ClearAllPoints()
	local host = TradeFrame
	if type(host) == "table" and host.IsShown and host:IsShown() then
		f:SetPoint("TOPLEFT", host, "BOTTOMLEFT", 0, -2)
		local width = host.GetWidth and host:GetWidth()
		if type(width) == "number" and width > 100 then f:SetWidth(width) end
	else
		f:SetPoint("TOP", UIParent, "TOP", 0, -140)
	end
	local width = f:GetWidth()
	f.text:SetWidth((type(width) == "number" and width > 100 and width or 340) - 16)
	f.text:SetText(table.concat(out, "\n"))
	local tall = f.text.GetStringHeight and f.text:GetStringHeight()
	f:SetHeight(max(48, 14 + (type(tall) == "number" and tall > 0 and tall or #out * 14)))
	f:Show()
	return true
end

ns.On("BAG_UPDATE_DELAYED", function()
	if U.tradeFrame and U.tradeFrame:IsShown() and ns.Services.trade then ns.Safe(U.AtTrade, ns.Services.trade) end
end)
