-- Azeroth Capital — core: namespace, saved data, events, helpers.
--
-- Design rules:
--  * Inside the game's own windows. What to do shows where the player
--    already looks: the item's tooltip, the profession window, the auction
--    house's search, sell window and bags (Native*.lua). The addon's own
--    windows open on demand (only Today opens by itself, for a new player).
--  * No bots. Buying, posting, cancelling and crafting stay the player's
--    own click on the game's buttons (the addon writes the quantity or the
--    price, the game's button does the rest). The game enforces this for
--    those functions, and the addon never works around it. What the game
--    allows without a click (searching, reading and taking mail, moving
--    bank items, writing in the game's own boxes) the addon does by itself.
--  * No internet (the game gives an addon none) and no hidden data. On the
--    game's hidden addon channel it says only its version number to the
--    guild and the group (Updates.lua; off in the options). Everything
--    recorded is visible in
--    WTF/Account/<ACCOUNT>/SavedVariables/AzerothCapital.lua, which the
--    desktop app reads after a logout or /reload.
--  * Cheap: work happens on events, batched with a short timer, never in
--    OnUpdate loops; nothing heavy runs in combat.

local ADDON_NAME, ns = ...
ns = ns or {}
ns.name = ADDON_NAME or "AzerothCapital"
-- The version the .toc declares (the one CurseForge and the app show).
ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ns.name, "Version"))
	or (GetAddOnMetadata and GetAddOnMetadata(ns.name, "Version")) or "0.7.0"
-- The app build this copy came with, stamped when the app is packaged
-- ("<build> · <commit>"): the self-test tells which code the game runs.
ns.build = "dev"
-- When this release was packaged (unix time), stamped by the packaging
-- script: a release weeks old reminds to look for a newer one (Updates.lua).
ns.released = nil
ns.SCHEMA = 2

local L = {}
ns.L = L
-- The language (ns.T, ns.Language, ns.SetLanguage) is Locale.lua's, loaded
-- with the catalogues before this file.

-- ------------------------------------------------------------- utilities

function ns.Now()
	if GetServerTime then return GetServerTime() end
	return time()
end

function ns.Print(msg)
	print("|cffd9b866Azeroth Capital|r: " .. tostring(msg))
end

-- Calls f safely: a broken API on one client build must never break the
-- rest of the addon.
-- Errors never break the game's own windows: they are caught, kept (the
-- last 20, with how often they happened) for the app's diagnostics, and
-- printed with /ac debug, each once a session. Each is counted by place
-- (the file and line it was raised at), for this version of the addon:
-- /ac errors, the self-test's report, the feedback page and the app's
-- diagnostics say the counts.
local MAX_ERRORS = 20
-- Places counted one by one at most; the rest under "?".
local MAX_PLACES = 30

-- An error's text with nothing of the player's in it: the addon's file and
-- line in place of the path the client gives (any folder before it, the
-- player's own included), no name of the account's characters nor of the
-- realm, no character's GUID.
function ns.CleanError(err) return ns.Cleaner()(err) end

-- What cleans a text so: one for many texts looks the names up once.
function ns.Cleaner()
	local names = {}
	local function name(n, as)
		if type(n) == "string" and #n >= 2 then names[#names + 1] = { n, as } end
	end
	if UnitName then
		local ok, n = pcall(UnitName, "player")
		if ok then name(n, "<name>") end
	end
	if GetRealmName then
		local ok, r = pcall(GetRealmName)
		if ok then name(r, "<realm>") end
	end
	for _, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		if type(c) == "table" then
			name(c.name, "<name>")
			name(c.surname, "<name>")
			if type(c.name) == "string" and type(c.surname) == "string" then name(c.name .. c.surname, "<name>") end
			name(c.realm, "<realm>")
		end
	end
	-- (Longest first: a name inside another goes after it.)
	table.sort(names, function(a, b) return #a[1] > #b[1] end)
	-- (Whole words: a character called «Craft» is not in «NativeCraft.lua».
	-- Nor is a file's own name one.)
	for _, n in ipairs(names) do
		local as = n[2]
		n[1] = "%f[%w\128-\255]" .. n[1]:gsub("%W", "%%%0") .. "%f[^%w\128-\255](%.?l?u?a?)"
		n[2] = function(after) return after ~= ".lua" and as .. after or nil end
	end
	return function(err)
		local msg = tostring(err)
		msg = msg:gsub("%a:([\\/])", "%1")
		msg = msg:gsub("[%w_%-%.]*[\\/][^:\n\"]*[\\/]([%w_%-%.]+%.lua)", "%1")
		msg = msg:gsub("Player%-%d+%-%x+", "Player-?")
		for _, n in ipairs(names) do msg = msg:gsub(n[1], n[2]) end
		return msg
	end
end

-- The errors of this version by place: the total, then { place, count }
-- the most first.
function ns.ErrorCounts()
	local c = ns.db and ns.db.errorCount
	if type(c) ~= "table" or c.v ~= ns.version or type(c.at) ~= "table" then return 0, {} end
	local places = {}
	for place, n in pairs(c.at) do places[#places + 1] = { place, n } end
	table.sort(places, function(a, b)
		if a[2] ~= b[2] then return a[2] > b[2] end
		return a[1] < b[1]
	end)
	return tonumber(c.n) or 0, places
end

function ns.RecordError(err, where)
	local msg = ns.CleanError(err):sub(1, 300)
	ns.lastError = msg
	-- Said once a session: an error raised again and again (a handler run
	-- on every frame) never floods the chat.
	ns.saidErrors = ns.saidErrors or {}
	if ns.debug and not ns.saidErrors[msg] then
		ns.saidErrors[msg] = true
		ns.Print("|cffff5555error|r " .. msg)
	end
	local db = ns.db
	if not db then return end
	local place = msg:match("([%w_%-]+%.lua:%d+)") or (type(where) == "string" and where:sub(1, 48)) or "?"
	local c = db.errorCount
	if type(c) ~= "table" or c.v ~= ns.version or type(c.at) ~= "table" then
		c = { v = ns.version, n = 0, at = {} }
		db.errorCount = c
	end
	c.n = (tonumber(c.n) or 0) + 1
	if c.at[place] == nil then
		local known = 0
		for _ in pairs(c.at) do known = known + 1 end
		if known >= MAX_PLACES then place = "?" end
	end
	c.at[place] = (c.at[place] or 0) + 1
	db.errors = db.errors or {}
	-- The same error again under this version counts on its line; under
	-- another version it is a line of its own (an older version's are set
	-- apart by /ac selftest).
	for _, e in ipairs(db.errors) do
		if type(e) == "table" and e.m == msg and e.v == ns.version then
			e.n, e.at = (e.n or 1) + 1, ns.Now()
			return
		end
	end
	-- (What came before it, the first time: Trail.lua.)
	db.errors[#db.errors + 1] = { at = ns.Now(), m = msg, n = 1, v = ns.version, t = ns.Trail and ns.Trail.Last() or nil }
	while #db.errors > MAX_ERRORS do table.remove(db.errors, 1) end
end

-- The app's lists (shopping, posts, crafts) for the character you are
-- playing. Exports since version 3 carry one set per character (`chars`);
-- a character the app has no lists for gets none rather than someone
-- else's. Older exports: one set for everyone.
--
-- ns.Lists() is what to do at the app's prices: none while its advice
-- stands aside (Market.lua ns.AppAside). ns.AppLists() is the character's
-- part of the file whatever its age, for what does not age with them: the
-- goal set in the app, the share of the gold kept in reserve.
local NO_LISTS = { shopping = {}, posts = {}, crafts = {} }
function ns.AppLists()
	local d = ns.AppFile()
	if not d then return NO_LISTS end
	if type(d.chars) ~= "table" then return d end
	local guid = UnitGUID and UnitGUID("player")
	local mine = guid and d.chars[guid]
	return type(mine) == "table" and mine or NO_LISTS
end
function ns.Lists()
	local mine = ns.AppData() and ns.AppLists() or NO_LISTS
	if mine == NO_LISTS then return mine end
	return ns.Never and ns.Never.Filter(mine) or mine
end

-- The unit price of one of your own auctions. Forever reports an owned
-- stack's buyoutAmount per unit (25s for 51 potions at 25s each, checked
-- against Auctionator in game); the Undercut check still verifies it on
-- search results that mark your units and remembers the answer
-- (ownPricePerUnit = false switches to the whole-stack reading).
function ns.OwnUnitPrice(buyout, quantity)
	if quantity <= 1 or not (ns.db and ns.db.ownPricePerUnit == false) then return buyout end
	return math.floor(buyout / quantity)
end

-- How many of an item make one stack (nil while the client has not loaded
-- it).
function ns.MaxStack(itemID)
	if not itemID then return nil end
	if C_Item and type(C_Item.GetItemMaxStackSizeByID) == "function" then
		local ok, n = pcall(C_Item.GetItemMaxStackSizeByID, itemID)
		if ok and tonumber(n) then return tonumber(n) end
	end
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if type(info) == "function" then
		local ok, _, _, _, _, _, _, _, stack = pcall(info, itemID)
		if ok and tonumber(stack) then return tonumber(stack) end
	end
	return nil
end

-- The unit price of a row of the game's item search (ItemSearchResultInfo):
-- a row groups identical auctions (one price, one or more sellers: its
-- `owners`), `quantity` of them at `buyoutAmount` each, and a purchase
-- (PlaceBid on the row's auctionID, at buyoutAmount) buys one of them.
-- Seen in game: ten copies of a formula posted at 75s each (the
-- merchant's price) showed as one row of 10 at 75s, which read as 7s 50c
-- each. An item that stacks keeps the old reading (the row's units for
-- buyoutAmount). Second value: true when one purchase buys one copy.
function ns.ItemRowUnit(itemID, buyout, quantity)
	quantity = tonumber(quantity) or 1
	if quantity <= 1 then return buyout, true end
	local stack = ns.MaxStack(itemID)
	if stack and stack > 1 then return math.floor(buyout / quantity), false end
	return buyout, true
end

function ns.Safe(f, ...)
	local ok, err = pcall(f, ...)
	if not ok then ns.RecordError(err) end
	return ok
end

-- The hooks on the game's functions and windows (the originals run
-- untouched): made here, so that the full check can list them all
-- (Traces.lua): the client does not tell who watches a function.
ns.hooks = {}
local function named(obj)
	if obj == _G then return "" end
	for _, name in ipairs({ "C_AuctionHouse", "C_Container", "C_TradeSkillUI", "GameTooltip", "AuctionHouseUtil", }) do
		if _G[name] == obj then return name .. "." end
	end
	local ok, name = pcall(function() return obj.GetDebugName and obj:GetDebugName() or obj.GetName and obj:GetName() end)
	return (ok and type(name) == "string" and name or "?") .. "."
end
function ns.HookGame(obj, name, fn)
	if type(obj) == "string" then obj, name, fn = _G, obj, name end
	ns.hooks[#ns.hooks + 1] = named(obj) .. tostring(name)
	hooksecurefunc(obj, name, fn)
end
-- The same for a script of a game's frame (OnShow, OnEnter…).
function ns.HookScript(frame, script, fn)
	ns.hooks[#ns.hooks + 1] = named(frame) .. script
	frame:HookScript(script, fn)
end

-- The item at a place of the bags (an ItemLocation), or nil. The client
-- raises an error when the place is empty, as a sell window's is for a
-- moment after its item went.
function ns.ItemAt(location)
	if not (location and C_Item and C_Item.GetItemID) then return nil end
	if type(location) == "table" and type(location.IsValid) == "function" then
		local ok, valid = pcall(location.IsValid, location)
		if ok and not valid then return nil end
	end
	local ok, id = pcall(C_Item.GetItemID, location)
	return ok and id or nil
end

-- A frame loop's work (an OnUpdate, a ticker): caught as ns.Safe does, and
-- once it errors it stays off until the next /reload, so that it never
-- errors again on every frame drawn. `key` names the loop (any value).
ns.loopsOff = {}
function ns.SafeLoop(key, f, ...)
	if ns.loopsOff[key] then return false end
	local ok, err = pcall(f, ...)
	if not ok then
		ns.loopsOff[key] = true
		ns.RecordError(err, type(key) == "string" and key or nil)
	end
	return ok
end

-- Runs f once after `delay` seconds, coalescing repeated requests with
-- the same key (bag updates arrive in bursts).
local pending = {}
function ns.Debounce(key, delay, f)
	if pending[key] then return end
	pending[key] = true
	local run = function()
		pending[key] = nil
		ns.Safe(f)
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(delay, run)
	else
		run()
	end
end

-- Text from data files shown in chat or on the UI: the game's escape
-- sequences (|c colours, |H links, |T textures) and control characters are
-- neutralised, so names cannot fake links, whispers or images.
function ns.Plain(s)
	if s == nil then return "" end
	s = tostring(s):gsub("|", "||"):gsub("%c", " ")
	if #s > 200 then s = s:sub(1, 200) .. "…" end
	return s
end

-- A value the client keeps secret from addons (in combat, during an
-- encounter): it reads as a string or a number, but using it is an error.
function ns.Secret(v)
	return issecretvalue ~= nil and issecretvalue(v) == true
end

function ns.InCombat()
	return InCombatLockdown and InCombatLockdown() or false
end

-- Variant key of an item link, matching the desktop app's format:
-- "" for plain items, "b:<sorted bonus ids>" when bonus ids are present
-- (random suffixes "of the Bear"… are bonus ids in this client).
-- Only gear has variants: a potion's link from the profession window
-- carries ids of its own, and it is the same potion as any other.
local GEAR = { [2] = true, [4] = true } -- weapon, armour

-- Whether copies of an item can differ (yes when the game does not say).
function ns.CanVary(itemID)
	local get = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
	itemID = tonumber(itemID)
	if not (get and itemID) then return true end
	local class = select(6, get(itemID))
	return class == nil or GEAR[class] == true
end

function ns.VariantFromLink(link)
	if type(link) ~= "string" then return "" end
	local data = link:match("item:([%-%d:]+)")
	if not data then return "" end
	if not ns.CanVary(data:match("^%d+")) then return "" end
	local fields = {}
	for v in (data .. ":"):gmatch("([^:]*):") do
		fields[#fields + 1] = v
	end
	-- item:id:enchant:gem1:gem2:gem3:gem4:suffix:unique:level:spec:mods:context:numBonus:bonus...
	local numBonus = tonumber(fields[13] or "") or 0
	if numBonus <= 0 then
		local suffix = tonumber(fields[7] or "") or 0
		if suffix ~= 0 then return "s:" .. suffix end
		return ""
	end
	local bonus = {}
	for i = 1, numBonus do
		local b = tonumber(fields[13 + i] or "")
		if b then bonus[#bonus + 1] = b end
	end
	if #bonus == 0 then return "" end
	table.sort(bonus)
	return "b:" .. table.concat(bonus, ",")
end

-- ------------------------------------------------------------ saved data

local function regionSlug()
	local r = GetCurrentRegionName and GetCurrentRegionName()
	if type(r) == "string" and r ~= "" then return r:lower() end
	return nil
end

-- Forever has no realms: the ruleset is read from the game rules.
function ns.DetectRuleset()
	local db = AzerothCapitalDB
	if db and db.settings and db.settings.ruleset and db.settings.ruleset ~= "auto" then
		return db.settings.ruleset
	end
	if not (C_GameRules and C_GameRules.IsGameRuleActive and Enum and Enum.GameRule) then return nil end
	local function active(rule)
		if rule == nil then return false end
		local ok, v = pcall(C_GameRules.IsGameRuleActive, rule)
		return ok and v == true
	end
	local pvp = active(Enum.GameRule.PvPRuleset)
	local rp = active(Enum.GameRule.RPRuleset)
	local hardcore = active(Enum.GameRule.HardcoreRuleset)
	if hardcore then return "hardcore" end
	if pvp and rp then return "rp-pvp" end
	if rp then return "rp" end
	if pvp then return "pvp" end
	return "normal"
end

function ns.InitDB()
	local fresh = type(AzerothCapitalDB) ~= "table" or (AzerothCapitalDB.schema or 0) < ns.SCHEMA
	if fresh then
		-- Schema 1 (prototype) stored a hex-encoded string: start over.
		AzerothCapitalDB = { schema = ns.SCHEMA, characters = {}, schematics = {}, points = {}, settings = {} }
	end
	local db = AzerothCapitalDB
	db.schema = ns.SCHEMA
	db.addon = ns.version
	db.characters = db.characters or {}
	db.schematics = db.schematics or {}
	db.points = db.points or {}
	db.items = db.items or {}
	db.merchants = db.merchants or {}
	db.settings = db.settings or {}
	if db.settings.tooltip == nil then db.settings.tooltip = true end
	if db.settings.alertSound == nil then db.settings.alertSound = true end
	ns.RetirePanels(db, fresh)
	if type(db.purchases) ~= "table" then db.purchases = {} end
	local build, _, _, interface = nil, nil, nil, nil
	if GetBuildInfo then build, _, _, interface = GetBuildInfo() end
	db.client = {
		interface = interface,
		build = build,
		locale = GetLocale and GetLocale() or nil,
		region = regionSlug(),
	}
	ns.db = db
	if not db.noNames and ns.ForgetNames then ns.ForgetNames(db) end
end

-- The addon's own Auction, Profession and Next step panels are retired
-- (0.15.0): buying, selling and crafting happen in the game's own windows.
-- Their saved switches and places go at load; a player who had them is
-- told once, at login, where everything is now (Session.lua): the switch
-- on, or a save from before they were off by default (0.13.0), which has
-- no `native` but, as every save before this one, a `craftPanel`.
function ns.RetirePanels(db, fresh)
	local s = db.settings
	local before013 = s.native == nil and s.craftPanel ~= nil
	if not fresh and (s.panels == true or before013) then ns.panelsRetired = true end
	s.panels, s.native, s.craftPanel, s.auctionPanel, s.hud, s.hudPos = nil, nil, nil, nil, nil, nil
	if type(s.windows) == "table" then s.windows.auction, s.windows.craft = nil, nil end
	-- What only the panels set, on each character: the path's shopping
	-- taken back by hand (it goes on the list by itself again) and the day
	-- the Auction panel posted a lot of the stock for the reset.
	for _, c in pairs(type(db.characters) == "table" and db.characters or {}) do
		if type(c) == "table" then c.levelAuto, c.resetLots = nil, nil end
	end
end

-- The one chat line about it, and the answer of the commands that opened
-- the panels (/ac ah, /ac craft, /ac panels).
function ns.RetiredPanels()
	return ns.T("i pannelli Asta, Professione e Prossimo passo sono stati ritirati: comprare, vendere e creare si fa nelle finestre del gioco (la lista sopra la ricerca della casa d'aste, il prezzo già scritto quando vendi, il profitto nella finestra della professione). Il prossimo passo è in cima a Oggi: clic sul pulsante della minimappa.",
		"the Auction, Profession and Next step panels are retired: buying, selling and crafting happen in the game's own windows (the list over the auction house's search, the price already written when you sell, the profit in the profession window). The next step is at the top of Today: click the minimap button.")
end

-- How long ago, from the seconds passed, one wording wherever data tell
-- their age: «meno di un'ora fa», «3 h fa», and in days from two days on.
function ns.AgoText(seconds)
	local hours = (tonumber(seconds) or 0) / 3600
	if hours < 1 then return ns.T("meno di un'ora fa", "less than an hour ago") end
	if hours < 48 then return string.format(ns.T("%d h fa", "%d h ago"), math.floor(hours)) end
	return string.format(ns.T("%d g fa", "%d d ago"), math.floor(hours / 24))
end

-- Copper as short plain text for sentences and labels: "3g 20s", "12s
-- 50c", "54c" (copper dropped from a gold up). The coins' letters are the
-- language's (ns.Symbol).
function ns.Coins(copper)
	local c = math.floor(math.abs(tonumber(copper) or 0) + 0.5)
	local g, s, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
	local G, S, C = ns.Symbol("coin.gold"), ns.Symbol("coin.silver"), ns.Symbol("coin.copper")
	if g > 0 then return g .. G .. (s > 0 and (" " .. s .. S) or "") end
	if s > 0 then return s .. S .. (cp > 0 and (" " .. cp .. C) or "") end
	return cp .. C
end

-- A gain or a loss: "+60s", "-12s 30c"; neither: "pari" / "even".
function ns.Signed(copper)
	local v = tonumber(copper) or 0
	if math.floor(math.abs(v) + 0.5) == 0 then return ns.T("pari", "even") end
	return (v < 0 and "-" or "+") .. ns.Coins(v)
end

-- The game's own coins, as the client itself writes them in a text; nil
-- where it does not, or when the player asked for letters (the game's
-- colourblind mode, which does the same with every amount of the game).
local coins
local function coinArt()
	if GetCVar and GetCVar("colorblindMode") == "1" then return nil end
	if coins == nil then
		local C = C_CurrencyInfo
		local ok, s = false, nil
		if C and type(C.GetCoinTextureString) == "function" then ok, s = pcall(C.GetCoinTextureString, 10101) end
		local g, si, co = (ok and type(s) == "string" and s or ""):match("^1(|[TA].-|[ta])%s*1(|[TA].-|[ta])%s*1(|[TA].-|[ta])$")
		-- (As high as the letters beside them, whatever their size.)
		local function fit(t) return (t:gsub("^(|[TA][^:|]+):%d+:%d+", "%1:0:0")) end
		coins = g and { fit(g), fit(si), fit(co) } or false
	end
	return coins or nil
end

-- A figure to look at (a list's right column, a card, a tooltip) with the
-- coins in place of their letters: "3g 20s" as the game writes it. Only
-- for what is drawn: sentences, chat, whispers and what is copied keep the
-- letters (a coin cannot be sent, nor pasted outside the game).
function ns.Coined(text)
	if type(text) ~= "string" or not text:find("%d") then return text end
	local art = coinArt()
	if not art then return text end
	-- (A colour's code may end in a figure and a letter of its own.)
	local out = text:gsub("|c%x%x%x%x%x%x%x%x", "%0\1")
	for i, k in ipairs({ "coin.gold", "coin.silver", "coin.copper" }) do
		local letter = ns.Symbol(k):gsub("%p", "%%%0")
		out = out:gsub("(%d)" .. letter .. "%f[^%w\1\128-\255]", "%1" .. art[i]:gsub("%%", "%%%%"))
	end
	return (out:gsub("\1", ""))
end

-- Where the free desktop app is (it is optional: the addon works alone):
-- the site's download page, for Mac and Windows, with how to install it.
-- The game cannot open a link: it is shown to copy (ns.Items.Copy).
ns.APP_URL = "https://azerothcapital.com/download/"
ns.APP_DOWNLOAD = ns.APP_URL

-- The app's link in the copy box, with a title saying what it is.
function ns.CopyAppLink()
	if not (ns.Items and ns.Items.Copy) then return false end
	return ns.Items.Copy(ns.APP_DOWNLOAD, ns.T("App desktop gratuita (facoltativa): copia il link", "Free desktop app (optional): copy the link"))
end

-- Where to say what works and what does not: the site's feedback page
-- (it posts to the project's Discord) and the Discord itself. The game
-- cannot open a link: both are shown to copy (/ac feedback, /ac discord).
ns.FEEDBACK_URL = "https://azerothcapital.com/feedback/"
ns.FEEDBACK_URL_IT = "https://azerothcapital.com/it/feedback/"
ns.DISCORD_URL = "https://discord.gg/Mbw7CKqhy"

-- A value for an address: letters, digits, dot, dash and underscore, at
-- most 24 of them (a version, a build); anything else is left out.
function ns.UrlValue(value)
	local s = tostring(value or ""):gsub("[^%w%._%-]", "")
	return s:sub(1, 24)
end

-- The feedback page in the player's language, told the addon's version
-- and the game client's: ".../feedback/?v=0.30.0&p=addon&c=1.60.1".
function ns.FeedbackURL()
	local q = "?v=" .. ns.UrlValue(ns.version) .. "&p=addon"
	local client
	if GetBuildInfo then
		local ok, v = pcall(GetBuildInfo)
		if ok then client = ns.UrlValue(v) end
	end
	if client and client ~= "" then q = q .. "&c=" .. client end
	return ns.T(ns.FEEDBACK_URL_IT, ns.FEEDBACK_URL) .. q
end

-- The line under the copy box for a link: copy it, open it in a browser.
local function browserHint()
	return IsMacClient and IsMacClient() and ns.T("Cmd+C per copiare, poi aprilo nel browser.", "Cmd+C to copy, then open it in your browser.")
		or ns.T("Ctrl+C per copiare (Cmd+C su Mac), poi aprilo nel browser.", "Copy (Ctrl+C, Cmd+C on a Mac) and open it in your browser.")
end

-- /ac errors: how many errors this version recorded and where, in the
-- chat (the whole list to copy is the self-test's).
function ns.ShowErrors()
	local total, places = ns.ErrorCounts()
	if total == 0 then
		ns.Print(ns.T("Nessun errore registrato da questa versione.", "No errors recorded by this version."))
		return total
	end
	ns.Print(string.format(ns.T("Errori registrati da questa versione: %d", "Errors recorded by this version: %d"), total))
	for i = 1, math.min(5, #places) do print(string.format("  %s ×%d", places[i][1], places[i][2])) end
	print("  " .. ns.T("L'elenco da copiare: /ac selftest. Per scrivercelo: /ac feedback.", "The list to copy: /ac selftest. To tell us: /ac feedback."))
	return total
end

-- /ac feedback: the feedback page to copy, the Discord invite under it
-- (and how many errors this version recorded, when it did).
function ns.ShowFeedback()
	if not (ns.Items and ns.Items.Copy) then return false end
	local hint = browserHint()
	local errors = ns.ErrorCounts()
	if errors > 0 then
		hint = hint .. " " .. string.format(ns.T("Errori registrati da questa versione: %d (/ac errors dice dove; /ac selftest li dà da copiare nel modulo).",
			"Errors recorded by this version: %d (/ac errors says where; /ac selftest gives them to copy into the form)."), errors)
	end
	-- After a blocked action: how to get the game's own record of its
	-- cause, which the addon cannot read.
	if ns.WasBlocked() then
		hint = hint .. " " .. ns.T("Il gioco ha bloccato un'azione dell'addon: per trovarne la causa scrivi /console taintLog 2, rifai quello che è successo, esci dal gioco e allega il file _forever_/Logs/taint.log (poi /console taintLog 0).",
			"The game blocked an action of the addon: to find its cause type /console taintLog 2, do again what happened, quit the game and attach the file _forever_/Logs/taint.log (then /console taintLog 0).")
	end
	return ns.Items.Copy(ns.FeedbackURL(), ns.T("Un problema o un'idea? La pagina per scrivercelo:", "A problem or an idea? The page to tell us:"),
		{ second = ns.DISCORD_URL, secondTitle = ns.T("O sul Discord di Azeroth Capital:", "Or on the Azeroth Capital Discord:"), hint = hint })
end

-- /ac discord: the invite to copy.
function ns.ShowDiscord()
	if not (ns.Items and ns.Items.Copy) then return false end
	return ns.Items.Copy(ns.DISCORD_URL, ns.T("Il Discord di Azeroth Capital:", "The Azeroth Capital Discord:"), { hint = browserHint() })
end

-- What the app adds to a feature that needs it, said once: the link and
-- what to do in game instead. `what`: the feature ({ it, en }); `alt`:
-- the in-game alternative ({ it, en }).
function ns.NeedsApp(what, alt)
	local text = string.format(ns.T("%s: serve l'app desktop gratuita (facoltativa), %s.", "%s: needs the free desktop app (optional), %s."), ns.T(what[1], what[2]), ns.APP_URL)
	-- (The player has it: its data is what is missing.)
	if ns.AppAside() then text = string.format(ns.T("%s: servono dati nuovi dell'app: aprila, poi Sincronizza (/ac sync).", "%s: needs new data from the app: open it, then Sync (/ac sync)."), ns.T(what[1], what[2])) end
	if alt then text = text .. " " .. ns.T("In gioco: ", "In game: ") .. ns.T(alt[1], alt[2]) end
	return text
end

-- A tick and a cross the game always draws (the ready check's icons):
-- "✓" is missing from the chat font.
ns.TICK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:0|t"
ns.CROSS = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:0|t"

-- Upper case with the accents too ("più" → "PIÙ", "où ça" → "OÙ ÇA", "für"
-- → "FÜR": string.upper changes single bytes only). From à to þ the capital
-- is 32 before, but for ÷; œ is on its own.
function ns.Upper(s)
	s = string.upper(tostring(s or ""))
	s = s:gsub("\195([\160-\182\184-\190])", function(c) return "\195" .. string.char(c:byte() - 32) end)
	return (s:gsub("\197\147", "\197\146"))
end

-- The record of the logged-in character, created on first use.
function ns.Char()
	local db = ns.db
	if not db then return nil end
	-- (Read once in a piece of work that asks for it hundreds of times.)
	local pass = ns.Pass and ns.Pass()
	if pass and pass.char and pass.charOf == db then return pass.char end
	local guid = UnitGUID and UnitGUID("player")
	if not guid then return nil end
	local c = db.characters[guid]
	if not c then
		c = { guid = guid, seen = {} }
		db.characters[guid] = c
	end
	local name, surname = UnitName("player")
	c.name = name or c.name
	if type(surname) == "string" and surname ~= "" then c.surname = surname end
	-- The realm, where the client says it: a seller's name at the auction
	-- house is "Name-Realm" off the player's own realm, and the account's
	-- characters are told from others by both (Rivals.lua).
	local realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName and GetRealmName())
	if type(realm) == "string" and realm ~= "" then c.realm = realm end
	c.faction = (UnitFactionGroup and UnitFactionGroup("player")) or c.faction
	local _, race = UnitRace("player")
	c.race = race or c.race
	local _, class = UnitClass("player")
	c.class = class or c.class
	c.level = UnitLevel("player") or c.level
	c.region = regionSlug() or c.region
	c.ruleset = ns.DetectRuleset() or c.ruleset
	c.seen = c.seen or {}
	c.updated = ns.Now()
	if pass then pass.char, pass.charOf = c, db end
	return c
end

function ns.Seen(c, section)
	c.seen[section] = ns.Now()
	c.updated = ns.Now()
end

-- ---------------------------------------------------------------- events

local frame = CreateFrame("Frame")
ns.frame = frame
local handlers = {}

-- Events about a unit that the addon reads for the player alone: the
-- casts (a disenchant, a craft, a farm's gathering, an enchant in a
-- trade). Registered for "player" only, so the casts of every unit around
-- (a raid, a capital's crowd) never reach the addon; on a client without
-- RegisterUnitEvent they are registered whole and the others' are dropped
-- before any handler runs.
local PLAYER_ONLY = {
	UNIT_SPELLCAST_START = true, UNIT_SPELLCAST_SUCCEEDED = true,
	UNIT_SPELLCAST_FAILED = true, UNIT_SPELLCAST_INTERRUPTED = true,
}
ns.PLAYER_ONLY = PLAYER_ONLY

-- Registers `fn` for `event`. Events this client does not know are
-- skipped instead of raising an error.
-- An action the game kept for its own interface and refused to this addon
-- (ADDON_ACTION_BLOCKED, ADDON_ACTION_FORBIDDEN: the game names the
-- function). Kept with the errors (/ac selftest, the app's diagnostics) and
-- said once in the news, so that a report can name what to fix. `what`:
-- the addon's state at that moment (which window, which errand).
--
-- It fails closed: what was running stops and stays off until the player
-- turns it back on (Options › Advanced): an errand at work (Errands.lua
-- E.OnBlocked), and, with the auction house or a profession open, the
-- writing into the game's own windows (ns.WriteBoxes); a press of the key
-- that posts (PostKey.lua) puts off that key alone.
local REFUSED = { UseContainerItem = true, PurchaseBankTab = true }
function ns.Blocked(addon, fn, what)
	if addon ~= ns.name then return false end
	local where, open = {}, {}
	for _, w in ipairs(type(what) == "table" and what or {}) do
		where[#where + 1] = tostring(w)
		open[tostring(w)] = true
	end
	-- With the fields of the game's windows an addon wrote last (Clean.lua):
	-- what the game held against the addon is among them.
	local marks = ns.Clean and ns.Clean.Names(ns.Clean.Marks()) or ""
	ns.Trail.Add("refused by the game: " .. tostring(fn or "?"))
	ns.RecordError(string.format("blocked: %s%s%s", tostring(fn or "?"), #where > 0 and (" (" .. table.concat(where, ", ") .. ")") or "",
		marks ~= "" and ("; written by addons: " .. marks) or ""))
	if ns.NativeCraft and ns.NativeCraft.OnBlocked and ns.NativeCraft.OnBlocked(fn) then return true end
	if ns.Basket and ns.Basket.OnBlocked(fn) then return true end
	local off = {}
	if ns.Errands and ns.Errands.OnBlocked then
		for _, name in ipairs(ns.Errands.OnBlocked(open) or {}) do off[#off + 1] = name end
	end
	local put = ns.Orders and ns.Orders.OnBlocked and ns.Orders.OnBlocked(fn, open)
	local s = ns.db and ns.db.settings
	local key = open.auction and ns.PostKey and ns.PostKey.OnBlocked()
	if key then
		off[#off + 1] = key
	elseif s and (open.auction or open.profession) and s.writeBoxes ~= false then
		s.writeBoxes = false
		off[#off + 1] = ns.T("la scrittura nelle finestre del gioco", "writing in the game's windows")
	end
	if ns.Notify then
		local text = string.format(ns.T("Il gioco ha bloccato un'azione di Azeroth Capital (%s).", "The game blocked an action of Azeroth Capital (%s)."), tostring(fn or "?"))
		if #off > 0 then
			text = text .. " " .. string.format(ns.T("Ho spento %s: lo riaccendi in Opzioni › Avanzate.", "Turned off: %s (back on in Options › Advanced)."), table.concat(off, ", "))
		end
		if put then text = text .. " " .. put end
		-- The bags' items and the bank stay refused until the interface is
		-- loaded again: said first, it is what the player needs now.
		if REFUSED[(tostring(fn):match("^[%w_]+"))] then
			text = text .. " " .. ns.T("Se un oggetto delle borse o la banca non rispondono, scrivi /reload: tornano a posto.", "If an item in the bags or the bank does not respond, type /reload: they work again.")
		end
		text = text .. " " .. ns.T("Scrivicelo con /ac feedback: ci serve per correggerlo.", "Tell us with /ac feedback: it helps us fix it.")
		ns.Notify("alert", text, { key = "blocked:" .. tostring(fn), action = "options" })
	end
	return true
end

-- Whether the addon may write into the game's own windows: the price and
-- the quantity at the auction house, its searches, the quantity in the
-- profession window (the recipe is picked by the game itself: NativeCraft.lua
-- K.MayPick). On unless the player turned it
-- off, or a blocked action turned it off (ns.Blocked). Off, the addon
-- still says the price and the quantity; the player types them.
function ns.WriteBoxes()
	return not (ns.db and ns.db.settings and ns.db.settings.writeBoxes == false)
end

-- The writing an older version lost to a refused item or bank tab, whose
-- cause this one takes away (Clean.lua): said once, with where to turn it
-- back on. Never turned on by itself: off may be the player's choice.
function ns.OfferWriting()
	local s = ns.db and ns.db.settings
	if not s or s.writeBoxes ~= false or s.writeOffered or not ns.Notify then return false end
	for _, e in ipairs(type(ns.db.errors) == "table" and ns.db.errors or {}) do
		local fn = type(e) == "table" and e.v ~= ns.version and type(e.m) == "string" and e.m:match("^blocked: ([%w_]+)")
		if fn and REFUSED[fn] then
			s.writeOffered = true
			ns.Notify("alert", ns.T("Azeroth Capital non scrive più prezzi e quantità nelle finestre del gioco: si era spento quando il gioco ha bloccato un'azione. Questa versione toglie la causa: lo riaccendi in Opzioni › Avanzate.",
				"Azeroth Capital no longer writes prices and quantities in the game's windows: it turned itself off when the game blocked an action. This version removes the cause: turn it back on in Options › Advanced."), { key = "writing-off", action = "options" })
			return true
		end
	end
	return false
end

-- Whether the game refused an action of this version of the addon.
function ns.WasBlocked()
	for _, e in ipairs(ns.db and type(ns.db.errors) == "table" and ns.db.errors or {}) do
		if type(e) == "table" and e.v == ns.version and type(e.m) == "string" and e.m:find("^blocked: ") then return true end
	end
	return false
end

-- What each event's handlers cost (Perf.lua: /ac perf): a record per
-- event, made when it is first registered; the dispatcher adds to it.
local P = ns.Perf
local clock = P and P.Clock
local eventStats = {}
-- Events whose handlers make a measure of their own.
local MEASURED = { PLAYER_LOGIN = "login", AUCTION_HOUSE_SHOW = "ahopen" }

function ns.On(event, fn)
	if not handlers[event] then
		handlers[event] = {}
		if P then eventStats[event] = P.EventRecord(event) end
		local valid = true
		if C_EventUtils and C_EventUtils.IsEventValid then
			valid = C_EventUtils.IsEventValid(event)
		end
		if valid then
			local unitOnly = PLAYER_ONLY[event] and type(frame.RegisterUnitEvent) == "function"
				and pcall(frame.RegisterUnitEvent, frame, event, "player")
			if not unitOnly then pcall(frame.RegisterEvent, frame, event) end
		end
	end
	table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
	local list = handlers[event]
	if not list then return end
	-- Another unit's cast (a client that registered the event whole): no
	-- handler wants it. A unit the client keeps secret goes to the
	-- handlers, which leave it alone themselves.
	if PLAYER_ONLY[event] then
		local unit = ...
		if not ns.Secret(unit) and unit ~= "player" then return end
	end
	if not clock then
		for _, fn in ipairs(list) do ns.Safe(fn, event, ...) end
		return
	end
	local t0 = clock()
	-- The game read the saved data between the last file and this.
	local mine = event == "ADDON_LOADED" and ... == ns.name
	if mine and P.filesEnd then P.Add("savedvars", t0 - P.filesEnd) end
	for _, fn in ipairs(list) do
		ns.Safe(fn, event, ...)
	end
	local ms = clock() - t0
	local r = eventStats[event]
	if r and ms >= 0 then
		r.n, r.sum, r.last = r.n + 1, r.sum + ms, ms
		if ms > r.max then r.max = ms end
	end
	local key = MEASURED[event]
	if key then P.Add(key, ms) elseif mine then P.Add("loaded", ms) end
end)

-- ------------------------------------------------------------ the stamp
-- An item's tooltip reads the plan (the sets to buy, the buy list, what is
-- held, what the professions need) and the prices: worked out on every
-- call, while the mouse rests on an item (the game draws its tooltip
-- several times a second), that is milliseconds each time. What they come
-- from changes far less often: the bags, the gold, the mail, the auction
-- house's answers, a merchant, a trade, the gear, the professions, the
-- app's data, a scan, a purchase, a setting. A result is kept under a
-- stamp (ns.Memo) that moves whenever one of them may have changed:
--   * an event that says so (STAMP_EVENTS), an item's data that came;
--   * ns.Touch(), from the code that changes one (a purchase recorded), or
--     ns.Moved() when no price does;
--   * a change of what is cheap to look at on each read (`look`): the
--     app's data and its lists, the gold, the character and its mail,
--     bags, bank and professions, the saved data, its purchases, scans and
--     settings, the language.
-- Kept at most ns.MEMO_TTL seconds whatever happens, for a change nothing
-- announced. An item's tooltip (ns.Patiently) takes what stands under the
-- stamp for ns.PATIENCE seconds: the mouse goes over one item after another
-- a few seconds apart, and the plan, the buy list and the recipes, none of
-- which had moved, were worked out again at each, eleven times the
-- tooltip's own work.
ns.MEMO_TTL = 1
ns.PATIENCE = 15
local patient = 0
local stamp, told, wide = 0, 0, 0

function ns.Touch()
	stamp, told, wide = stamp + 1, told + 1, wide + 1
end

-- The same for what changes no price.
function ns.Moved()
	stamp, wide = stamp + 1, wide + 1
end

-- The same for what changes only what the character holds: the bags, the
-- gold, a craft made. They come many times a minute, and what is worked out
-- of prices, professions and gear alone stands (ns.WideStamp).
function ns.HeldMoved()
	stamp = stamp + 1
end

-- A stamp for what an item's price rests on alone (Guard.lua G.Ask): it
-- moves with a scan, a search the client received, the app's data, the
-- house the character stands at, and with ns.Touch; not with the bags, the
-- gold or a craft, which come many times a minute.
local priced, priceStamp = {}, 0
local function stampNow()
	local db, d = ns.db, AzerothCapitalAppData
	local scan = db and db.scan
	if type(d) ~= "table" then d = nil end
	local a, b, c = d and d.generated, d and d.prices, d and d.market
	local at, market = type(scan) == "table" and scan.at or nil, ns.Scan and ns.Scan.Market and db and ns.Scan.Market() or nil
	local searches, history = ns.Guard and ns.Guard.stamp or 0, db and db.history
	local aside = d and ns.AppAside() or false
	local p = priced
	if p.aside ~= aside or p.d ~= d or p.a ~= a or p.b ~= b or p.c ~= c or p.db ~= db or p.scan ~= scan or p.at ~= at or p.market ~= market or p.searches ~= searches or p.history ~= history or p.told ~= told then
		p.d, p.a, p.b, p.c, p.db, p.scan, p.at, p.market, p.searches, p.history, p.told, p.aside = d, a, b, c, db, scan, at, market, searches, history, told, aside
		priceStamp = priceStamp + 1
	end
	return priceStamp
end
-- (Asked for each item of a list: looked at once in a piece of work, and
-- again after a search or ns.Touch in it, or for the other house.)
function ns.PriceStamp()
	local pass = ns.Pass()
	if not pass then return stampNow() end
	local house, searches = ns.CurrentHouse and ns.CurrentHouse() or "", ns.Guard and ns.Guard.stamp or 0
	if pass.priced and pass.pricedHouse == house and pass.pricedTold == told and pass.pricedSearches == searches then return pass.priced end
	pass.priced, pass.pricedHouse, pass.pricedTold, pass.pricedSearches = stampNow(), house, told, searches
	return pass.priced
end

local STAMP_EVENTS = {
	"BAG_UPDATE_DELAYED", "PLAYER_MONEY", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP",
	"BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED",
	"MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "UPDATE_PENDING_MAIL",
	"AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "OWNED_AUCTIONS_UPDATED",
	"COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED",
	"COMMODITY_PURCHASE_SUCCEEDED", "AUCTION_HOUSE_PURCHASE_COMPLETED",
	"MERCHANT_SHOW", "MERCHANT_UPDATE", "MERCHANT_CLOSED",
	"TRADE_SHOW", "TRADE_CLOSED", "TRADE_ACCEPT_UPDATE",
	"TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE", "TRADE_SKILL_ITEM_CRAFTED_RESULT",
	"NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "UNIT_SPELLCAST_SUCCEEDED", "LOOT_CLOSED", "ZONE_CHANGED_NEW_AREA",
}
ns.STAMP_EVENTS = STAMP_EVENTS
-- Of those, the ones that say only that what is held changed.
local HELD_EVENTS = { BAG_UPDATE_DELAYED = true, PLAYER_MONEY = true, LOOT_CLOSED = true, UNIT_SPELLCAST_SUCCEEDED = true, TRADE_SKILL_ITEM_CRAFTED_RESULT = true }
ns.HELD_EVENTS = HELD_EVENTS

-- What is cheap to look at, as last seen: a change of any moves the stamp.
-- The app's lists are looked at by their tables and their lengths; of the
-- settings (changed in place by the options and /ac), those the plan is
-- worked out with.
local LISTS = { "shopping", "posts", "crafts", "deals", "carry", "plan" }
local SETTINGS = { "levelSure", "ruleset", "lang" }
local seen, looking = {}, {}
-- Of what is looked at, by its place in `now` below, what changes only
-- what is held: the gold, the purchases, the mail, the bags, the bank.
local HELD = { [2] = true, [5] = true, [6] = true, [7] = true, [12] = true, [13] = true, [14] = true, [15] = true, [16] = true, [20] = true }
local function look()
	local db = ns.db
	local guid = UnitGUID and UnitGUID("player")
	local c = db and guid and type(db.characters) == "table" and db.characters[guid] or nil
	if type(c) ~= "table" then c = nil end
	local p = db and db.purchases
	local log = type(p) == "table" and p.log or nil
	local mail = c and c.mail
	local d = type(AzerothCapitalAppData) == "table" and AzerothCapitalAppData or nil
	local now = looking
	now[1], now[2], now[3], now[4] = AzerothCapitalAppData, (GetMoney and GetMoney()) or 0, guid, db
	now[5], now[6], now[7] = p, log, type(log) == "table" and #log or 0
	now[8], now[9] = db and db.scan, db and db.scans
	now[10] = db and type(db.scan) == "table" and db.scan.at or nil
	now[11], now[12], now[13] = c, mail, type(mail) == "table" and #mail or 0
	now[14] = c and type(c.seen) == "table" and c.seen.mail or nil
	now[15], now[16], now[17] = c and c.bags, c and c.bank, c and c.professions
	now[18], now[19] = db and db.settings, db and db.schematics
	now[20] = ns.Session and ns.Session.startMoney
	now[21] = ns.Language()
	now[22], now[23], now[24], now[25] = d and d.generated, d and d.basis, d and d.market, d and d.chars
	local lists = d and ns.Lists() or nil
	local n = 25
	for _, field in ipairs(LISTS) do
		local l = lists and lists[field]
		now[n + 1], now[n + 2] = l, type(l) == "table" and #l or 0
		n = n + 2
	end
	local settings = db and type(db.settings) == "table" and db.settings or nil
	for _, key in ipairs(SETTINGS) do
		n = n + 1
		now[n] = settings and settings[key]
	end
	-- (The hour at which the app's prices are too old: nothing announces it.)
	n = n + 1
	now[n] = d and ns.AppAside() or false
	local changed, more = false, false
	for i = 1, n do
		if seen[i] ~= now[i] then
			seen[i] = now[i]
			changed = true
			if not HELD[i] then more = true end
		end
	end
	if changed then stamp = stamp + 1 end
	if more then wide = wide + 1 end
end

-- The stamp now: it moved since a result was kept, the result is stale.
-- Not looked at again while a result is being worked out (`steady`): what
-- one asks of another is asked thousands of times then, and nothing the
-- addon did not announce changes in the middle of its own work.
-- `pass`: what such a piece of work read of the client that stays as it is
-- until it ends (the character, the house, the lists built from the bags),
-- each kept by the function that reads it (ns.Pass); a new one each time.
local steady, pass = 0, nil
function ns.Pass() return pass end
function ns.Stamp()
	if steady == 0 then look() end
	return stamp
end

-- The stamp of all but what the character holds (ns.HeldMoved): for a
-- result that says itself which items it counted.
function ns.WideStamp()
	if steady == 0 then look() end
	return wide
end

-- `fn(...)` with one look at the start, for a list that asks many kept
-- results (the day, a page of the terminal, a tooltip): what it gives, or
-- its error as it was. Never around work put off that waits for the next
-- frame (ns.Later): Lua lets no job wait inside a protected call.
local function back(ok, ...)
	steady = steady - 1
	if steady == 0 then pass = nil end
	if not ok then error((...), 0) end
	return ...
end
function ns.Steady(fn, ...)
	if steady == 0 then
		look()
		pass = {}
	end
	steady = steady + 1
	return back(pcall(fn, ...))
end

-- `fn` as a function that always runs so (what draws, what reads the day).
function ns.Steadily(fn)
	return function(...) return ns.Steady(fn, ...) end
end

-- `fn()`, worked out once in a piece of work (ns.Steady) and kept under
-- `key`, apart for each house asked for (ns.AtHouse); worked out each time
-- outside one, and again once something the addon announces moved. The
-- value is shared and read only, and never nil.
function ns.Once(key, fn)
	local p = pass
	if not p then return fn() end
	local house = ns.CurrentHouse and ns.CurrentHouse() or ""
	local kept = p[house]
	if not kept or kept.stamp ~= stamp then
		kept = { stamp = stamp }
		p[house] = kept
	end
	local v = kept[key]
	if v == nil then
		v = fn()
		kept[key] = v
	end
	return v
end

-- The game's clock (seconds, with fractions); the server's whole seconds
-- where there is none.
function ns.Clock()
	return (GetTime and GetTime()) or ns.Now()
end

-- Whether a result kept at stamp `s`, clock `at`, still holds.
local oldest = math.huge -- the oldest of those read by the work under way
local least = math.huge -- the lowest stamp of those told it from before a move
local since = math.huge -- ns.Holding's
function ns.Fresh(s, at)
	local t = ns.Clock()
	if not (s == ns.Stamp() and t >= at and (at >= since or t - at < (patient > 0 and ns.PATIENCE or ns.MEMO_TTL))) then return false end
	if at < oldest then oldest = at end
	return true
end

-- `fn(...)` (no value) with what was worked out from the clock `from` on
-- still good while nothing moves: one piece of a job spread over frames,
-- which may last longer than ns.MEMO_TTL, and what it prepared would be
-- worked out again at its end. An error is recorded.
function ns.Holding(from, fn, ...)
	local was = since
	since = from
	ns.Safe(fn, ...)
	since = was
end

-- `fn(...)` (one value) and the clock it is good from: now, or, in a
-- tooltip, when the oldest kept result it was made of was worked out. Kept
-- from now, one result made of another made of a third could be three
-- times ns.PATIENCE old.
function ns.Dated(fn, ...)
	local t = ns.Clock()
	if patient == 0 then return fn(...), t end
	local before = oldest
	oldest = t
	local value = fn(...)
	local from = oldest
	oldest = math.min(before, from)
	return value, from
end

-- `fn(...)` with the kept results good for ns.PATIENCE seconds.
local function hurried(ok, ...)
	patient = patient - 1
	if patient == 0 then oldest, least = math.huge, math.huge end
	if not ok then error((...), 0) end
	return ...
end
function ns.Patiently(fn, ...)
	patient = patient + 1
	return hurried(pcall(fn, ...))
end

-- `fn()`, worked out once per stamp (and at most ns.MEMO_TTL seconds old)
-- and kept under `key`. The value is shared: whoever gets it reads it and
-- never changes it. `slow`: it takes long, and a tooltip does not wait for
-- it: the one kept is told while it is worked out again in the next frames
-- (ns.Renew, Home.lua), and the tooltip's next drawing has the new one. With
-- "still", only when nothing moved since (it just got old: how many to buy
-- is never told as it was before a purchase); with true, also one worked
-- out less than ns.LATE seconds ago: what rests on it is kept under its
-- stamp, not the one of now (good for nobody else), and ns.told counts it,
-- for who cannot say a thing that moved (Native.lua N.Verdict).
ns.LATE, ns.told = 60, 0
ns.stale = {} -- those told so and not worked out again yet: { [key] = fn }
local memos, renewing = {}, false
function ns.Memo(key, fn, slow)
	local m = memos[key]
	if m and ns.Fresh(m.stamp, m.at) then return m.value end
	if m and slow and patient > 0 and not renewing and ns.Renew and (m.stamp == ns.Stamp() or slow == true and math.abs(ns.Clock() - m.at) < ns.LATE) then
		renewing, ns.stale[key] = true, fn
		local ok, coming = pcall(ns.Renew)
		renewing = false
		if ok and coming then
			-- (Timers that run at once, as the tests', have it ready.)
			m = memos[key]
			if m.at < oldest then oldest = m.at end
			if m.stamp ~= ns.Stamp() then ns.told = ns.told + 1 end
			if m.stamp < least then least = m.stamp end
			return m.value
		end
	end
	local s, before = ns.Stamp(), least
	least = math.huge
	local value, from = ns.Dated(ns.Steady, fn)
	memos[key] = { stamp = math.min(s, least), at = from, value = value }
	least = patient > 0 and math.min(before, least) or math.huge
	return value
end

-- Whether what is kept under `key` is good as it is.
function ns.Kept(key)
	local m, t = memos[key], ns.Clock()
	return m ~= nil and m.stamp == ns.Stamp() and t >= m.at and t - m.at < ns.MEMO_TTL
end

for _, event in ipairs(STAMP_EVENTS) do ns.On(event, HELD_EVENTS[event] and ns.HeldMoved or ns.Moved) end

-- ------------------------------------------------------ an item's data
-- What the client does not know of an item yet (its name, what a merchant
-- pays for it) it asks the server for, and says when the answer came. The
-- texts that need it are worked out many times a second (a tooltip under
-- the mouse): asked for at each, an item the server never answers for
-- would be asked for without end, and each answer would have everything
-- worked out again. So: once an item, and again only after ASK_AGAIN
-- seconds, ASK_TRIES times in all.
local ASK_AGAIN, ASK_TRIES = 60, 3
local asked = {}
ns.itemRequests = 0

-- Asks for an item's data. Returns whether it asked now.
function ns.RequestItem(itemID)
	itemID = tonumber(itemID)
	if not (itemID and C_Item and C_Item.RequestLoadItemDataByID) then return false end
	local e, now = asked[itemID], ns.Clock()
	if e and (e.n >= ASK_TRIES or (now >= e.at and now - e.at < ASK_AGAIN)) then return false end
	if e then e.n, e.at = e.n + 1, now else asked[itemID] = { n = 1, at = now } end
	ns.itemRequests = ns.itemRequests + 1
	return (pcall(C_Item.RequestLoadItemDataByID, itemID))
end

-- The data came: what was worked out without it is worked out again. An
-- answer that there is none changes nothing.
for _, event in ipairs({ "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }) do
	ns.On(event, function(_, _, success) if success ~= false then ns.Moved() end end)
end

-- What the addon was doing when the game blocked one of its actions: the
-- game's windows open, its own errands, combat.
local function shown(f) return type(f) == "table" and type(f.IsShown) == "function" and f:IsShown() and true or false end
function ns.BlockedContext()
	local what = {}
	if InCombatLockdown and InCombatLockdown() then what[#what + 1] = "combat" end
	local windows = { auction = AuctionHouseFrame, merchant = MerchantFrame, bank = BankFrame, mail = MailFrame,
		profession = ProfessionsFrame or TradeSkillFrame, trade = TradeFrame }
	for name, f in pairs(windows) do
		if shown(f) then what[#what + 1] = name end
	end
	local E = ns.Errands
	if E and E.bankRunning then what[#what + 1] = "bank errand" end
	if E and E.mailRunning then what[#what + 1] = "mail errand" end
	if ns.Terminal and shown(ns.Terminal.frame) then what[#what + 1] = "terminal" end
	table.sort(what)
	return what
end
for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
	ns.On(event, function(_, addon, fn) ns.Safe(ns.Blocked, addon, fn, ns.BlockedContext()) end)
end

ns.On("ADDON_LOADED", function(_, name)
	if name ~= ns.name then return end
	ns.InitDB()
	ns.SetLanguage(ns.db.settings.lang)
	ns.KeepSpokenCatalogue()
	if ns.OnLoad then ns.OnLoad() end
end)

-- What the addon costs (Perf.lua): the session starts at login; the
-- memory is read every ten minutes out of combat; the figures are saved
-- for the app at logout, as /ac perf saves them.
if P then
	ns.On("PLAYER_LOGIN", function()
		P.loginAt = ns.Now()
		if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(600, function() ns.Safe(P.Sample) end) end
	end)
	ns.On("PLAYER_LOGOUT", function() P.Save() end)
end

-- The namespace stays private; Market.lua publishes a small read-only API
-- (AzerothCapitalAPI) for other addons.
