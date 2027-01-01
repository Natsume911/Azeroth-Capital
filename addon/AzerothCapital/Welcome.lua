-- Azeroth Capital — «Per cominciare» / «To start»: the welcome. A few
-- steps, in one place (the terminal's Today tab), that bring a new player
-- in their first ten minutes to a figure and a first thing to do, without
-- the README or a command:
--
--   * Open the professions never opened (only while there is one): a
--     secure button opens it, its recipes then show their profit and its
--     materials are no longer kept off the lists on a guess;
--   * Open the auction house: its prices are read by themselves in a few
--     seconds (away from it, the way there when one is known; at it with
--     scanning by itself off, a button that scans), with what the bags are
--     worth to a merchant meanwhile, when that is worth saying;
--   * Choose a goal (Goal.lua): how much gold, by when, from the chips
--     under the steps. It can be left out.
--
-- The first step still to do is the one action everywhere (Home.lua
-- H.Hero): Today, the next-step bar, the minimap's tooltip. The steps show
-- while no price is known at all: with the prices of a scan, of the
-- desktop app, of Auctionator or those that come with the addon
-- (W.Prices), or with a goal chosen, Today is the home, with a figure.
--
-- Today opens by itself once for an account with no prices of its own (no
-- scan of any house, no data from the desktop app), when the login's work
-- is done; when the first scan ends the first step is said in the feed and
-- in the middle of the screen, with its gold (no window over the auction
-- house's). /ac start (/ac inizia) opens Today at any time. The welcome is
-- over once Today has shown the home with the first scan's prices (one
-- record for the account, db.guide); a save that already has scans starts
-- past it, a player of the app never gets it. In combat it waits for the
-- fight's end.

local _, ns = ...
local W = {}
ns.Welcome = W

local function T(it, en) return ns.T(it, en) end
local function num(v) return tonumber(v) or 0 end

-- What the bags are worth to a merchant is said from this much (copper).
W.BAGS_WORTH = 1000

-- ------------------------------------------------------------ the record
-- db.guide, for the account: { at = when Today first opened by itself, done
-- = when the welcome was over (or a save from before it) }. Made only when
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

-- What the bags hold that can be sold: { [itemID] = units } (nothing bound
-- to the character).
local function bags()
	local out = {}
	for bag = 0, 5 do
		for slot = 1, (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag) or 0) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isBound then out[info.itemID] = (out[info.itemID] or 0) + (tonumber(info.stackCount) or 1) end
		end
	end
	return out
end

-- Goods every house sells (cloth, ore, herbs), asked beside what the bags
-- hold: whether there are any prices at all.
local COMMON = { 2589, 2592, 14047, 2770, 2447, 765 }

-- Where the market's prices come from: "app", "scan" (a scan of the house
-- the player is at or belongs to, else the newest), "auctionator" (what it
-- keeps itself), "pack" (the usual prices that come with the addon), or nil.
function W.Prices()
	if ns.AppData() then return "app" end
	local S = ns.Scan
	if S and S.Current and S.Current() then return "scan" end
	return ns.Memo("welcome.prices", function()
		local found
		local function ask(id)
			local source = ns.PriceSource and ns.PriceSource(id)
			if source == "auctionator" then found = source elseif source == "pack" then found = found or source end
			return found == "auctionator"
		end
		for id in pairs(bags()) do if ask(id) then return found end end
		for _, id in ipairs(COMMON) do if ask(id) then return found end end
		return found or false
	end) or nil
end

-- Whether the welcome is under way: no data from the app, not over, and
-- begun by itself or on an account with no scan yet.
function W.Active()
	if not ns.db or ns.AppFile() then return false end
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

-- The crafting professions whose window was never opened, in the
-- character's order: the game's names.
function W.Unread()
	local N, c = ns.Native, ns.Char and ns.Char()
	local u = N and N.UnreadProfessions and N.UnreadProfessions() or {}
	local out = {}
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name)
		if slug and u[slug] then out[#out + 1] = p.name end
	end
	return out
end

-- «Apri Alchimia una volta», «Apri Alchimia e Cucina una volta»: { key,
-- title, note, button }; nil when every crafting profession was opened.
function W.OpenStep()
	local todo = W.Unread()
	if #todo == 0 then return nil end
	local list = {}
	for i, name in ipairs(todo) do
		local slug = ns.ProfessionSlug and ns.ProfessionSlug(name)
		list[i] = ns.Plain((slug and ns.ProfessionLabel and ns.ProfessionLabel(slug)) or name)
	end
	local names = #list == 1 and list[1] or (table.concat(list, ", ", 1, #list - 1) .. T(" e ", " and ") .. list[#list])
	return { key = "professions", title = string.format(T("Apri %s una volta", "Open %s once"), names),
		note = T("poi ogni ricetta mostra quanto rende", "each recipe then shows what it earns"), button = ns.Home.OpenButton(todo[1]) }
end

-- What the bags are worth to a merchant, in copper (the one price known
-- without an auction house).
function W.BagsWorth()
	local G, A = ns.Guard, ns.NativeAuction
	local sum = 0
	for id, n in pairs(bags()) do
		-- (Nothing of what the player keeps or never wants offered.)
		if not (A and A.Kept and A.Kept(id)) then sum = sum + num(G and G.VendorPrice and G.VendorPrice(id)) * n end
	end
	return sum
end

-- The way to the auction house, when one is known.
local function toAuction()
	local S = ns.Session
	local place = S and S.PlaceFor and S.PlaceFor("auction")
	if not (place and num(place.map) > 0) then return nil end
	return { kind = "action", label = T("Portami lì", "Take me there"), run = function() return ns.Places.Go(place) end }
end

-- ------------------------------------------------------------ the steps

-- The steps, in order: { key, title, done, note (one line), more (after
-- it), button }. Their number is the list's.
function W.Steps()
	local steps = {}
	local open = W.OpenStep()
	if open then steps[1] = open end
	-- The auction house: its prices.
	local Sc = ns.Scan
	local house = { key = "auction", title = T("Apri la casa d'aste", "Open the auction house") }
	local prices = W.Prices()
	if prices == "scan" or prices == "app" then
		house.done = true
		local age = prices == "scan" and Sc.AgeText and Sc.AgeText()
		house.note = age and string.format(T("prezzi letti (%s): passa il mouse su un oggetto, il tooltip dice cosa farne", "prices read (%s): hover over an item, its tooltip says what to do with it"), age)
			or T("prezzi dall'app desktop", "prices from the desktop app")
	elseif Sc and Sc.running then
		house.note = T("sto leggendo i prezzi: tieni aperta la finestra", "reading the prices: keep the window open")
	elseif Sc and Sc.atAuctionHouse then
		local wait = Sc.Wait and Sc.Wait() or 0
		if wait > 0 then
			house.note = string.format(T("il server permette una scansione ogni 15 minuti: tra %d min", "the server allows a scan every 15 minutes: in %d min"), math.ceil(wait / 60))
		else
			house.note = T("leggo tutti i prezzi in pochi secondi", "I read all its prices in a few seconds")
			house.button = { kind = "action", label = T("Scansiona l'asta", "Scan the auction house"), run = function() return Sc.Start() end }
		end
	else
		house.note = T("leggo tutti i prezzi in pochi secondi", "I read all its prices in a few seconds")
		house.button = toAuction()
	end
	if not house.done then
		local worth = W.BagsWorth()
		if worth >= W.BAGS_WORTH then
			house.more = string.format(T("un mercante paga %s quello che hai nelle borse: qui ti dico cosa vale di più", "a merchant pays %s for what your bags hold: here I tell you what is worth more"), ns.Coins(worth))
		end
	end
	steps[#steps + 1] = house
	-- The goal: chosen from the chips under the steps, at any time.
	local G = ns.Goal
	local goal = G and G.Get and G.Get()
	local pick = { key = "goal", title = T("Scegli un obiettivo", "Choose a goal"), done = goal ~= nil }
	if goal then
		pick.note = G.Card().title
	else
		pick.note = T("quanto oro, entro quando: ti dico quanto è probabile e i passi per arrivarci", "how much gold, by when: I tell you how likely it is and the steps to get there")
	end
	steps[#steps + 1] = pick
	return steps
end

-- The step to do now and its place in the list: at the auction house its
-- own, else the first not done; nil when none is left.
function W.Current(steps)
	steps = steps or W.Steps()
	local here = ns.Session and ns.Session.at == "auction"
	local first
	for i, s in ipairs(steps) do
		if not s.done then
			if here and s.key == "auction" then return s, i end
			first = first or i
		end
	end
	if first then return steps[first], first end
	return nil
end

-- The button of the step to do now, else of the first that has one
-- (Today's one button).
function W.MainButton(steps)
	steps = steps or W.Steps()
	local now = W.Current(steps)
	if now and now.button then return now.button, now end
	for _, s in ipairs(steps) do
		if s.button and not s.done then return s.button, s end
	end
	return nil
end

-- A step's button pressed: its first move. True when something was done.
function W.Press(i, steps)
	if ns.InCombat() then return false end
	local s = (steps or W.Steps())[i]
	local b = s and s.button
	if not (b and b.kind == "action" and type(b.run) == "function") then return false end
	local ok, did = pcall(b.run)
	if not ok then ns.RecordError(did) end
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
	return ok and did ~= false and did ~= nil
end

-- Today has shown the home (Terminal.lua): with the prices of a scan of the
-- player's own, the welcome has done its job.
function W.HomeShown()
	if not W.Active() or W.Prices() ~= "scan" then return end
	-- (Shown to the player, not to the full check.)
	if ns.Checkup and ns.Checkup.running then return end
	local g = store()
	if g and not g.done then g.done = ns.Now() end
end

-- ------------------------------------------------------------- on screen

-- The steps on Today drawn again, a moment after what changed them.
function W.RefreshSoon()
	local Te = ns.Terminal
	if not (Te and Te.frame and Te.frame:IsShown() and Te.tab == "today" and W.TodayFirst()) then return end
	if ns.Debounce then ns.Debounce("welcome", 1, Te.Refresh) else ns.Safe(Te.Refresh) end
end

-- Opens Today. `asked`: by the player (/ac start); else by itself, once at
-- login. In combat it waits for the fight's end. True when it is on screen.
function W.Show(asked)
	local Te = ns.Terminal
	if not (ns.db and Te and Te.ShowTab) then return false end
	if ns.InCombat() then
		W.pending = asked and "asked" or (W.pending or "auto")
		if asked then ns.Print(T("«Per cominciare» si apre dopo il combattimento.", "“To start” opens after the fight.")) end
		return false
	end
	if not Te.ShowTab("today") then return false end
	if not asked then
		local g = store()
		if g and not g.at then g.at = ns.Now() end
	end
	return true
end

-- At login: Today, once, for an account that never saw it.
function W.AtLogin()
	local g = kept()
	if not W.Active() or (g and g.at) then return end
	W.Show()
end

-- The very first scan of the account is over (Scan.lua): the one action,
-- with its gold, in the feed and in the middle of the screen (a click on it
-- opens Today).
function W.FirstScan()
	local g = kept()
	if ns.AppFile() or (g and g.done) then return end
	-- The login's news of the first time says nothing true any more.
	local H = ns.Home
	if ns.News then ns.News.Forget("plan") end
	local hero = H and H.Hero and H.Hero()
	if not (hero and hero.title and ns.Notify) then return end
	local text = string.format(T("Il tuo primo passo: %s", "Your first step: %s"), hero.title)
	if hero.figures then text = text .. " · " .. hero.figures:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
	ns.Notify("scan", text, { key = "first", action = "today", urgent = true })
end

-- ---------------------------------------------------------------- wiring

-- A save from before the welcome, with scans of its own, is past it.
ns.On("ADDON_LOADED", function(_, addon)
	local db = ns.db
	if addon ~= ns.name or not db then return end
	if type(db.guide) ~= "table" then
		if type(db.scan) == "table" then db.guide = { done = ns.Now() } end
	else
		-- (What the guide's card of before kept.)
		db.guide.hover, db.guide.closed, db.guide.acted = nil, nil, nil
	end
end)

-- Once the login's work is done: a few seconds after, put off to the
-- frames after the busiest one.
ns.On("PLAYER_LOGIN", function()
	local function go()
		-- (Once the prices that come with the addon are in, or known not to
		-- be: the steps never flash by before the home.)
		local function open()
			local Pk = ns.Pack
			if Pk and Pk.Then then Pk.Then(W.AtLogin) else W.AtLogin() end
		end
		if ns.Later then ns.Later("welcome", open) else ns.Safe(open) end
	end
	if C_Timer and C_Timer.After then C_Timer.After(4, go) else go() end
end)

-- What was asked for in a fight opens after it.
ns.On("PLAYER_REGEN_ENABLED", function()
	local pending = W.pending
	if not pending then return end
	W.pending = nil
	ns.Safe(W.Show, pending == "asked")
end)
