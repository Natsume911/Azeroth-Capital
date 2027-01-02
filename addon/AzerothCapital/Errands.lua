-- Azeroth Capital — errands around the plan, done when the game's window
-- opens: the mailbox collects the auction house's mail, the bank hands over
-- what the plan still needs and what is to be sold now, and (only when the
-- player turned it on, since it spends gold) a merchant sells the plan's
-- reagents. Each has an option and a small panel beside the game's window
-- that shows when something is left for the player (the mail's: only then,
-- never while a run simply works); its button does the same by hand.
--
-- Taking mail, moving bank items and buying from a merchant are allowed
-- outside a click, but this client has not been checked yet: every call is
-- guarded, an errand that errors or does nothing stops and leaves its
-- button, and what happened the first time it ran is kept for the
-- self-test (db.auto).

local _, ns = ...
local E = {}
ns.Errands = E

local STEP = 0.35 -- seconds between two mail, bank or merchant moves
local MAX_STEPS = 200
-- A move the bags do not show yet is looked at again this many times (a
-- step apart: about two seconds) before the run says it did nothing: the
-- game may update the bags late.
local SETTLE = 6

local function bagCount(itemID)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, false)) or 0
end

local function freeSlots()
	local free = 0
	if C_Container and C_Container.GetContainerNumFreeSlots then
		for _, bag in ipairs(ns.BagIDs and ns.BagIDs() or { 0, 1, 2, 3, 4 }) do
			free = free + (C_Container.GetContainerNumFreeSlots(bag) or 0)
		end
	end
	return free
end

local function later(f)
	if C_Timer and C_Timer.After then C_Timer.After(STEP, function() ns.Safe(f) end) else f() end
end

-- ------------------------------------------------------- automatic runs

-- The option of each errand: mail and bank on unless turned off. The
-- merchant never buys by itself: every purchase is the player's click (a
-- setting saved by an older version that turned it on is ignored).
function E.Auto(kind)
	local s = ns.db and ns.db.settings
	if not s then return false end
	if kind == "merchant" then return false end
	if kind == "mail" then return s.autoMail ~= false end
	return s.autoBank ~= false
end

-- What an automatic run did on this client: the first time, the last, and
-- how many in a row did nothing (`bad`). An action the game refused turns
-- the automatic run off (`off`) at once; a run that errored or did nothing
-- only when E.BAD of them come one after the other (a slow server, a letter
-- already empty: one alone says nothing of the client). The button stays,
-- and turning the option off and on again tries anew.
E.BAD = 3
function E.Note(kind, ok, why)
	local db = ns.db
	if not db then return end
	db.auto = type(db.auto) == "table" and db.auto or {}
	local r = type(db.auto[kind]) == "table" and db.auto[kind] or {}
	local entry = { at = ns.Now(), ok = ok and true or false, x = why and tostring(why):sub(1, 120) or nil }
	r.first = r.first or entry
	r.last = entry
	r.n = (tonumber(r.n) or 0) + 1
	local was = r.off
	r.bad = not ok and (tonumber(r.bad) or 0) + 1 or nil
	r.off = not ok and (why == "blocked" or r.bad >= E.BAD) or nil
	db.auto[kind] = r
	-- Turned off now: said once in the news, never silently.
	if r.off and not was and ns.Notify then
		local what = kind == "mail" and ns.T("Il ritiro della posta", "Collecting the mail") or ns.T("Il prelievo dalla banca", "Taking from the bank")
		ns.Notify("info", string.format(ns.T("%s non si fa più da solo: non ha funzionato (%s). Resta il pulsante; per riprovare in automatico spegni e riaccendi l'opzione.",
			"%s no longer runs by itself: it did not work (%s). The button stays; to try it by itself again turn its option off and on."), what, tostring(why or "?")),
			{ key = "errand-off:" .. kind, action = "options" })
	end
end

-- A blocked action while an errand was at work (Core.lua ns.Blocked,
-- `open`: the state the game's refusal came in): the errand stops and runs
-- by itself no more. Returns what it turned off, as words.
function E.OnBlocked(open)
	local off = {}
	open = type(open) == "table" and open or {}
	if E.bankRunning or open["bank errand"] then
		E.bankRunning = false
		E.Note("bank", false, "blocked")
		off[#off + 1] = ns.T("il prelievo dalla banca", "taking from the bank")
	end
	if E.mailRunning or open["mail errand"] then
		E.mailRunning = false
		E.Note("mail", false, "blocked")
		off[#off + 1] = ns.T("il ritiro della posta", "collecting the mail")
	end
	return off
end

-- Whether the errand runs by itself on this visit.
function E.AutoOn(kind)
	if not E.Auto(kind) then return false end
	local r = ns.db and type(ns.db.auto) == "table" and ns.db.auto[kind]
	if type(r) ~= "table" then return true end
	-- (Up to 0.29 one run that did nothing was enough: on again.)
	if r.off and r.bad == nil and type(r.last) == "table" and r.last.x ~= "blocked" then r.off, r.bad = nil, 1 end
	return not r.off
end

-- For the self-test: one sentence per errand that ran by itself.
function E.Status()
	local out = {}
	for _, kind in ipairs({ "mail", "bank" }) do
		local r = ns.db and type(ns.db.auto) == "table" and ns.db.auto[kind]
		if type(r) == "table" and type(r.first) == "table" then
			local first = r.first.ok and "worked the first time" or ("failed the first time (" .. tostring(r.first.x or "?") .. ")")
			local last = r.last and (r.last.ok and "last run ok" or ("last run failed (" .. tostring(r.last.x or "?") .. ")")) or ""
			out[#out + 1] = string.format("%s on open: %s, %d runs, %s%s", kind, first, tonumber(r.n) or 0, last, not E.AutoOn(kind) and r.off and "; now by its button only" or "")
		end
	end
	return out
end

-- A small panel beside the game's window (or on the left of the screen
-- when another addon replaces that window): a title, a few lines, one
-- button. `key`: the name its place is kept under, when the station has
-- another panel of its own.
local function panel(name, title, onClick, station, key)
	local Th = ns.Theme
	local f = Th.Window(name, 260, 190, "HIGH", title)
	-- Dragged, it stays where it is put; it closes with its game window.
	ns.Windows.Attach(f, key or station, station, function(frame, host)
		if host then frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 2, 0) else frame:SetPoint("LEFT", UIParent, "LEFT", 20, 60) end
	end)
	f:Hide()
	f.lines = {}
	for r = 1, 6 do
		local l = Th.Text(f, "body", 232, "LEFT")
		l:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -34 - (r - 1) * 16)
		f.lines[r] = l
	end
	f.status = Th.Text(f, "muted", nil, "LEFT")
	f.status:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 46)
	f.status:SetWidth(232)
	f.button = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"), "primary")
	f.button:SetSize(232, 26)
	f.button:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
	f.button:SetScript("OnClick", function() ns.Safe(onClick) end)
	return f
end

local function setLines(f, lines)
	for r = 1, #f.lines do
		local text = lines[r]
		f.lines[r]:SetText(text or "")
		ns.Theme.Ink(f.lines[r], r == 1 and text and "accent" or "ink")
	end
end

-- Shows or hides a panel at its station (`key`: as above).
local function showPanel(f, key, on)
	if not f then return end
	if on and not f:IsShown() then
		ns.Windows.Place(key)
		f:Show()
	elseif not on and f:IsShown() then
		f:Hide()
	end
end
E.Panel, E.SetLines, E.ShowPanel = panel, setLines, showPanel

-- ------------------------------------------------------------- merchant

-- What the clicks bought: { [item] = { n, had (units in the bags before),
-- at (the last click), paid (the gold left once all of it is paid), entries
-- (their lines of the purchases' log) } }, until the bags show it or
-- E.ARRIVES seconds pass (E.Settle). A click made before the last one's
-- goods are in the bags adds to them.
local coming = {}
E.ARRIVES = 3
local function count(id) return tonumber(C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id)) or 0 end
local function arrived(id, c) return math.max(0, math.min(c.n, count(id) - c.had)) end
local function onItsWay(id)
	local c = coming[id]
	if not c or ns.Clock() - c.at >= E.ARRIVES then return 0 end
	return c.n - arrived(id, c)
end
local function arriving()
	for id in pairs(coming) do if onItsWay(id) > 0 then return true end end
	return false
end

-- The merchant reagents this merchant sells, still to buy: the plan's,
-- only for the crafts whose whole set the gold and the auction house can
-- complete (Sets.lua), each with the craft it is for; then those of the
-- paths' next steps (Leveling.lua L.MerchantLines). Those of no craft count
-- what was bought by the purchases' log; the others by the bags, so what a
-- click just bought is taken off them until it is there (a second click
-- right after the first).
function E.VendorList()
	if not (GetMerchantNumItems and C_MerchantFrame and C_MerchantFrame.GetItemInfo) then return {} end
	local sold = {}
	for index = 1, (GetMerchantNumItems() or 0) do
		local id = GetMerchantItemID and GetMerchantItemID(index)
		local info = C_MerchantFrame.GetItemInfo(index)
		if id and info and (info.price or 0) > 0 and not info.hasExtendedCost and info.numAvailable ~= 0 then
			local left = tonumber(info.numAvailable) or -1
			sold[id] = { index = index, price = info.price, stack = math.max(1, info.stackCount or 1), left = left > 0 and left or nil }
		end
	end
	local out = {}
	local sets = ns.Sets and ns.Sets.Compute()
	for _, l in ipairs(sets and ns.Sets.All(sets) or {}) do
		local s = l.vendor and sold[l.i]
		-- (A craft's set counts the bags, what is not of one the record.)
		local need = l.need - (l.set and onItsWay(l.i) or 0)
		if s and need > 0 then
			out[#out + 1] = { i = l.i, name = l.name, need = need, index = s.index, price = s.price, stack = s.stack, left = s.left, line = l }
		end
	end
	for _, l in ipairs(ns.Leveling and ns.Leveling.MerchantLines and ns.Leveling.MerchantLines() or {}) do
		local s, need = sold[l.i], l.n - onItsWay(l.i)
		if s and need > 0 then out[#out + 1] = { i = l.i, name = ns.Plain(l.name or ""), need = need, index = s.index, price = s.price, stack = s.stack, left = s.left, level = true } end
	end
	-- The recipes the player follows (Follow.lua): one line an item, for the
	-- larger of the two asks.
	for _, l in ipairs(ns.Follow and ns.Follow.VendorLines() or {}) do
		local s, need, same = sold[l.i], l.n - onItsWay(l.i), nil
		for _, e in ipairs(out) do if e.i == l.i then same = e end end
		if same then
			same.need = math.max(same.need, need)
		elseif s and need > 0 then
			out[#out + 1] = { i = l.i, name = ns.Plain(l.name or ""), need = need, index = s.index, price = s.price, stack = s.stack, left = s.left, follow = true }
		end
	end
	return out
end

-- Whether the merchant whose window is open sells an item.
function E.Here(item)
	for index = 1, (item and GetMerchantItemID and GetMerchantNumItems and GetMerchantNumItems() or 0) do
		if GetMerchantItemID(index) == item then return true end
	end
	return false
end

E.merchantStatus = ""

-- How many units the next click buys of `e`, what they cost and how many a
-- single purchase takes: the whole line, in whole bundles where the
-- merchant sells by the bundle (its price is a bundle's), within the gold,
-- what the merchant has left and the free slots (a purchase fills at most
-- one: the merchant's own limit is a stack), at most E.CALLS purchases.
E.CALLS = 6
-- (`money`, `slots`: what the lines before it leave, when several are bought.)
local function batch(e, money, slots)
	money, slots = money or (GetMoney() or 0), slots or math.max(1, freeSlots())
	local most = tonumber(GetMerchantItemMaxStack and GetMerchantItemMaxStack(e.index)) or 20
	local per = math.max(1, math.floor(most / e.stack))
	local n = math.min(math.ceil(e.need / e.stack), per * math.min(E.CALLS, slots), math.floor(money / math.max(1, e.price)))
	if e.left then n = math.min(n, e.left) end
	return n * e.stack, n * e.price, per * e.stack
end

-- What one click buys: every line this merchant sells, each as `batch` has
-- it, in order, with the gold and the slots the ones before it leave (after
-- the first, the gold over the reserve: Sets.lua), at most E.ALL purchases
-- in all: { { e, qty, cost, per } }, and the whole cost.
E.ALL = 18
local function trolley(list)
	local out, total, money, slots, calls = {}, 0, GetMoney() or 0, freeSlots(), E.ALL
	local spend = ns.Sets and ns.Sets.Budget and ns.Sets.Budget() or money
	for k, e in ipairs(list) do
		if slots <= 0 or calls <= 0 then break end
		local qty, cost, per = batch(e, k == 1 and money or math.max(0, math.min(money, spend - total)), math.min(slots, calls))
		if qty > 0 and cost <= money then
			local n = math.ceil(qty / per)
			out[#out + 1] = { e = e, qty = qty, cost = cost, per = per }
			total, money, slots, calls = total + cost, money - cost, slots - n, calls - n
		end
	end
	return out, total
end

-- What came of the clicks E.ARRIVES seconds old: a purchase the merchant
-- did not make, or made in part, is not a cost. Both the bags and the gold
-- must say so: goods used at once, or a slow connection, are bought.
function E.Settle()
	for id, c in pairs(coming) do
		if ns.Clock() - c.at >= E.ARRIVES then
			coming[id] = nil
			local got = arrived(id, c)
			if got < c.n and #c.entries > 0 and (GetMoney() or 0) > c.paid then
				local log = ns.Queue.Log().log
				local short = c.n - got
				for j = #c.entries, 1, -1 do
					local e = c.entries[j]
					local lost = math.min(short, e.n)
					short = short - lost
					if lost > 0 and lost < e.n then
						e.s = math.floor(e.s * (e.n - lost) / e.n + 0.5)
						e.n = e.n - lost
					elseif lost > 0 then
						for k = #log, 1, -1 do
							if log[k] == e then table.remove(log, k) break end
						end
					end
				end
				ns.Touch()
				E.merchantStatus = string.format(ns.T("Ne sono arrivati %d su %d.", "%d of %d arrived."), got, c.n)
			end
			if E.RefreshMerchant then E.RefreshMerchant() end
		end
	end
end

-- `qty` units of an item just asked of the merchant for `cost`: in the
-- purchases' record (AuctionQueue.lua Q.Record), and followed until the
-- bags have them (E.Settle). `had`, `paid`: as in `coming`. A second click
-- before that adds to the line of the first.
local function bought(id, qty, cost, had, paid)
	local c = coming[id]
	if c then
		c.n, c.paid, c.at = c.n + qty, math.min(c.paid - cost, paid), ns.Clock()
	else
		c = { n = qty, had = had, paid = paid, at = ns.Clock(), entries = {} }
		coming[id] = c
	end
	local last = c.entries[#c.entries]
	if last then
		last.n, last.s = last.n + qty, last.s + cost
		ns.Touch()
	else
		ns.Queue.Record(id, qty, cost, true)
		local log = ns.Queue.Log().log
		c.entries[1] = log[#log]
	end
	if C_Timer and C_Timer.After then C_Timer.After(E.ARRIVES + 0.1, function() ns.Safe(E.Settle) end) end
	return c
end

-- What the player buys in the merchant's own window, when it is something
-- the guide asked for (goods to resell, Resale.lua; a craft's reagents,
-- E.VendorList): recorded with what it costs, as the button's purchases
-- are, so the guide counts it done and the sale knows what it was paid.
-- Nothing else is (food, arrows, a tabard): the record holds what is made
-- or sold again. `pressed`: the moment of the button's own calls, already
-- recorded.
local pressed
function E.BoughtHere(index, qty)
	if pressed == ns.Clock() or not (ns.db and ns.Queue) then return end
	local id = GetMerchantItemID and GetMerchantItemID(index)
	local info = id and C_MerchantFrame and C_MerchantFrame.GetItemInfo and C_MerchantFrame.GetItemInfo(index)
	local price = type(info) == "table" and tonumber(info.price) or 0
	if price <= 0 or info.hasExtendedCost or info.numAvailable == 0 then return end
	-- (The price is a bundle's; without a number, one bundle.)
	local bundle = math.max(1, tonumber(info.stackCount) or 1)
	qty = tonumber(qty) or bundle
	local cost = price * math.ceil(qty / bundle)
	local reagent = false
	for _, e in ipairs(E.VendorList()) do reagent = reagent or e.i == id end
	if qty <= 0 or not (reagent or (ns.Resale and ns.Resale.Asks and ns.Resale.Asks(id, index))) then return end
	E.Settle()
	-- (Bought to resell: `rs`, Resale.lua.)
	bought(id, qty, cost, count(id), (GetMoney() or 0) - cost).entries[1].rs = not reagent or nil
end
if type(BuyMerchantItem) == "function" and hooksecurefunc then
	ns.HookGame("BuyMerchantItem", function(index, qty) ns.Safe(E.BoughtHere, index, qty) end)
end

-- Every line bought, with the one click the button names.
function E.BuyNext()
	local e = E.VendorList()[1]
	if not e then return false end
	ns.Trail.Add("buys from the merchant")
	if freeSlots() == 0 then
		E.merchantStatus = ns.T("Borse piene.", "Bags full.")
		return false
	end
	E.Settle()
	local goods, total = trolley(E.VendorList())
	if #goods == 0 then
		E.merchantStatus = ns.T("Oro insufficiente.", "Not enough gold.")
		return false
	end
	-- (The gold left once all of it is paid: E.Settle reads it for each.)
	local paid = (GetMoney() or 0) - total
	local said = {}
	pressed = ns.Clock()
	for _, x in ipairs(goods) do
		local had, left = count(x.e.i), x.qty
		while left > 0 do
			local n = math.min(left, x.per)
			BuyMerchantItem(x.e.index, n)
			left = left - n
		end
		bought(x.e.i, x.qty, x.cost, had, paid)
		said[#said + 1] = string.format("%d × %s", x.qty, x.e.name)
	end
	E.merchantStatus = string.format(ns.T("Comprati: %s.", "Bought: %s."), table.concat(said, ", "))
	return true
end

local function refreshMerchant()
	local f = E.merchantFrame
	if not f then return end
	local list = E.VendorList()
	-- The panel shows while at a merchant who sells the plan's reagents.
	if E.atMerchant and #list > 0 then showPanel(f, "merchant", true) end
	if not f:IsShown() then return end
	local lines = {}
	for k = 1, math.min(#list, #f.lines) do
		-- The craft each is for.
		local line = list[k].line
		lines[k] = string.format("%s ×%d", list[k].name, list[k].need) .. ((line and line.set and ns.Sets) and (" · " .. ns.Sets.For(line)) or list[k].level and (" · " .. ns.T("per salire", "to level")) or "")
	end
	-- Everything bought: the button is the step after (Session.lua S.Onward).
	local e = list[1]
	local coming = not e and arriving()
	local after = not e and not coming and ns.Session and ns.Session.Onward() or nil
	E.merchantAfter = after and after.button.kind ~= "none" and after or nil
	if after then lines[1] = string.format(ns.T("Adesso: %s", "Now: %s"), after.title) end
	setLines(f, lines)
	f.status:SetText(E.merchantStatus)
	if e then
		local goods, total = trolley(list)
		local one = #goods == 1 and goods[1] or nil
		f.button:SetText(#goods > 1 and string.format(ns.T("Compra tutto (%s)", "Buy it all (%s)"), ns.Money(total))
			or string.format(ns.T("Compra %d × %s (%s)", "Buy %d × %s (%s)"), one and one.qty or 0, one and one.e.name or e.name, ns.Money(total)))
		if #goods > 0 then f.button:Enable() else f.button:Disable() end
	elseif E.merchantAfter then
		f.button:SetText(after.button.label)
		f.button:Enable()
	elseif coming then
		f.button:SetText(ns.T("Fatto", "Done"))
		f.button:Disable()
	else
		f.button:SetText(ns.T("Chiudi", "Close"))
		f.button:Enable()
	end
end
E.RefreshMerchant = refreshMerchant

-- The panel's button: buys; with everything bought, the step after.
function E.MerchantPress()
	if E.VendorList()[1] then
		E.BuyNext()
		return refreshMerchant()
	end
	local after = E.merchantAfter
	E.merchantFrame:Hide()
	if after then ns.Session.Take(after) end
end

ns.On("MERCHANT_SHOW", function()
	E.atMerchant = true
	E.merchantStatus = ""
	if #E.VendorList() == 0 then return end
	E.merchantFrame = E.merchantFrame or panel("AzerothCapitalMerchantPanel", ns.T("Da comprare qui", "To buy here"), E.MerchantPress, "merchant")
	refreshMerchant()
end)
ns.On("MERCHANT_CLOSED", function()
	E.atMerchant = false
	if E.merchantFrame then E.merchantFrame:Hide() end
end)

-- ----------------------------------------------------------------- mail

-- Letters that could not be taken (a unique item already owned…), by
-- header, so the collection moves on instead of retrying them: { [header]
-- = tries that took nothing }. `last`: the last try's header, and what the
-- mailbox held before it. (Ten auctions of the same item sold in the same
-- hour leave ten letters of one header.)
local stuck, last = {}, nil

local function letterKey(i)
	local _, _, sender, subject, money, _, daysLeft, itemCount = GetInboxHeaderInfo(i)
	return table.concat({ tostring(sender), tostring(subject), tostring(money), tostring(itemCount), tostring(math.floor((daysLeft or 0) * 24)) }, "|")
end

-- A letter from a player (it can be answered) or with cash on delivery:
-- never touched.
local function personal(i)
	local _, _, _, _, _, cod, _, _, _, _, _, canReply = GetInboxHeaderInfo(i)
	return (cod or 0) > 0 or canReply and true or false
end

-- The auction house's mail (and the game's own letters): sales,
-- purchases, expired and cancelled auctions, with gold or goods in it.
local function auctionMail(i)
	if personal(i) then return false end
	local _, _, _, _, money, _, _, itemCount = GetInboxHeaderInfo(i)
	return (money or 0) > 0 or (itemCount or 0) > 0
end

local function collectable(i)
	return auctionMail(i) and (stuck[letterKey(i)] or 0) < 2
end

function E.MailCount()
	local n = 0
	for i = 1, (GetInboxNumItems and GetInboxNumItems() or 0) do
		if collectable(i) then n = n + 1 end
	end
	return n
end

-- Letters from players left in the mailbox, for the panel and the guide.
function E.PlayerLetters()
	local n = 0
	for i = 1, (GetInboxNumItems and GetInboxNumItems() or 0) do
		if personal(i) then n = n + 1 end
	end
	return n
end

-- Gold letters and items still in the auction mail: what a run takes.
local function mailThings()
	local n = 0
	for i = 1, (GetInboxNumItems and GetInboxNumItems() or 0) do
		if auctionMail(i) then
			local _, _, _, _, money, _, _, itemCount = GetInboxHeaderInfo(i)
			n = n + ((money or 0) > 0 and 1 or 0) + (itemCount or 0)
		end
	end
	return n
end

-- The materials a letter brings that the step followed is waiting for.
local function wanted(i, need)
	for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
		local _, item = GetInboxItem(i, a)
		if item and need[item] then return true end
	end
	return false
end

-- One thing out of the first collectable mail: its gold, else one item. In
-- bags nearly full, the gold (it takes no room) and what the step followed
-- waits for come before the rest.
function E.CollectStep()
	-- The last try took something: it does not count against its header.
	local things = mailThings()
	if last and things < last.things and (stuck[last.key] or 0) > 0 then stuck[last.key] = stuck[last.key] - 1 end
	last = nil
	local order = {}
	for i = 1, (GetInboxNumItems() or 0) do
		if collectable(i) then order[#order + 1] = i end
	end
	if #order > freeSlots() then
		local st = ns.Follow and ns.Follow.State()
		local need = st and type(st.need) == "table" and st.need or {}
		local first, rest = {}, {}
		for _, i in ipairs(order) do
			local into = ((select(5, GetInboxHeaderInfo(i))) or 0) > 0 or wanted(i, need)
			into = into and first or rest
			into[#into + 1] = i
		end
		for _, i in ipairs(rest) do first[#first + 1] = i end
		order = first
	end
	for _, i in ipairs(order) do
		-- Its invoice first: once the gold is taken the letter is gone.
		if ns.CaptureMail then ns.CaptureMail() end
		local key = letterKey(i)
		stuck[key] = (stuck[key] or 0) + 1
		last = { key = key, things = things }
		local _, _, _, _, money, _, _, itemCount = GetInboxHeaderInfo(i)
		if (money or 0) > 0 then
			TakeInboxMoney(i)
			return true
		end
		if (itemCount or 0) > 0 then
			if freeSlots() == 0 then return false, ns.T("Borse piene: libera spazio e premi Ritira.", "Bags full: make room and press Collect.") end
			for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
				if GetInboxItem(i, a) then
					TakeInboxItem(i, a)
					return true
				end
			end
		end
	end
	return false
end

E.mailRunning = false
local mailSteps = 0

-- The panel shows only when there is something for the player to do: mail
-- left that the automatic run could not take (bags full, a letter that
-- stays, a run that did nothing), a run that went wrong, or, with the
-- option off, mail to collect. A run that simply works stays out of sight
-- (a 260×190 panel flashing up at every mailbox was noise); one started
-- from the panel's button keeps it, for its Stop.
local function refreshMail()
	local f = E.mailFrame
	if not f then return end
	local n = E.MailCount()
	local left = E.mailLeft ~= nil and (n > 0 or E.mailFailed)
	local want = E.atMail and ((E.mailRunning and f:IsShown()) or left or (not E.mailRunning and n > 0 and not E.AutoOn("mail")))
	showPanel(f, "mail", want and true or false)
	if not f:IsShown() then return end
	local players = E.PlayerLetters()
	setLines(f, { string.format(ns.T("%d lettere delle aste", "%d auction house letters"), n),
		players > 0 and string.format(ns.T("%d di giocatori: restano a te", "%d from players: left to you"), players) or nil })
	f.status:SetText(E.mailLeft or "")
	if E.mailRunning then
		f.button:SetText(ns.T("Ferma", "Stop"))
		f.button:Enable()
	elseif n > 0 then
		f.button:SetText(ns.T("Ritira tutto", "Collect all"))
		f.button:Enable()
	else
		f.button:SetText(ns.T("Niente da ritirare", "Nothing to collect"))
		f.button:Disable()
	end
end
E.RefreshMail = refreshMail

-- The end of a run: what it took, what is left and why.
local function endMail(why, failed)
	E.mailRunning = false
	local run = E.mailRun or {}
	local taken = math.max(0, (run.things or 0) - mailThings())
	E.mailResult = { taken = taken, gold = math.max(0, (GetMoney() or 0) - (run.money or 0)), players = E.PlayerLetters(), at = ns.Now() }
	-- A run that took nothing: its letters are offered to the button again.
	local nothing = (run.things or 0) > 0 and taken == 0
	if failed or nothing then stuck, last = {}, nil end
	E.mailLeft = (E.MailCount() > 0 or failed) and (why or ns.T("Non tutto è stato ritirato: premi Ritira tutto.", "Not everything was collected: press Collect all.")) or nil
	-- (A run that went wrong shows the panel even with nothing left.)
	E.mailFailed = failed and true or nil
	-- A known reason (bags full) is no fault of the client's.
	if run.auto then
		if failed then
			E.Note("mail", false, failed)
		elseif (run.things or 0) > 0 and not (nothing and why) then
			E.Note("mail", not nothing, nothing and "nothing taken" or nil)
		end
	end
	-- What is left in the mailbox, for the app.
	if ns.CaptureMail then ns.CaptureMail() end
	refreshMail()
	-- What sold and still pays to make again (Earnings.lua).
	if E.mailResult.gold > 0 and ns.Earnings then ns.Safe(ns.Earnings.Offer) end
end

local function mailStep()
	if not E.mailRunning then return end
	mailSteps = mailSteps + 1
	local ok, did, why = pcall(E.CollectStep)
	if not ok then return endMail(ns.T("Ritiro non riuscito: premi Ritira tutto.", "Collecting failed: press Collect all."), did) end
	if did and mailSteps < MAX_STEPS then
		-- A letter that empties is gone; one that stays is retried twice.
		later(mailStep)
		refreshMail()
	else
		endMail(why)
	end
end

-- Starts collecting (`auto`: by itself, when the mailbox opened).
function E.StartCollect(auto)
	if E.mailRunning then return false end
	ns.Trail.Add("collects the mail" .. (auto and " by itself" or ""))
	-- Read the invoices first: once the gold is taken, the letter is gone.
	if ns.CaptureMail then ns.CaptureMail() end
	E.mailRunning, mailSteps, E.mailLeft, E.mailFailed = true, 0, nil, nil
	E.mailRun = { auto = auto or nil, things = mailThings(), money = GetMoney and GetMoney() or 0 }
	refreshMail()
	mailStep()
	return true
end

function E.ToggleCollect()
	if E.mailRunning then
		E.mailRunning = false
		E.mailLeft = ns.T("Fermato.", "Stopped.")
		refreshMail()
	else
		E.StartCollect(false)
	end
end

-- The mailbox opened, or its letters arrived: the auction mail is
-- collected by itself once a visit.
local function autoMail()
	if E.atMail and E.mailAuto and not E.mailRunning and E.AutoOn("mail") and E.MailCount() > 0 then
		E.mailAuto = false
		E.StartCollect(true)
	end
end

ns.On("MAIL_SHOW", function()
	E.mailFrame = E.mailFrame or panel("AzerothCapitalMailPanel", ns.T("Posta delle aste", "Auction mail"), E.ToggleCollect, "mail")
	E.atMail, E.mailAuto, E.mailLeft, E.mailResult, E.mailFailed = true, true, nil, nil, nil
	stuck, last = {}, nil
	refreshMail()
	autoMail()
end)
ns.On("MAIL_INBOX_UPDATE", function()
	ns.Debounce("mailpanel", 0.3, function()
		autoMail()
		refreshMail()
	end)
end)
ns.On("MAIL_CLOSED", function()
	E.atMail, E.mailRunning = false, false
	if E.mailFrame then E.mailFrame:Hide() end
end)

-- ----------------------------------------------------------------- bank

local function bankCount(itemID)
	local all = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true) or 0
	return math.max(0, (tonumber(all) or 0) - bagCount(itemID))
end

-- What the bags lack that the plan or the stock for the reset needs now:
-- the reagents of the crafts still to make (counted from what is left of
-- each line, not its whole quantity), the products to post (the plan's
-- post list and today's lot of the stock for the reset, each less what was
-- posted of it since, as the sell list counts them: AuctionQueue.lua
-- Q.PostedSince; none of what the player keeps, nor of what the path to
-- 300 would buy again); and what is followed (Follow.lua), the app or not.
-- `n`: how many the bags lack.
function E.BankNeeds()
	local d = ns.AppData()
	if not ns.db then return {} end
	local need, followed = {}, {}
	if ns.Follow then ns.Follow.BankNeeds(followed) end
	-- (What the player asked to take from there to sell: Moments.lua.)
	local idle = E.idle or {}
	if not d and next(followed) == nil and next(idle) == nil then return {} end
	-- (A material the plan has made first: those held of it, and for the
	-- others what making them takes: Sets.lua S.TakesAll.)
	local plan = {}
	for _, line in ipairs(d and ns.Lists().crafts or {}) do
		local left = ns.Session.CraftLeft(line.spell, line.n)
		if left > 0 and ns.db.schematics and ns.db.schematics[line.spell] then
			plan[#plan + 1] = { spell = line.spell, n = left, line = line }
		end
	end
	ns.Sets.TakesAll(plan, nil, need)
	for id, n in pairs(followed) do need[id] = math.max(need[id] or 0, n) end
	local Q = ns.Queue
	local posted, today = {}, {}
	if Q and Q.PostedSince then posted, today = Q.PostedSince() end
	local function kept(i) return Q and Q.Kept and Q.Kept(i) end
	local function spare(i, n) return Q and Q.Spare and Q.Spare(i, n) or n end
	local sell, planned = {}, {}
	for _, l in ipairs(d and ns.Lists().posts or {}) do
		local n = tonumber(l.n) or 0
		if n > 0 and l.i then
			planned[l.i] = true
			local left = spare(l.i, n - (posted[l.i] or 0))
			if left > 0 and not kept(l.i) then sell[l.i] = math.max(sell[l.i] or 0, left) end
		end
	end
	-- (A line of the plan posted whole: no reset lot of it either.)
	for _, l in ipairs(d and Q and Q.ResetLots and Q.ResetLots() or {}) do
		local left = spare(l.i, l.n - (today[l.i] or 0))
		if not planned[l.i] and not sell[l.i] and left > 0 and not kept(l.i) then sell[l.i] = left end
	end
	for id, n in pairs(sell) do need[id] = (need[id] or 0) + n end
	for id, n in pairs(idle) do need[id] = math.max(need[id] or 0, n) end
	local out = {}
	for id, n in pairs(need) do
		local missing = n - bagCount(id)
		if missing > 0 then out[#out + 1] = { i = id, n = missing, sell = (sell[id] or idle[id]) ~= nil or nil } end
	end
	table.sort(out, function(a, b) return a.i < b.i end)
	return out
end

-- What is in the bank and only the player can take (`list`: E.InBank's):
-- an item that does something when used is never touched by the errand. The
-- step's words, with nothing else left to take; else nil.
function E.ByHand(list)
	if E.bankRunning or #list == 0 then return nil end
	local parts = {}
	for _, e in ipairs(list) do
		if not E.Usable(e.i) then return nil end
		if #parts < 2 then parts[#parts + 1] = string.format("%d %s", e.n, ns.Plain(ns.Items and ns.Items.Name(e.i) or ("#" .. e.i))) end
	end
	return string.format(ns.T("Prendi dalla banca col clic destro: %s", "Right-click in the bank to take: %s"), table.concat(parts, ", "))
end

-- Of those, what the bank holds (by the game's count of bags and bank).
function E.InBank()
	local out = {}
	for _, e in ipairs(E.BankNeeds()) do
		local there = bankCount(e.i)
		if there > 0 then out[#out + 1] = { i = e.i, n = math.min(e.n, there), sell = e.sell } end
	end
	return out
end

-- Whether an item does something when used (a Hearthstone, a potion, a
-- recipe): "using" its slot could cast it, which only the game's own
-- interface may do. The bank errand never touches one.
local function usable(itemID)
	if C_Item and C_Item.GetItemSpell then
		local ok, spell = pcall(C_Item.GetItemSpell, itemID)
		if ok and spell then return true end
	end
	if GetItemSpell then
		local ok, spell = pcall(GetItemSpell, itemID)
		if ok and spell then return true end
	end
	return false
end
E.Usable = usable

-- The bank's own containers (never the bags: using a slot there would use
-- the item).
local function isBank(bag)
	for _, id in ipairs(ns.BankIDs and ns.BankIDs() or {}) do
		if id == bag then return true end
	end
	return false
end

-- The first bank slot holding something still missing from the bags.
local function nextBankSlot()
	local missing = {}
	for _, e in ipairs(E.BankNeeds()) do missing[e.i] = true end
	if not (C_Container and C_Container.GetContainerNumSlots) then return nil end
	local bags = {}
	for _, id in ipairs(ns.BagIDs and ns.BagIDs() or { 0, 1, 2, 3, 4 }) do bags[id] = true end
	for _, bag in ipairs(ns.BankIDs and ns.BankIDs() or {}) do
		if not bags[bag] then
			for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
				local info = C_Container.GetContainerItemInfo(bag, slot)
				if info and info.itemID and missing[info.itemID] and not info.isLocked and not usable(info.itemID) then return bag, slot end
			end
		end
	end
	return nil
end

E.bankRunning = false
local bankSteps = 0

local function refreshBank()
	local f = E.bankFrame
	if not f then return end
	local slot = E.atBank and nextBankSlot()
	-- The panel shows while moving, when something is left that the run
	-- could not take, or (option off) when there is something to take.
	showPanel(f, "bank", E.atBank and (E.bankRunning or (slot and (not E.AutoOn("bank") or E.bankLeft ~= nil))) and true or false)
	if not f:IsShown() then return end
	local lines = {}
	for _, e in ipairs(E.BankNeeds()) do
		if #lines >= #f.lines then break end
		local name = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(e.i)) or ("#" .. e.i)
		lines[#lines + 1] = string.format("%s ×%d", ns.Plain(name), e.n)
	end
	setLines(f, lines)
	f.status:SetText(E.bankLeft or "")
	if E.bankRunning then
		f.button:SetText(ns.T("Ferma", "Stop"))
		f.button:Enable()
	elseif slot then
		f.button:SetText(ns.T("Prendi dalla banca", "Take from the bank"))
		f.button:Enable()
	else
		f.button:SetText(#lines > 0 and ns.T("Non sono in banca", "Not in the bank") or ns.T("Hai già tutto in borsa", "All in your bags"))
		f.button:Disable()
	end
end
E.RefreshBank = refreshBank

-- Units in the bags of what a run is after.
local function bagsOf(list)
	local n = 0
	for _, e in ipairs(list) do n = n + bagCount(e.i) end
	return n
end

local function endBank(why, failed)
	E.bankRunning = false
	local run = E.bankRun or {}
	local moved = math.max(0, bagsOf(run.items or {}) - (run.before or 0))
	local slotLeft = nextBankSlot()
	E.bankResult = { moved = moved, at = ns.Now() }
	E.bankLeft = (failed or (slotLeft and why)) and (why or ns.T("Non tutto è stato preso: premi Prendi dalla banca.", "Not everything was taken: press Take from the bank.")) or nil
	if run.auto then
		if failed then
			E.Note("bank", false, failed)
		elseif (run.steps or 0) > 0 then
			-- Stacks were used but nothing reached the bags: it did nothing.
			E.Note("bank", moved > 0 or not run.counted, (moved == 0 and run.counted) and "nothing moved" or nil)
		end
	end
	refreshBank()
end

local function bankStep()
	if not E.bankRunning then return end
	bankSteps = bankSteps + 1
	local bag, slot = nextBankSlot()
	local run = E.bankRun or {}
	local info = bag and C_Container.GetContainerItemInfo(bag, slot)
	-- The stack used a moment ago is still there: the bags may show the
	-- move late; looked at again for about two seconds, then the move did
	-- nothing.
	if info and run.bag == bag and run.slot == slot and run.item == info.itemID and run.count == info.stackCount then
		run.settle = (run.settle or 0) + 1
		if run.settle < SETTLE then
			later(bankStep)
			return
		end
		return endBank(ns.T("Non si è spostato nulla: premi Prendi dalla banca.", "Nothing moved: press Take from the bank."), run.auto and "nothing moved" or nil)
	end
	run.settle = 0
	-- Only with the bank's window open, only a slot of the bank, never an
	-- item that does something when used.
	if bag and not (E.atBank and isBank(bag) and not (info and usable(info.itemID))) then
		return endBank(nil, "not a bank slot")
	end
	if bag and freeSlots() > 0 and bankSteps < MAX_STEPS then
		-- With the bank open, using a bank slot moves its stack to the bags.
		local ok, err = pcall(C_Container.UseContainerItem, bag, slot)
		if not ok then return endBank(ns.T("Spostamento non riuscito: premi Prendi dalla banca.", "Moving failed: press Take from the bank."), err) end
		run.steps, run.bag, run.slot, run.item, run.count = (run.steps or 0) + 1, bag, slot, info and info.itemID, info and info.stackCount
		later(bankStep)
		refreshBank()
	else
		endBank(bag and freeSlots() == 0 and ns.T("Borse piene.", "Bags full.") or nil)
	end
end

-- Takes what sells from the bank, by the player's click (Moments.lua):
-- { [itemID] = how many the bags are to hold }.
function E.TakeToSell(want)
	E.idle = want
	E.bankFrame = E.bankFrame or panel("AzerothCapitalBankPanel", ns.T("Dalla banca", "From the bank"), E.ToggleBank, "bank")
	return E.StartBank(false)
end

-- Starts taking from the bank (`auto`: by itself, when the bank opened).
function E.StartBank(auto)
	if E.bankRunning then return false end
	ns.Trail.Add("takes from the bank" .. (auto and " by itself" or ""))
	local items = E.BankNeeds()
	E.bankRunning, bankSteps, E.bankLeft = true, 0, nil
	-- `counted`: the game's count of the bags can tell whether a move worked.
	E.bankRun = { auto = auto or nil, items = items, before = bagsOf(items), steps = 0, counted = C_Item and C_Item.GetItemCount ~= nil }
	refreshBank()
	bankStep()
	return true
end

function E.ToggleBank()
	if E.bankRunning then
		E.bankRunning = false
		E.bankLeft = ns.T("Fermato.", "Stopped.")
		refreshBank()
	else
		E.StartBank(false)
	end
end

ns.On("BANKFRAME_OPENED", function()
	E.atBank, E.bankLeft, E.bankResult = true, nil, nil
	if #E.BankNeeds() == 0 then return end
	E.bankFrame = E.bankFrame or panel("AzerothCapitalBankPanel", ns.T("Dalla banca", "From the bank"), E.ToggleBank, "bank")
	if E.AutoOn("bank") and nextBankSlot() then
		E.StartBank(true)
	else
		refreshBank()
	end
end)
ns.On("BAG_UPDATE_DELAYED", function()
	refreshBank()
	refreshMerchant()
end)
ns.On("BANKFRAME_CLOSED", function()
	E.atBank, E.bankRunning = false, false
	if E.bankFrame then E.bankFrame:Hide() end
end)
