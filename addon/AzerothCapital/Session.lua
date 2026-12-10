-- Azeroth Capital — "Next step": a small panel that says what to do now in
-- the buy → craft → sell cycle of the app's plan, the gold this session
-- made and the next game event. It only reads: every action stays in the
-- game's windows and the addon's panels, one click of yours each.

local _, ns = ...
local S = {}
ns.Session = S

local GOLD = "|cffd9b866"
local ROWS = 8
local WIDTH = 270
-- Beyond this many hours the app's prices are called old.
local STALE_HOURS = 12

local function positive(v)
	return type(v) == "number" and v == v and v > 0 and v < 1e15
end

local function bagCount(itemID)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, false)) or 0
end

-- The gold at login, for the session's change.
function S.Start()
	S.startMoney = GetMoney and GetMoney() or nil
end

-- "+1g 20s", "-35s" (nil before the session started).
function S.SessionGold()
	if not (S.startMoney and GetMoney) then return nil end
	local delta = GetMoney() - S.startMoney
	if delta == 0 then return nil end
	return (delta > 0 and "+" or "-") .. ns.Money(math.abs(delta))
end

-- "1 materiale" / "3 materiali", "1 material" / "3 materials".
local function count(n, it1, itN, en1, enN)
	return n .. " " .. (n == 1 and ns.T(it1, en1) or ns.T(itN, enN))
end

local function step(list, label, text)
	list[#list + 1] = GOLD .. label .. "|r " .. text
end

-- What to do now, in the order of the cycle: buy at the auction house and
-- at the merchant, collect the mail, craft, post; then the next event.
-- Without the app: the same cycle on what the addon knows by itself, its
-- scans of the houses, the recipes the profession windows listed and the
-- bags.
local function stepsAlone(steps)
	local scan = ns.Scan and ns.Scan.ForHouse(ns.Scan.Market())
	if not scan or ns.Now() - (tonumber(scan.at) or 0) > 12 * 3600 then
		step(steps, ns.T("Prezzi:", "Prices:"), ns.T("apri la casa d'aste: la scansione parte da sola.", "open the auction house: the scan starts by itself."))
	end
	local H = ns.History
	local deals = H and H.Deals() or {}
	if #deals > 0 then
		local cost = 0
		for _, l in ipairs(deals) do cost = cost + (tonumber(l.cost) or 0) end
		step(steps, ns.T("Occasioni:", "Bargains:"), string.format(ns.T("%s sotto il solito prezzo, %s in tutto (pannello d'asta, scheda Compra).", "%s under their usual price, %s in all (auction panel, Buy tab)."),
			count(#deals, "oggetto", "oggetti", "item", "items"), ns.Money(cost)))
	end
	local carry = H and H.Carry() or {}
	if #carry > 0 then
		local gain = 0
		for _, l in ipairs(carry) do gain = gain + (tonumber(l.p) or 0) end
		step(steps, ns.T("Da portare:", "To carry:"), string.format(ns.T("%s da comprare qui e vendere a %s, +%s.", "%s to buy here and sell at %s, +%s."),
			count(#carry, "oggetto", "oggetti", "item", "items"), ns.Queue.HouseName(carry[1].to), ns.Money(gain)))
	end
	if HasNewMail and HasNewMail() then
		step(steps, ns.T("Posta:", "Mail:"), ns.T("ritira acquisti e oro alla cassetta (un clic: Ritira tutto).", "collect purchases and gold at a mailbox (one click: Collect all)."))
	end
	-- The recipe that pays most and the bags allow, a day's sales at most.
	for _, v in ipairs((ns.Terminal and ns.Terminal.Recipes and ns.Terminal.Recipes(20)) or {}) do
		if (v.craftable or 0) > 0 then
			local n = v.craftable
			local sold = v.out and select(3, ns.GetPrice(v.out))
			if sold then n = math.max(1, math.min(n, math.floor(sold))) end
			step(steps, ns.T("Crea:", "Craft:"), string.format(ns.T("%d× %s, +%s l'uno (finestra della professione).", "%d× %s, +%s each (profession window)."), n, ns.Plain(v.name or ""), ns.Money(v.profit)))
			break
		end
	end
	local posts = ns.Queue and ns.Queue.OwnPosts and ns.Queue.OwnPosts() or {}
	if #posts > 0 then
		step(steps, ns.T("Vendi:", "Sell:"), string.format(ns.T("%s dalle borse al prezzo di oggi (pannello d'asta, scheda Vendi).", "%s from your bags at today's price (auction panel, Sell tab)."), count(#posts, "oggetto", "oggetti", "item", "items")))
	end
	if #steps == 0 then
		step(steps, ns.T("Fatto:", "Done:"), ns.T("niente da fare ora. Apri una professione o la casa d'aste per altro.", "nothing to do now. Open a profession or the auction house for more."))
	end
	local soon = ns.NextEvent and ns.NextEvent()
	if soon then step(steps, ns.T("Evento:", "Event:"), soon) end
	if S.KeyHint then steps[#steps + 1] = "|cff9d9d9d" .. S.KeyHint() .. "|r" end
	return steps
end

function S.Steps()
	local steps = {}
	local d = ns.AppData()
	if not d then return stepsAlone(steps) end
	local other = ns.Queue and ns.Queue.OtherEconomy and ns.Queue.OtherEconomy()
	if other then
		step(steps, ns.T("Altro mercato:", "Other market:"), string.format(ns.T("le liste dell'app sono per %s.", "the app's lists are for %s."), other))
		return steps
	end
	local lists = ns.Lists()
	local bought = (ns.Queue and ns.Queue.Ledger and ns.Queue.Ledger().bought) or {}

	-- 1. Buy: auction lines still to buy and the most they cost; merchant
	-- reagents apart.
	local auction, cost, merchant = 0, 0, 0
	for _, l in ipairs(lists.shopping or {}) do
		local need = positive(l.n) and l.n - (bought[l.i] or 0) or 0
		if need > 0 then
			if l.vendor then
				merchant = merchant + 1
			elseif positive(l.max) then
				auction, cost = auction + 1, cost + need * l.max
			end
		end
	end
	if auction > 0 then
		local where = ns.Auctionator and ns.Auctionator.Present() and string.format(ns.T("lista Auctionator «%s»", "Auctionator list “%s”"), ns.Auctionator.SHOP[ns.T(1, 2)])
			or ns.T("casa d'aste, pannello Azeroth Capital", "auction house, Azeroth Capital panel")
		step(steps, ns.T("Compra:", "Buy:"), string.format(ns.T("%s, al massimo %s (%s).", "%s, at most %s (%s)."), count(auction, "materiale", "materiali", "material", "materials"), ns.Money(cost), where))
	end
	if merchant > 0 then
		step(steps, ns.T("Mercante:", "Merchant:"), string.format(ns.T("%s da un mercante (un clic dal pannello accanto).", "%s from a merchant (one click from the panel beside it)."), count(merchant, "reagente", "reagenti", "reagent", "reagents")))
	end

	-- 2. Mail: what the auction house sent.
	if HasNewMail and HasNewMail() then
		step(steps, ns.T("Posta:", "Mail:"), ns.T("ritira acquisti e oro alla cassetta (un clic: Ritira tutto).", "collect purchases and gold at a mailbox (one click: Collect all)."))
	end

	-- 3. Craft: what the bags allow now, the most profitable first.
	local craftNow, waiting, best = 0, 0, nil
	for _, line in ipairs(lists.crafts or {}) do
		local done = ns.CraftQueue and ns.CraftQueue.Done(line.spell) or 0
		local left = math.max(0, (tonumber(line.n) or 0) - done)
		if left > 0 then
			local can = math.min(left, ns.CraftQueue and ns.CraftQueue.Craftable(line.spell) or 0)
			if can > 0 then
				craftNow = craftNow + can
				local profit = tonumber(line.profit) or 0
				if not best or profit > best.profit then best = { name = ns.Plain(line.name or ""), n = can, profit = profit } end
			else
				waiting = waiting + left
			end
		end
	end
	if best then
		local more = craftNow - best.n
		step(steps, ns.T("Crea:", "Craft:"), string.format(ns.T("%d× %s%s (finestra della professione).", "%d× %s%s (profession window)."), best.n, best.name,
			more > 0 and string.format(ns.T(" e altri %d", " and %d more"), more) or ""))
	elseif waiting > 0 and auction == 0 and merchant == 0 then
		step(steps, ns.T("Crea:", "Craft:"), string.format(ns.T("%s in attesa dei reagenti: guarda in banca e nella posta.", "%s waiting for reagents: check the bank and the mail."), count(waiting, "craft", "craft", "craft", "crafts")))
	end

	-- Cooldown recipes ready again (transmutes, Mooncloth…): free value
	-- waiting, as the game itself does not remind.
	local c = ns.Char and ns.Char()
	local ready = {}
	for id, at in pairs(c and c.cooldowns or {}) do
		if type(at) == "number" and at <= ns.Now() then
			local sch = ns.db.schematics and ns.db.schematics[id]
			ready[#ready + 1] = ns.Plain((sch and sch.name) or ("#" .. tostring(id)))
		end
	end
	if #ready > 0 then
		table.sort(ready)
		step(steps, ns.T("Cooldown:", "Cooldown:"), string.format(ns.T("pronti %s.", "ready: %s."), table.concat(ready, ", ")))
	end

	-- 4. Sell: queued items the bags hold.
	local post = 0
	for _, l in ipairs(lists.posts or {}) do
		if bagCount(l.i) > 0 then post = post + 1 end
	end
	if post > 0 then
		local where = ns.AuctionUI and ns.AuctionUI.Enabled and not ns.AuctionUI.Enabled() and ns.T("/ac ah, scheda Vendi", "/ac ah, Sell tab") or ns.T("pannello d'asta, scheda Vendi", "auction panel, Sell tab")
		step(steps, ns.T("Vendi:", "Sell:"), string.format(ns.T("%s nelle borse, al prezzo dell'app (%s).", "%s in your bags, at the app's price (%s)."), count(post, "oggetto", "oggetti", "item", "items"), where))
	end

	if #steps == 0 then
		step(steps, ns.T("Fatto:", "Done:"), ns.T("niente da fare ora. Nuove liste dall'app al prossimo /reload.", "nothing to do now. New lists from the app at the next /reload."))
	end
	local soon = ns.NextEvent and ns.NextEvent()
	if soon then step(steps, ns.T("Evento:", "Event:"), soon) end
	if S.syncReady then
		steps[#steps + 1] = "|cff3fbf7f" .. ns.T("Dati nuovi pronti nell'app: /ac sync per caricarli.", "New data ready in the app: /ac sync to load it.") .. "|r"
	end
	local age = S.DataAgeHours()
	if age and age > STALE_HOURS then
		steps[#steps + 1] = string.format("|cffff9030" .. ns.T("Dati dell'app di %d ore fa: apri l'app (o il companion) e /reload.", "The app's data is %d hours old: open the app (or the companion) and /reload.") .. "|r", math.floor(age))
	end
	if S.KeyHint then steps[#steps + 1] = "|cff9d9d9d" .. S.KeyHint() .. "|r" end
	return steps
end

-- ---------------------------------------------------------- one key

-- Where the player stands, from the game's own window events. Several
-- windows can be open at once (the profession beside the auction house):
-- the last one opened that is still open counts.
S.at = nil
local opened = {}
local function settle()
	S.at = opened[#opened]
end
for place, events in pairs({
	auction = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" },
	craft = { "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" },
	mail = { "MAIL_SHOW", "MAIL_CLOSED" },
	merchant = { "MERCHANT_SHOW", "MERCHANT_CLOSED" },
	bank = { "BANKFRAME_OPENED", "BANKFRAME_CLOSED" },
}) do
	ns.On(events[1], function()
		for i = #opened, 1, -1 do if opened[i] == place then table.remove(opened, i) end end
		opened[#opened + 1] = place
		settle()
	end)
	ns.On(events[2], function()
		for i = #opened, 1, -1 do if opened[i] == place then table.remove(opened, i) end end
		settle()
	end)
end

-- The next planned batch the bags allow: the selected one, or else the
-- most profitable that can be made.
local function nextCraft(C)
	local entries = C.Entries()
	local chosen = entries[C.selected]
	if not chosen or math.min(chosen.n, chosen.craftable) <= 0 then
		for idx, e in ipairs(entries) do
			if math.min(e.n, e.craftable) > 0 then C.selected = idx break end
		end
	end
	return entries[C.selected]
end

-- Hours since the app wrote its prices and lists (nil without them).
function S.DataAgeHours()
	local d = ns.AppData()
	local at = d and tonumber(d.generated)
	if not at then return nil end
	return math.max(0, (ns.Now() - at) / 3600)
end
ns.On("AUCTION_HOUSE_CLOSED", function() S.staleOk = nil end)

-- One key (or /click AzerothCapitalNextButton) does the next step where
-- you are: at the auction house the queue's next action (search, buy a
-- whole line, confirm); at the profession window a whole planned batch;
-- at the mailbox, the merchant and the bank their errand. Every press is
-- one action of yours, as Blizzard's rules ask; nothing runs by itself.
function ns.NextAction()
	if InCombatLockdown and InCombatLockdown() then return "combat" end
	local at = S.at
	if at == "auction" then
		local UI, Q = ns.AuctionUI, ns.Queue
		-- Old prices: the first press of the visit warns, the next goes on.
		local age = S.DataAgeHours()
		if age and age > STALE_HOURS and not S.staleOk and Q.mode ~= "cancel" then
			S.staleOk = true
			ns.Alert(string.format(ns.T("Prezzi e liste dell'app di %d ore fa: i prezzi possono essere cambiati. Premi di nuovo per continuare.", "The app's prices and lists are %d hours old: prices may have moved. Press again to go on."), math.floor(age)))
			return "stale"
		end
		-- Another addon may hide the game's auction window and show its own:
		-- the panel then moves to the screen, so the key never acts unseen.
		if UI.frame and UI.frame:IsShown() and UI.frame.IsVisible and UI.frame:IsVisible() == false then
			UI.frame:SetParent(UIParent)
			UI.frame:Show()
		end
		if not (UI.frame and UI.frame:IsShown()) then
			-- With Auctionator the panel stays closed: the key opens it on
			-- the shopping list; the next press starts.
			UI.Build():Show()
			UI.SetMode("buy")
			return "opened"
		end
		-- The shopping list not searched yet: one press searches it all.
		local searched = false
		for _, e in ipairs(Q.entries) do if e.results then searched = true break end end
		if Q.mode == "buy" and not searched and not Q.scanAll and (#Q.entries > 1 or (#Q.entries == 1 and #Q.Products() > 0)) then
			local did = Q.CheckAll()
			UI.Refresh()
			return did and "scan" or "idle"
		end
		local did = Q.Primary()
		UI.Refresh()
		return did and "auction" or "idle"
	elseif at == "craft" then
		local C = ns.CraftQueue
		if C.pending then return "busy" end
		local e = nextCraft(C)
		local did = e and C.CraftSelected()
		if C.Refresh then C.Refresh() end
		return did and "craft" or "idle"
	elseif at == "mail" and ns.Errands then
		if not ns.Errands.mailRunning then ns.Errands.ToggleCollect() end
		return "mail"
	elseif at == "merchant" and ns.Errands and #ns.Errands.VendorList() > 0 then
		ns.Errands.BuyNext()
		if ns.Errands.RefreshMerchant then ns.Errands.RefreshMerchant() end
		return "merchant"
	elseif at == "bank" and ns.Errands and not ns.Errands.bankRunning and ns.Errands.BankNeeds and #ns.Errands.BankNeeds() > 0 then
		ns.Errands.ToggleBank()
		return "bank"
	end
	S.Show()
	return "idle"
end

-- Key bindings (Options → Keybindings → AddOns) and macros.
BINDING_HEADER_AZEROTHCAPITAL = "Azeroth Capital"
BINDING_NAME_AZEROTHCAPITAL_NEXT = ns.T("Prossimo passo (asta, craft, posta, mercante, banca)", "Next step (auction, craft, mail, merchant, bank)")
function AzerothCapital_Next()
	ns.Safe(ns.NextAction)
	ns.Safe(S.Refresh)
end
local nextButton = CreateFrame("Button", "AzerothCapitalNextButton", UIParent)
-- A macro bound to a key may click on key down or key up: both are
-- listened to. A binding that sends both (SetBindingClick) would make one
-- press two steps: a second click within a moment of the first is the same
-- press, and does nothing.
nextButton:RegisterForClicks("AnyUp", "AnyDown")
local lastClick = -1
nextButton:SetScript("OnClick", function()
	local now = (GetTime and GetTime()) or 0
	if now - lastClick < 0.3 then return end
	lastClick = now
	AzerothCapital_Next()
end)
nextButton:Hide()

-- "the F key", or how to set one.
function S.KeyHint()
	local key = GetBindingKey and GetBindingKey("AZEROTHCAPITAL_NEXT")
	if key then
		return string.format(ns.T("Tasto %s: fa il prossimo passo (asta, craft, posta).", "Key %s: does the next step (auction, craft, mail)."), (GetBindingText and GetBindingText(key)) or key)
	end
	return ns.T("Un tasto per tutto: Opzioni → Tasti → AddOn → Azeroth Capital.", "One key for it all: Options → Keybindings → AddOns → Azeroth Capital.")
end

-- ------------------------------------------------------------------ panel

local function savePosition(f)
	local point, _, relative, x, y = f:GetPoint()
	if point then ns.db.settings.hudPos = { point, relative, x, y } end
end

local function build()
	local f = CreateFrame("Frame", "AzerothCapitalNextStep", UIParent, "BasicFrameTemplateWithInset")
	f:SetSize(WIDTH, 60)
	f:SetFrameStrata("MEDIUM")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.Safe(savePosition, self)
	end)
	local pos = ns.db.settings.hudPos
	if type(pos) == "table" and type(pos[1]) == "string" then
		f:SetPoint(pos[1], UIParent, pos[2] or pos[1], tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
	else
		f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -24, -250)
	end
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.title:SetPoint("TOP", f, "TOP", 0, -5)
	f.lines = {}
	for r = 1, ROWS do
		local l = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		l:SetWidth(WIDTH - 24)
		l:SetJustifyH("LEFT")
		f.lines[r] = l
	end
	-- Closing it is remembered; /ac hud shows it again.
	if type(f.CloseButton) == "table" and f.CloseButton.HookScript then
		f.CloseButton:HookScript("OnClick", function() ns.db.settings.hud = false end)
	end
	f:Hide()
	return f
end

function S.Refresh()
	local f = S.frame
	if not (f and f:IsShown()) then return end
	local gold = S.SessionGold()
	f.title:SetText(ns.T("Prossimo passo", "Next step") .. (gold and ("  ·  " .. gold) or ""))
	local steps = S.Steps()
	local y = -30
	for r = 1, ROWS do
		local l = f.lines[r]
		if steps[r] then
			l:ClearAllPoints()
			l:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y)
			l:SetText(steps[r])
			l:Show()
			y = y - ((l.GetStringHeight and l:GetStringHeight()) or 12) - 5
		else
			l:SetText("")
			l:Hide()
		end
	end
	f:SetHeight(-y + 8)
end

function S.Show()
	S.frame = S.frame or build()
	S.frame:Show()
	S.Refresh()
end

-- /ac hud: shows or hides the panel, remembered.
function S.Toggle()
	local on = not (S.frame and S.frame:IsShown())
	ns.db.settings.hud = on
	if on then S.Show() elseif S.frame then S.frame:Hide() end
	return on
end

local function refreshSoon()
	if ns.Debounce then ns.Debounce("session", 0.5, S.Refresh) else S.Refresh() end
end

ns.On("PLAYER_LOGIN", function()
	S.Start()
	if ns.db.settings.hud ~= false then
		if C_Timer and C_Timer.After then C_Timer.After(7, function() ns.Safe(S.Show) end) else S.Show() end
	end
	-- The countdown and the session's gold move on their own.
	if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(30, function() ns.Safe(S.Refresh) end) end
end)
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "UPDATE_PENDING_MAIL", "MAIL_CLOSED", "AUCTION_HOUSE_CLOSED", "MERCHANT_CLOSED", "TRADE_SKILL_ITEM_CRAFTED_RESULT" }) do
	ns.On(event, refreshSoon)
end

-- ------------------------------------------------------------------- sync

-- The game hands its data to the app only when it saves (a reload, a
-- logout), and reads the app's only when it loads: there is no live link,
-- for any addon. Sync makes it two clicks: the first saves and reloads;
-- the app imports the save and writes the new lists in a few seconds; the
-- second loads them. The addon says when the second is worth it.
local SYNC_WAIT = 15

function S.SyncPending()
	local sync = ns.db and ns.db.sync
	return type(sync) == "table" and ns.Now() - (tonumber(sync.at) or 0) < 600
end

function ns.Sync()
	if InCombatLockdown and InCombatLockdown() then
		ns.Print(ns.T("Non in combattimento.", "Not in combat."))
		return false
	end
	if not ReloadUI then return false end
	ns.db.sync = { at = ns.Now() }
	ReloadUI()
	return true
end

ns.On("PLAYER_LOGIN", function()
	S.syncReady = nil
	if not S.SyncPending() then
		if ns.db then ns.db.sync = nil end
		return
	end
	local d = ns.AppData()
	if d and (tonumber(d.generated) or 0) >= (tonumber(ns.db.sync.at) or 0) then
		-- The app's data is newer than the save that asked for it: loaded.
		ns.db.sync = nil
		ns.Print(ns.T("Dati dell'app aggiornati.", "The app's data is up to date."))
		return
	end
	local ready = function()
		if not S.SyncPending() then return end
		S.syncReady = true
		ns.Print(ns.T("L'app ha avuto il tempo di preparare i dati nuovi: premi Sincronizza (o /ac sync) per caricarli.", "The app has had time to prepare the new data: press Sync (or /ac sync) to load it."))
		S.Refresh()
		if ns.Terminal and ns.Terminal.Refresh then ns.Terminal.Refresh() end
	end
	if C_Timer and C_Timer.After then C_Timer.After(SYNC_WAIT, function() ns.Safe(ready) end) else ready() end
end)

-- --------------------------------------------------------- time played
-- How long the character plays each day, how long with the auction house,
-- the mailbox and a profession window open, how many auctions, purchases,
-- crafts and cancellations, and in which hours (UTC) it was in game: the
-- app learns from it how often the player comes back to list again (the
-- length of auctions depends on it) and, later, what the minutes are
-- worth. One string a day, 35 days:
--   play[day] = "seconds:auction:mail:craft:posts:buys:crafts:cancels:hours"
local P = {}
ns.Play = P
P.DAYS = 35
P.GAP = 600 -- a pause longer than this between two events is not play
local FIELDS = { "seconds", "auction", "mail", "craft", "posts", "buys", "crafts", "cancels", "hours" }

local function today() return math.floor(ns.Now() / 86400) end

function P.Day(c, day)
	c = c or ns.Char()
	if not c then return nil end
	if type(c.play) ~= "table" then c.play = {} end
	local s = c.play[day or today()]
	local out = {}
	local i = 0
	for f in ((type(s) == "string" and s or "") .. ":"):gmatch("([^:]*):") do
		i = i + 1
		if FIELDS[i] then out[FIELDS[i]] = tonumber(f) or 0 end
	end
	for _, k in ipairs(FIELDS) do out[k] = out[k] or 0 end
	return out
end

local function save(c, day, d)
	local parts = {}
	for i, k in ipairs(FIELDS) do parts[i] = string.format("%d", math.floor(d[k] or 0)) end
	c.play[day] = table.concat(parts, ":")
	local oldest = day - P.DAYS + 1
	for k in pairs(c.play) do
		if type(k) ~= "number" or k < oldest then c.play[k] = nil end
	end
end

-- Something happened in game: the time since the last event counts as
-- play (a long pause does not), the hour is marked.
P.last = nil
function P.Tick()
	local c = ns.Char()
	if not c then return end
	local now, day = ns.Now(), today()
	local d = P.Day(c, day)
	if P.last and now > P.last then d.seconds = math.min(86400, d.seconds + math.min(now - P.last, P.GAP)) end
	P.last = now
	local hour = math.floor(now / 3600) % 24
	local bit = 2 ^ hour
	if math.floor(d.hours / bit) % 2 == 0 then d.hours = d.hours + bit end
	save(c, day, d)
end

function P.Count(what, n)
	local c = ns.Char()
	if not c then return end
	P.Tick()
	local day = today()
	local d = P.Day(c, day)
	d[what] = (d[what] or 0) + (n or 1)
	save(c, day, d)
end

-- Seconds a window stayed open: added when it closes.
P.opened = {}
local function opened(place) P.opened[place] = ns.Now() P.Tick() end
local function closed(place)
	local at = P.opened[place]
	P.opened[place] = nil
	if at then P.Count(place, math.min(ns.Now() - at, 4 * 3600)) end
end
for place, events in pairs({ auction = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }, mail = { "MAIL_SHOW", "MAIL_CLOSED" }, craft = { "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" } }) do
	ns.On(events[1], function() ns.Safe(opened, place) end)
	ns.On(events[2], function() ns.Safe(closed, place) end)
end
ns.On("PLAYER_LOGIN", function() P.last = ns.Now() ns.Safe(P.Tick) end)
ns.On("PLAYER_MONEY", function() ns.Safe(P.Tick) end)
ns.On("BAG_UPDATE_DELAYED", function() ns.Safe(P.Tick) end)
ns.On("PLAYER_LOGOUT", function()
	for place in pairs(P.opened) do ns.Safe(closed, place) end
	ns.Safe(P.Tick)
end)

-- The hours in game (one bit an hour) of the days the character came to the
-- auction house, for the hours it lists at (Guard's G.MeasuredHours).
function P.DayMasks(c)
	c = c or ns.Char()
	if not (c and type(c.play) == "table") then return nil end
	local out = {}
	for day in pairs(c.play) do
		local d = P.Day(c, day)
		if d.auction > 0 or d.posts > 0 then out[#out + 1] = d.hours end
	end
	return out
end

-- Times a day the character came to the auction house, over the days it
-- did (runs of hours in game), once seven such days are known.
function P.SessionsPerDay(c)
	c = c or ns.Char()
	if not (c and type(c.play) == "table") then return nil end
	local counts = {}
	for day in pairs(c.play) do
		local d = P.Day(c, day)
		if d.auction > 0 or d.posts > 0 then
			local n, inside = 0, false
			for h = 0, 23 do
				local on = math.floor(d.hours / 2 ^ h) % 2 == 1
				if on and not inside then n = n + 1 end
				inside = on
			end
			if n > 1 and d.hours % 2 == 1 and math.floor(d.hours / 2 ^ 23) % 2 == 1 then n = n - 1 end
			counts[#counts + 1] = math.max(1, n)
		end
	end
	if #counts < 7 then return nil end
	table.sort(counts)
	return math.max(1, math.min(3, counts[math.floor(#counts / 2) + 1]))
end
