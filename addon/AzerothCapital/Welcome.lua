-- Azeroth Capital — «Per cominciare» / «To start»: the welcome. A card of
-- five steps that brings a new player, in their first ten minutes, to a
-- goal and a first step that earns, without the README or a command:
--
--   1. Character detected: the name, the level and the market the
--      character trades in (region · ruleset · house: its faction's, or
--      Blackwater in a goblin town), known at login;
--   2. Professions detected: each with its skill, as the game tells them
--      at login (none: the market works all the same). A crafting
--      profession whose window was never opened gets a button that opens
--      it (a secure button): its recipes then show their profit, and its
--      materials are no longer kept off the lists on a guess;
--   3. Open the auction house: its prices are read by themselves in a few
--      seconds (away from it, the way there when one is known; at it with
--      scanning by itself off, a button that scans);
--   4. Choose a goal (Goal.lua): how much gold, by when, from chips (an
--      amount and a deadline: two clicks, never a typed number). It can be
--      chosen at any time, before the auction house too (a new character
--      may be far from one), and it can be left out: the fifth step comes
--      all the same;
--   5. Your first step: with a goal, the goal's first step (G.Steps: when
--      nothing to farm is measured yet, «farm here 10 minutes», the
--      honest first step); without one, the single best action at the
--      prices just
--      read (W.First), in one line what to do, about how much it earns and
--      how sure, with one button that does its first step through what the
--      addon already has: the profession opened or its recipe picked, the
--      item searched at the auction house or put in the game's sell
--      window, the way to the auction house or to a merchant, the vendor
--      flips' tab. Nothing qualifies: it says so, and what helps next.
--
-- Each step ticks itself as it happens. Who sees it (one record for the
-- account, db.guide): an account with no prices yet (no scan of any
-- house, no data from the desktop app) gets the card at login, once the
-- login's work is done; it comes back at each login while it is under way
-- and was never closed, and once more by itself when the first scan ends,
-- with the opportunity. Once an opportunity has been shown the welcome is
-- over for the account; a save that already has scans starts past it, and
-- a player of the app never gets it. /ac start (/ac inizia) and a
-- Shift-click on the minimap button bring it back at any time. The
-- desktop app is offered only at the end, after the first opportunity:
-- never as a step.
--
-- The card can be dragged (its place is remembered), closes with Esc and
-- the key that closes every window of the addon, and is never open in
-- combat (it holds secure buttons): combat closes it, the end of the
-- fight brings it back. Every purchase, post and craft stays the player's
-- click on the game's own button.

local _, ns = ...
local W = {}
ns.Welcome = W

local function T(it, en) return ns.T(it, en) end

-- Its colours, fonts and frame: the style chosen (Theme.lua); the text
-- colours read when drawn.
local Th = ns.Theme
local X = Th.X
local TICK = "Interface\\RaidFrame\\ReadyCheck-Ready"
local WAITING = "Interface\\RaidFrame\\ReadyCheck-Waiting"
local WIDTH = 380
local INNER = WIDTH - 54

-- An opportunity that brings less than this (copper) is no first one
-- (Home.lua's: the one action of Today has the same floor).
W.MIN_GOLD = ns.Home and ns.Home.MIN_GOLD or 100

-- ------------------------------------------------------------ the record
-- db.guide, for the account: { at = when the card first showed by itself,
-- closed = when the player closed it before the end, done = when it was
-- over (the first opportunity shown, or a save from before it), acted =
-- when the first opportunity's button was pressed }. Made only when
-- something is written.

local function kept()
	local g = ns.db and ns.db.guide
	return type(g) == "table" and g or nil
end
local function store()
	local db = ns.db
	if not db then return nil end
	if type(db.guide) ~= "table" then db.guide = {} end
	return db.guide
end

-- Where the market's prices come from: "app", "scan" (a scan of the house
-- the player is at or belongs to, else the newest), or nil.
function W.Prices()
	if ns.AppData() then return "app" end
	local S = ns.Scan
	return (S and S.Current and S.Current()) and "scan" or nil
end

-- Whether the welcome is under way: no data from the app, not over, and
-- begun by itself or on an account with no scan yet.
function W.Active()
	if not ns.db or ns.AppData() then return false end
	local g = kept()
	if g and g.done then return false end
	return (g ~= nil and g.at ~= nil) or not (ns.Scan and ns.Scan.Last())
end

-- Today shows the steps (and the goal's chips) while the welcome is under
-- way and no price is known yet; once a goal is chosen, the home, whose
-- one action is the goal's first step.
function W.TodayFirst()
	if not (W.Active() and not W.Prices()) then return false end
	return not (ns.Goal and ns.Goal.Get and ns.Goal.Get())
end

-- ------------------------------------------------------------ the words

-- The market the character trades in: «EU · Normale · Alleanza»; in a
-- goblin town, its house: «EU · Normale · Blackwater» (Scan.lua
-- S.MarketText, the words every window uses for a market).
function W.MarketText()
	local S = ns.Scan
	return S and S.MarketText and S.MarketText() or nil
end

-- A profession's name in the addon's language.
local function label(name)
	local slug = ns.ProfessionSlug and ns.ProfessionSlug(name)
	return ns.Plain((slug and ns.ProfessionLabel and ns.ProfessionLabel(slug)) or name)
end

-- The crafting professions whose window was never opened, in the
-- character's order: the game's names.
local function unread(c)
	local N = ns.Native
	local u = N and N.UnreadProfessions and N.UnreadProfessions() or {}
	local out = {}
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name)
		if slug and u[slug] then out[#out + 1] = p.name end
	end
	return out
end

-- «Alchimia», «Alchimia o Incantamento».
local function either(names)
	local list = {}
	for i, n in ipairs(names) do list[i] = label(n) end
	if #list <= 1 then return list[1] or "" end
	return table.concat(list, ", ", 1, #list - 1) .. T(" o ", " or ") .. list[#list]
end

local function readHint(names)
	return string.format(T("apri %s una volta: ogni ricetta mostra quanto rende", "open %s once: each recipe shows what it earns"), either(names))
end

-- How sure an opportunity is, in a word (Home.lua H.SureText: very
-- likely, likely, uncertain; a farm spot, the sessions its pace is from).
function W.SureText(o) return ns.Home.SureText(o) end

-- «Circa +7s 20c in ~3 min · probabile».
function W.FiguresText(o) return ns.Home.FiguresText(o) end

-- Where and why, as the home's rows say it.
function W.SourceText(o)
	local why = (o.why and o.why ~= "") and o.why or nil
	return tostring(o.where or "") .. (why and (" · " .. why) or "")
end

-- ------------------------------------------------- the first opportunity

-- What the bags hold that pays most at auction (the first of the green
-- corners, NativeAuction's A.Posts), as an opportunity of the home: what
-- it nets after the cut and the deposits expected to be lost, against how
-- fast it sells.
local function bagSale()
	local A, H = ns.NativeAuction, ns.Home
	local e = A and A.Posts and A.Posts()[1]
	if not (e and H and tonumber(e.net) and e.net > 0) then return nil end
	local n = math.max(1, tonumber(e.need) or 1)
	local sold = ns.GetPrice and select(3, ns.GetPrice(e.i))
	sold = tonumber(sold)
	local o = {
		kind = "sell", key = "sell:" .. tostring(e.i), item = e.i, n = n,
		what = string.format(T("Metti all'asta %d× %s", "Post %d× %s"), n, ns.Plain(e.name or "")),
		where = string.format(T("dalle tue borse, a %s l'uno", "from your bags, at %s each"), ns.Coins(e.normal)),
		why = sold and sold > 0 and string.format(T("se ne vendono circa %s al giorno", "about %s sell a day"), sold >= 1 and tostring(math.floor(sold + 0.5)) or string.format("%.1f", sold))
			or T("vendite al giorno non note", "sales a day unknown"),
		gold = e.net, sale = H.SaleChance(sold, n),
		legs = { { at = "auction", work = H.ACTION.post } },
	}
	o.minutes = H.Minutes(o.legs, ns.Session and ns.Session.at, H.CurrentMap and H.CurrentMap())
	o.rate, o.expected = H.Rate(o)
	return o
end

-- The single best action at the market's prices: the home's opportunities
-- (Home.lua: the recipes that pay, the vendor flips, a merchant's goods to
-- resell, the bargains, the trades with the other house, in its order of
-- gold an hour) and what the bags hold to post, ranked by the same rate.
-- Left out: what costs gold (a stretch of a path), what brings under
-- W.MIN_GOLD, what spends more gold than the character has. nil when
-- nothing qualifies, or without prices.
function W.First()
	local best = ns.Memo("welcome.first", function()
		local H = ns.Home
		if not (H and H.Opportunities and W.Prices()) then return false end
		local money = (GetMoney and GetMoney()) or 0
		local pick
		for _, o in ipairs(H.Opportunities(20)) do
			if o.kind ~= "path" and (tonumber(o.gold) or 0) >= W.MIN_GOLD and (tonumber(o.expected) or 0) > 0
				and not (tonumber(o.cost) and o.cost > money) then
				pick = o
				break
			end
		end
		local ok, sale = pcall(bagSale)
		sale = ok and sale or nil
		if sale and sale.gold >= W.MIN_GOLD and (not pick or (sale.rate or 0) > (pick.rate or 0)) then pick = sale end
		return pick or false
	end)
	return best or nil
end

-- The way to the auction house, when one is known.
local function toAuction()
	local S = ns.Session
	local place = S and S.PlaceFor and S.PlaceFor("auction")
	if not (place and (tonumber(place.map) or 0) > 0) then return nil end
	return { kind = "action", label = T("Portami lì", "Take me there"), run = function() return ns.Places.Go(place) end }
end

-- A secure button that opens a profession (Home.lua H.OpenButton): nil
-- when the character has none such, or its window is open.
local function openButton(name) return ns.Home.OpenButton(name) end

-- Whether the profession window open is this profession's.
function W.Crafting(name) return ns.Home.Crafting(name) end

-- The first opportunity's button: its first step, where the player
-- stands (Home.lua H.Action, the one action of Today's too).
-- { kind = "action", label, run } or { kind = "open", label, prof }.
function W.ActionFor(o) return ns.Home.Action(o) end

-- ------------------------------------------------------------ the steps

-- The five steps, in order: { key, title, done, note (one line, for Today
-- and the minimap), more (a second line), lines (the card's, when it has
-- its own), button, opportunity, pick (the goal's chips go here), step
-- (the goal's first step) }.
function W.Steps()
	local c = ns.Char and ns.Char()
	local g = kept()
	local steps = {}
	-- 1. The character and its market.
	local one = { key = "character", title = T("Personaggio riconosciuto", "Character detected") }
	if type(c) == "table" and c.name then
		one.done = true
		one.note = string.format(T("%s, livello %d · %s", "%s, level %d · %s"), ns.Plain(c.name), tonumber(c.level) or 0, W.MarketText() or "?")
	else
		one.note = T("all'accesso", "at login")
	end
	steps[1] = one
	-- 2. The professions, as the game read them at login.
	local two = { key = "professions", title = T("Professioni riconosciute", "Professions detected") }
	if type(c) == "table" and type(c.seen) == "table" and c.seen.professions then
		two.done = true
		local list = {}
		for _, p in ipairs(type(c.professions) == "table" and c.professions or {}) do
			if type(p.name) == "string" then list[#list + 1] = string.format("%s %d", label(p.name), tonumber(p.rank) or 0) end
		end
		two.note = #list > 0 and table.concat(list, ", ") or T("nessuna: il mercato funziona lo stesso", "none: the market works all the same")
		local todo = unread(c)
		if #todo > 0 then
			two.more = readHint(todo)
			two.button = openButton(todo[1])
		end
	else
		two.note = T("le leggo all'accesso…", "reading them…")
	end
	steps[2] = two
	-- 3. The auction house: its prices.
	local Sc = ns.Scan
	local three = { key = "auction", title = T("Apri la casa d'aste", "Open the auction house") }
	local prices = W.Prices()
	if prices then
		three.done = true
		local age = prices == "scan" and Sc.AgeText and Sc.AgeText()
		three.note = age and string.format(T("prezzi letti (%s): passa il mouse su un oggetto, il tooltip dice cosa farne", "prices read (%s): hover over an item, its tooltip says what to do with it"), age)
			or T("prezzi dall'app desktop", "prices from the desktop app")
	elseif Sc and Sc.running then
		three.note = T("sto leggendo i prezzi: tieni aperta la finestra", "reading the prices: keep the window open")
	elseif Sc and Sc.atAuctionHouse then
		local wait = Sc.Wait and Sc.Wait() or 0
		if wait > 0 then
			three.note = string.format(T("il server permette una scansione ogni 15 minuti: tra %d min", "the server allows a scan every 15 minutes: in %d min"), math.ceil(wait / 60))
		else
			three.note = T("leggo tutti i prezzi in pochi secondi", "I read all its prices in a few seconds")
			three.button = { kind = "action", label = T("Scansiona l'asta", "Scan the auction house"), run = function() return Sc.Start() end }
		end
	else
		three.note = T("per analizzare il tuo mercato: leggo tutti i prezzi in pochi secondi", "to analyse your market: I read all its prices in a few seconds")
		three.button = toAuction()
	end
	steps[3] = three
	-- 4. The goal: chosen from chips (the card's, Today's), at any time.
	local G = ns.Goal
	local goal = G and G.Get and G.Get()
	local pick = { key = "goal", title = T("Scegli un obiettivo", "Choose a goal"), done = goal ~= nil }
	if goal then
		pick.note = G.Card().title
		pick.more = T("lo cambi quando vuoi in Oggi", "change it any time in Today")
	else
		pick.note = T("quanto oro, entro quando: ti dico quanto è probabile e i passi per arrivarci", "how much gold, by when: I tell you how likely it is and the steps to get there")
		pick.pick = true
	end
	steps[4] = pick
	-- 5. The first step: the goal's, else the first opportunity.
	local four = { key = "first", title = T("La tua prima opportunità", "Your first opportunity"), done = (g ~= nil and g.done ~= nil) }
	local s = goal and G.Steps and G.Steps()
	local step = s and s.steps[1]
	if step then
		four.title = T("Il tuo primo passo", "Your first step")
		four.step = step
		four.note = step.text
		local by = {}
		for _, a in ipairs(s.acts) do by[a.key] = a end
		local a = by[step.keys[1]]
		four.lines = { X.white .. G.StepText(step, s.acts, nil, true) .. "|r" }
		if tonumber(step.gold) and step.gold > 0 and (tonumber(step.minutes) or 0) > 0 then
			four.lines[2] = ns.Home.FiguresText({ gold = step.gold, minutes = step.minutes }, true)
		end
		if a and a.src and a.src ~= "" then four.lines[#four.lines + 1] = X.muted .. a.src .. "|r" end
		four.button = ns.Home.StepAction(step, s.acts)
		-- The welcome is over once there are prices too (the first scan
		-- still brings the card back).
		four.shown = prices ~= nil
	elseif not prices then
		four.note = T("con i prezzi della casa d'aste: la cosa migliore da fare, con quanto rende", "with the auction house's prices: the best thing to do, with what it earns")
	else
		local o = W.First()
		if o then
			four.opportunity, four.shown = o, true
			four.note = o.what
			four.lines = { X.white .. o.what .. "|r", W.FiguresText(o), X.muted .. W.SourceText(o) .. "|r" }
			four.button = W.ActionFor(o)
		else
			four.note = T("ancora nessuna opportunità sicura ai prezzi del tuo mercato", "no sure opportunity at your market's prices yet")
			local todo = unread(c)
			if #todo > 0 then
				four.more = readHint(todo)
				four.button = openButton(todo[1])
			else
				four.more = T("passa il mouse sugli oggetti delle borse: il tooltip dice cosa farne; dopo la prossima scansione cerco di nuovo",
					"hover over the items in your bags: the tooltip says what to do with each; I look again after the next scan")
			end
		end
	end
	steps[5] = four
	return steps
end

-- The button of the first step that has one, in order (Today's).
function W.MainButton(steps)
	for _, s in ipairs(steps or W.Steps()) do
		if s.button then return s.button, s end
	end
	return nil
end

-- The first opportunity was shown: the welcome is over for the account.
function W.Seen()
	local g = store()
	if g and not g.done then
		g.done = ns.Now()
		if ns.News and ns.News.Changed then ns.News.Changed() end
	end
end

-- A step's button pressed (its run: the first step of it). The first
-- opportunity's is noted.
function W.Press(i, steps)
	if ns.InCombat() then return false end
	local s = (steps or W.Steps())[i]
	local b = s and s.button
	if not (b and b.kind == "action" and type(b.run) == "function") then return false end
	local ok, did = pcall(b.run)
	if not ok then ns.RecordError(did) end
	if i == 5 then W.Acted() end
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
	W.RefreshSoon()
	return ok and did ~= false and did ~= nil
end

function W.Acted()
	local g = store()
	if g then g.acted = g.acted or ns.Now() end
end

-- -------------------------------------------------------------- the card

local function text(parent, template, width, wrap)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
	fs:SetWidth(width)
	fs:SetJustifyH("LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(wrap and true or false) end
	return fs
end

local function textHeight(fs, fallback)
	local h = fs.GetStringHeight and fs:GetStringHeight()
	return (type(h) == "number" and h > 0) and h or fallback
end

local function surface(f) return Th.Surface(f, "window") end

local function build()
	local f = CreateFrame("Frame", "AzerothCapitalWelcome", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(WIDTH, 360)
	f:SetFrameStrata("HIGH")
	surface(f)
	-- At first on the right, as the panels with no game window beside them:
	-- the auction house's and the profession's windows (on the left) stay
	-- clear when the first opportunity comes.
	if ns.Windows then
		ns.Windows.Attach(f, "welcome", nil, function(frame) frame:SetPoint("RIGHT", UIParent, "RIGHT", -40, 40) end)
		ns.Windows.Escape("AzerothCapitalWelcome")
	end
	f.title = text(f, "GameFontNormal", WIDTH - 50)
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -10)
	Th.Ink(f.title, "accent")
	f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 2, 2)
	f.close:SetScript("OnClick", function() f:Hide() end)
	f.intro = text(f, "GameFontHighlightSmall", WIDTH - 28, true)
	f.rows = {}
	for i = 1, 5 do
		local r = {}
		r.tick = f:CreateTexture(nil, "ARTWORK")
		r.tick:SetSize(18, 18)
		r.title = text(f, "GameFontNormal", INNER, true)
		r.lines = {}
		for k = 1, 3 do r.lines[k] = text(f, "GameFontHighlightSmall", INNER, true) end
		r.button = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"))
		r.button:SetSize(INNER, 22)
		r.button:SetScript("OnClick", function() ns.Safe(W.Press, i, W.steps) end)
		r.button:Hide()
		-- A profession opens only by a secure button (steps 2 and 5).
		if i == 2 or i == 5 then
			r.open = Th.Button(CreateFrame("Button", "AzerothCapitalWelcomeOpen" .. i, f, "SecureActionButtonTemplate,UIPanelButtonTemplate"), nil, true)
			r.open:RegisterForClicks("AnyUp", "AnyDown")
			r.open:SetAttribute("type", "spell")
			r.open:SetSize(INNER, 22)
			if i == 5 then r.open:SetScript("PostClick", function() ns.Safe(W.Acted) end) end
			r.open:Hide()
		end
		f.rows[i] = r
	end
	-- The goal's chips (step 4): the amounts, then the deadlines. A click
	-- on one of each sets the goal (Terminal.lua T.PickGoal, Today's too).
	f.amounts, f.spans = {}, {}
	for i = 1, 8 do
		local group = i <= 5 and "amount" or "span"
		local c = CreateFrame("Button", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
		Th.Surface(c, "chip")
		c:SetSize(56, 20)
		c.on = c:CreateTexture(nil, "BORDER")
		c.on:SetAllPoints(c)
		Th.Tint(c.on, "chosen")
		c.label = text(c, "GameFontHighlightSmall", 52)
		c.label:SetJustifyH("CENTER")
		c.label:SetPoint("CENTER", c, "CENTER", 0, 0)
		c.group = group
		c:SetScript("OnClick", function(self)
			if ns.Terminal and ns.Terminal.PickGoal then ns.Safe(ns.Terminal.PickGoal, self.group, self.value) end
			ns.Safe(W.Refresh)
		end)
		c:Hide()
		if i <= 5 then f.amounts[i] = c else f.spans[i - 5] = c end
	end
	f.rule = f:CreateTexture(nil, "ARTWORK")
	Th.Tint(f.rule, "hairline")
	f.rule:SetSize(WIDTH - 28, 1)
	-- Once the first opportunity is shown: what comes next, and the app.
	f.after = text(f, "GameFontHighlightSmall", WIDTH - 28, true)
	f.today = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"))
	f.today:SetSize(WIDTH - 28, 20)
	f.today:SetScript("OnClick", function()
		f:Hide()
		if ns.Terminal and ns.Terminal.ShowTab then ns.Safe(ns.Terminal.ShowTab, "today") end
	end)
	-- After the first opportunity: the next-step bar offered (Hud.lua),
	-- while it is off.
	f.hudAsk = text(f, "GameFontHighlightSmall", WIDTH - 28, true)
	f.hud = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"))
	f.hud:SetSize(WIDTH - 28, 20)
	f.hud:SetScript("OnClick", function()
		if ns.Hud then ns.Safe(ns.Hud.SetOn, true) end
		W.RefreshSoon()
	end)
	f.app = text(f, "GameFontDisableSmall", WIDTH - 28, true)
	f.link = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"))
	f.link:SetSize(WIDTH - 28, 20)
	f.link:SetScript("OnClick", function() ns.CopyAppLink() end)
	f.rules = text(f, "GameFontDisableSmall", WIDTH - 28, true)
	-- Closed by the player (its button, Esc, the key that closes every
	-- window): noted, unless combat or the logout closed it.
	f:SetScript("OnHide", function() ns.Safe(W.Closed) end)
	-- Shown again by the key that reopens the windows: drawn afresh.
	f:SetScript("OnShow", function() W.RefreshSoon() end)
	f:Hide()
	return f
end

local function put(widget, f, x, y)
	widget:ClearAllPoints()
	widget:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
end

-- The card drawn again from the steps (out of combat: its secure buttons
-- change only then).
function W.Refresh()
	local f = W.frame
	if not (f and f:IsShown()) or ns.InCombat() then return end
	local steps = W.Steps()
	-- The first step (the goal's, or the first opportunity) is on screen:
	-- the welcome has done its job.
	if steps[5].shown then
		W.Seen()
		steps[5].done = true
	end
	W.steps = steps
	-- (In the language spoken now: /ac lang changes it while open.)
	f.title:SetText("AZEROTH CAPITAL · " .. ns.Upper(T("Per cominciare", "To start")))
	f.today:SetText(T("Apri Oggi", "Open Today"))
	f.link:SetText(T("Copia il link dell'app gratuita", "Copy the free app's link"))
	f.rules:SetText(T("Ogni acquisto, vendita e creazione resta un tuo clic sul pulsante del gioco.", "Every purchase, post and craft stays your click on the game's button."))
	local y = -32
	f.intro:SetText(X.muted .. T("Cinque passi fino al tuo primo guadagno.", "Five steps to your first earnings.") .. "|r")
	put(f.intro, f, 14, y)
	y = y - textHeight(f.intro, 12) - 10
	for i, r in ipairs(f.rows) do
		local s = steps[i]
		r.done = s.done and true or false
		r.tick:SetTexture(s.done and TICK or WAITING)
		put(r.tick, f, 12, y + 2)
		r.title:SetText((s.done and X.muted or X.white) .. i .. ". " .. s.title .. "|r")
		put(r.title, f, 40, y)
		y = y - textHeight(r.title, 14) - 3
		local lines = s.lines or { s.note, s.more and (X.muted .. s.more .. "|r") or nil }
		for k, l in ipairs(r.lines) do
			if lines[k] then
				l:SetText(lines[k])
				l:Show()
				put(l, f, 40, y)
				y = y - textHeight(l, 12) - 2
			else
				l:SetText("")
				l:Hide()
			end
		end
		-- The goal's chips, in two lines: the amounts, then the deadlines.
		if i == 4 then
			local presets = s.pick and ns.Goal and ns.Goal.Presets and ns.Goal.Presets() or nil
			local chosen = ns.Terminal and ns.Terminal.goalPick or {}
			for _, row in ipairs({ { f.amounts, presets and presets.amounts, chosen.target }, { f.spans, presets and presets.spans, chosen.days } }) do
				local x = 40
				for k, c in ipairs(row[1]) do
					local v = row[2] and row[2][k]
					if v then
						local wide = math.max(40, math.min(110, (ns.Results and ns.Results.Chars and ns.Results.Chars(v.label) or 6) * 7 + 14))
						c.value = v.value
						c.label:SetText(v.label)
						c.label:SetWidth(wide - 4)
						c:SetSize(wide, 20)
						if v.value == row[3] then c.on:Show() else c.on:Hide() end
						put(c, f, x, y - 2)
						c:Show()
						x = x + wide + 4
					else
						c:Hide()
					end
				end
				if row[2] then y = y - 24 end
			end
		end
		local b = s.button
		r.button:Hide()
		if r.open then r.open:Hide() end
		if b and b.kind == "open" and r.open then
			r.open:SetAttribute("spell", b.prof)
			r.open:SetText(b.label)
			put(r.open, f, 40, y - 2)
			r.open:Show()
			y = y - 26
		elseif b and b.kind == "action" then
			r.button:SetText(b.label)
			r.button:Enable()
			put(r.button, f, 40, y - 2)
			r.button:Show()
			y = y - 26
		end
		y = y - 8
	end
	put(f.rule, f, 14, y)
	y = y - 8
	-- After the first opportunity: Today, then the app (never a step).
	local over = steps[5].done
	if over then
		f.after:SetText(T("Poi: il pulsante della minimappa apre Oggi, con il prossimo passo e le altre opportunità.",
			"Then: the minimap button opens Today, with the next step and the other opportunities."))
		put(f.after, f, 14, y)
		f.after:Show()
		y = y - textHeight(f.after, 24) - 4
		put(f.today, f, 14, y)
		f.today:Show()
		y = y - 26
	else
		f.after:Hide()
		f.today:Hide()
	end
	-- «Keep the next step on screen?»: the bar, opt-in, offered once there
	-- is something to show in it.
	if over and ns.Hud and not ns.Hud.On() then
		f.hudAsk:SetText(T("Tenere il prossimo passo sullo schermo? Una piccola barra, fuori dal combattimento.", "Keep the next step on screen? A small bar, out of combat."))
		put(f.hudAsk, f, 14, y)
		f.hudAsk:Show()
		y = y - textHeight(f.hudAsk, 24) - 4
		f.hud:SetText(T("Sì, mostra la barra", "Yes, show the bar"))
		put(f.hud, f, 14, y)
		f.hud:Show()
		y = y - 26
	else
		f.hudAsk:Hide()
		f.hud:Hide()
	end
	if over and not ns.AppData() then
		f.app:SetText(T("Per il piano di un giorno intero c'è l'app desktop gratuita (facoltativa).", "For a whole day's plan there is the free desktop app (optional)."))
		put(f.app, f, 14, y)
		f.app:Show()
		y = y - textHeight(f.app, 12) - 4
		put(f.link, f, 14, y)
		f.link:Show()
		y = y - 26
	else
		f.app:Hide()
		f.link:Hide()
	end
	put(f.rules, f, 14, y)
	y = y - textHeight(f.rules, 12) - 10
	f:SetHeight(-y)
end

function W.RefreshSoon()
	if not (W.frame and W.frame:IsShown()) then return end
	if ns.Debounce then ns.Debounce("welcome", 1, W.Refresh) else ns.Safe(W.Refresh) end
end

-- Shows the card. `asked`: by the player (/ac start, the minimap); else by
-- itself, which begins the welcome. In combat it waits for the fight's
-- end. True when it is on screen.
function W.Show(asked)
	if not ns.db then return false end
	if ns.InCombat() then
		W.pending = asked and "asked" or (W.pending or "auto")
		if asked then ns.Print(T("«Per cominciare» si apre dopo il combattimento.", "“To start” opens after the fight.")) end
		return false
	end
	W.frame = W.frame or build()
	W.asked = asked and true or nil
	if not asked then
		local g = store()
		if g and not g.at then g.at = ns.Now() end
	end
	if ns.Windows then ns.Windows.Place("welcome") end
	W.frame:Show()
	W.Refresh()
	return true
end

function W.Toggle()
	if W.frame and W.frame:IsShown() then
		W.frame:Hide()
		return false
	end
	return W.Show(true)
end

-- The card was hidden: by the player, the welcome stops coming back by
-- itself at login (the first scan still brings it once).
function W.Closed()
	if W.quiet or not W.Active() then return end
	local g = store()
	if g then g.closed = ns.Now() end
end

-- At login: the card, for an account under way that never closed it.
function W.AtLogin()
	local g = kept()
	if not W.Active() or (g and g.closed) then return end
	W.Show()
end

-- The very first scan of the account is over (Scan.lua): the card comes
-- back by itself, with the first opportunity, while the welcome is under
-- way.
function W.FirstScan()
	if W.Active() then W.Show() end
end

-- ---------------------------------------------------------------- wiring

-- A save from before the welcome, with scans of its own, is past it.
ns.On("ADDON_LOADED", function(_, addon)
	local db = ns.db
	if addon ~= ns.name or not db then return end
	if type(db.guide) ~= "table" then
		if type(db.scan) == "table" then db.guide = { done = ns.Now() } end
	else
		-- (The three-step guide of before kept when an item was hovered.)
		db.guide.hover = nil
	end
end)

-- Once the login's work is done: a few seconds after, put off to the
-- frames after the busiest one.
ns.On("PLAYER_LOGIN", function()
	W.quiet = nil
	local function go()
		if ns.Later then ns.Later("welcome", function() W.AtLogin() end) else ns.Safe(W.AtLogin) end
	end
	if C_Timer and C_Timer.After then C_Timer.After(4, go) else go() end
end)
ns.On("PLAYER_LOGOUT", function() W.quiet = true end)

-- Combat closes it (the game lets it, just before the lockdown); the end
-- of the fight brings it back, or shows it when it was asked for meanwhile.
ns.On("PLAYER_REGEN_DISABLED", function()
	local f = W.frame
	if f and f:IsShown() then
		W.quiet = true
		f:Hide()
		W.quiet = nil
		W.pending = W.pending or (W.asked and "asked" or "auto")
	end
end)
ns.On("PLAYER_REGEN_ENABLED", function()
	local pending = W.pending
	if not pending then return end
	W.pending = nil
	ns.Safe(W.Show, pending == "asked")
end)

-- The steps follow the game: bags and gold, the level, the professions,
-- the windows open, the zone (Blackwater's towns).
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED", "ZONE_CHANGED_NEW_AREA",
	"AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "MERCHANT_SHOW", "MERCHANT_CLOSED" }) do
	ns.On(event, W.RefreshSoon)
end
