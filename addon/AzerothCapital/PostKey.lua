-- Azeroth Capital — the key that posts. Off until the player turns it on
-- (Options › Advanced). On, while one of the game's own sell windows is
-- open the space bar (or the key the player gave it in the game's key
-- bindings) presses the game's Post button: one press, one post. The next
-- item goes in by itself once the game confirms (NativeAuction.lua
-- A.AfterPost), so a list of goods is a press each.
--
-- It posts what the window shows, after the player has had the time to see
-- it, and nothing else: not while the prices of right now are still on
-- their way, not while the last post is unanswered, never at a price the
-- check calls wrong; one the check has a doubt about asks for a second
-- press. The game's own question («this price looks low») is answered with
-- the mouse. Away from the sell windows the space bar is the game's: the
-- player jumps.

local _, ns = ...
local P = {}
ns.PostKey = P

local function T(it, en) return ns.T(it, en) end
local N = ns.Native

P.COMMAND = "AZEROTHCAPITAL_POST"
P.DEFAULT = "SPACE"
-- Seconds: an item or a price just written is looked at this long before a
-- press posts it; the prices of right now are waited for this long; the
-- game's answer to a post, this long.
P.LOOK, P.ANSWER, P.SENT = 0.6, 4, 5
-- A doubt's second press: no sooner than this (the same press), no later.
P.AGAIN = { 0.4, 10 }

N.Define("auction:postkey", { "Asta: tasto che mette in vendita", "Auction: the key that posts" },
	{ "si aggancia quando apri la casa d'aste", "attaches when the auction house opens" })

function P.On() return ns.db ~= nil and ns.db.settings.postKey == true end

-- The key the player gave it, else the space bar; second value: given.
function P.Key()
	local own = GetBindingKey and GetBindingKey(P.COMMAND)
	if type(own) == "string" and own ~= "" then return own, true end
	return P.DEFAULT, false
end

-- The key's name as the game writes it.
function P.KeyName()
	local key = P.Key()
	local name = GetBindingText and GetBindingText(key)
	return type(name) == "string" and name ~= "" and name or key
end

-- ------------------------------------------------------- the key, held

-- While a sell window is open the space bar is taken for this (an override
-- of the game's, gone with the window); a key of the player's own is
-- theirs already. The game lets an addon change overrides out of combat
-- only: the one there is goes as a fight starts, before the lock.
local owner
local held = false

local labels = setmetatable({}, { __mode = "k" })

-- The key's name beside the game's Post button, while it posts.
local function label(frame, on)
	local l = labels[frame]
	if not on then
		if l then l:Hide() end
		return
	end
	if not l then
		l = CreateFrame("Frame", nil, frame)
		-- The sell window lays its rows out by itself: this stays out of it.
		l.ignoreInLayout = true
		l:SetSize(76, 22)
		l:SetPoint("LEFT", frame.PostButton, "RIGHT", 6, 0)
		l.text = l:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		l.text:SetPoint("LEFT", l, "LEFT", 0, 0)
		l.text:SetWidth(76)
		l.text:SetJustifyH("LEFT")
		l.text:SetTextColor(0.62, 0.62, 0.62)
		labels[frame] = l
	end
	l.text:SetText(P.KeyName())
	l:Show()
end
function P.Label(frame) return labels[frame] end

function P.Hold(fight)
	local A = ns.NativeAuction
	local frame = not fight and P.On() and ns.Items and ns.Items.AuctionOpen() and A.SellView() or nil
	for _, f in ipairs(A.SellFrames()) do label(f, f == frame and type(f.PostButton) == "table") end
	local _, own = P.Key()
	local want = frame ~= nil and not own
	if want == held or not (SetOverrideBinding and ClearOverrideBindings) or ns.InCombat() then return held end
	owner = owner or CreateFrame("Frame", nil, UIParent)
	if want then SetOverrideBinding(owner, false, P.DEFAULT, P.COMMAND) else ClearOverrideBindings(owner) end
	held = want
	return held
end

function P.Set(on)
	ns.db.settings.postKey = on and true or nil
	P.asked = nil
	P.Hold()
end

-- ------------------------------------------------- what the player saw

-- What each sell window holds: the item, since when, when it or its price
-- was last written, and whether the prices of right now have come.
local seen = setmetatable({}, { __mode = "k" })

function P.ItemIn(frame, location)
	local id = location and C_Item and C_Item.GetItemID and C_Item.GetItemID(location)
	local now = ns.Clock()
	seen[frame] = id and { i = id, since = now, at = now } or nil
end

function P.PriceWritten(frame)
	if seen[frame] then seen[frame].at = ns.Clock() end
end

function P.Answered(itemID)
	for _, s in pairs(seen) do
		if s.i == itemID then s.live = true end
	end
end

-- The post is confirmed, or it failed: the key is ready again.
function P.Done() P.sent = nil end
function P.Confirmed()
	P.Done()
	P.Tell()
end

-- Said once ever, in the news and only there, to who posts several things
-- in a row with the mouse in the game's own window: the key exists. The
-- click opens the page with its switch; nothing is turned on by itself.
P.TELL = 4
local byHand = 0
function P.Tell()
	if not ns.db or ns.db.postKeyTold or P.On() or not ns.WriteBoxes() then return end
	local e = ns.Native.by["auction:postkey"]
	if not (e and e.state == "attached" and ns.NativeAuction.SellView()) then return end
	byHand = byHand + 1
	if byHand < P.TELL then return end
	ns.db.postKeyTold = true
	ns.Notify("info", ns.T("Puoi mettere in vendita con la barra spaziatrice, un oggetto per ogni pressione: si accende nelle opzioni. Clic per aprirle.",
		"You can post with the space bar, one item a press: it is turned on in the options. Click to open them."), { key = "postkey", action = "postkey" })
end

-- ----------------------------------------------------------- the press

-- The game's own question about the post, on screen.
local function asking()
	if not StaticPopup_Visible then return false end
	return (StaticPopup_Visible("AUCTION_HOUSE_POST_WARNING") or StaticPopup_Visible("AUCTION_HOUSE_POST_ERROR")) and true or false
end

local function said(what, text)
	ns.Flash(text)
	return what
end

-- One press. Returns what it did: "posted"; "put" (the window was empty:
-- the next thing to sell is in it, to look at); "asked" (a doubt about the
-- price: press again); else why not, said on screen: "off", "closed",
-- "tab", "question", "busy", "sent" (silent: the game is answering),
-- "idle", "refused", "look", "unchecked", "wrong", "disabled".
function P.Press()
	local A, G = ns.NativeAuction, ns.Guard
	if not P.On() then
		return said("off", T("Il tasto che mette in vendita è spento: lo accendi in Opzioni › Avanzate.", "The key that posts is off: turn it on in Options › Advanced."))
	end
	if not (ns.Items and ns.Items.AuctionOpen()) then
		return said("closed", T("Questo tasto mette in vendita alla casa d'aste.", "This key posts at the auction house."))
	end
	if A.AuctionatorTab() then
		return said("tab", T("Nelle schede di Auctionator si vende con i suoi tasti.", "In Auctionator's tabs you post with its own keys."))
	end
	if not ns.WriteBoxes() then
		return said("off", T("La scrittura nelle finestre del gioco è spenta: lo riaccendi in Opzioni › Avanzate.", "Writing in the game's windows is off: turn it back on in Options › Advanced."))
	end
	if asking() then
		return said("question", T("Il gioco ti fa una domanda: rispondi nella sua finestra.", "The game is asking you something: answer in its window."))
	end
	if A.Multisell() then
		return said("busy", T("Il gioco sta ancora mettendo in vendita gli altri: aspetta che finisca.", "The game is still posting the others: wait for it to finish."))
	end
	local now = ns.Clock()
	if P.sent and now - P.sent < P.SENT then return "sent" end
	local frame, item = A.SellView()
	if not item then
		local e = A.NextPost()
		if not e then return said("idle", T("Niente da vendere dalle borse adesso.", "Nothing in your bags to sell now.")) end
		return A.PutToSell(e.i) and "put" or "refused"
	end
	local s = seen[frame]
	if s and s.i == item and (now - s.at < P.LOOK or (not s.live and now - s.since < P.ANSWER)) then
		return said("look", T("Un attimo: leggo i prezzi di adesso.", "One moment: reading the prices of right now."))
	end
	-- The price in the window, checked as it stands.
	local adapter = G and G.Enabled() and G.AdapterFor(frame)
	if not adapter then
		return said("unchecked", T("Il tasto mette in vendita solo a un prezzo controllato: accendi «Prezzo giusto quando vendi» nelle opzioni.", "The key only posts at a checked price: turn on “Price check when you sell” in the options."))
	end
	adapter.key = nil
	G.Update(adapter)
	local button = frame.PostButton
	if type(button) ~= "table" or not button:IsEnabled() then
		local why = type(button) == "table" and button.tooltip
		return said("disabled", type(why) == "string" and why ~= "" and why or T("Il pulsante del gioco è spento: guarda prezzo e quantità.", "The game's button is off: look at the price and the quantity."))
	end
	local qty = tonumber(frame:GetQuantity()) or 1
	local level = "none"
	if adapter.advice then level = select(2, G.LineText(adapter.advice, qty, adapter.written)) end
	if level == "bad" then
		return said("wrong", T("Il prezzo non va: leggi la riga sotto il pulsante del gioco. Con il tasto non lo metto in vendita.", "The price is wrong: read the line under the game's button. The key does not post it."))
	end
	if level ~= "ok" then
		local what = table.concat({ item, tostring(frame.PriceInput:GetAmount()), qty, tostring(frame:GetDuration()) }, ":")
		local a = P.asked
		local gone = a and a.what == what and now - a.at or nil
		if gone and gone < P.AGAIN[1] then return "asked" end
		if not gone or gone > P.AGAIN[2] then
			P.asked = { what = what, at = now }
			return said("asked", T("Guarda la riga sotto il pulsante del gioco: se ti va bene lo stesso, premi di nuovo.", "Look at the line under the game's button: if it is fine with you, press again."))
		end
	end
	P.asked = nil
	-- The game's button, inside the player's own key press.
	local last = A.lastPost
	P.pressed, P.sent = now, now
	button:Click()
	if A.lastPost == last then
		P.sent = nil
		return "refused"
	end
	return "posted"
end

-- The game refused the key's press (Core.lua ns.Blocked): the key goes
-- off, and the prices go on being written. Its name, or nil.
function P.OnBlocked()
	if not (P.On() and P.pressed and ns.Clock() - P.pressed < 2) then return nil end
	P.Done()
	P.Set(false)
	return T("il tasto che mette in vendita", "the key that posts")
end

BINDING_NAME_AZEROTHCAPITAL_POST = T("Metti in vendita (casa d'aste)", "Post (auction house)")
function AzerothCapital_Post()
	local did
	ns.Safe(function() did = P.Press() end)
	if (did == "posted" or did == "put") and ns.Recap then ns.Recap.Acted() end
end

-- -------------------------------------------------------------- attach

function P.Attach()
	N.Try("auction:postkey", function()
		if type(AuctionHouseFrame) ~= "table" then return "wait" end
		local missing = N.Missing({ { "AuctionHouseFrame.CommoditiesSellFrame.PostButton.Click", "function" }, { "AuctionHouseFrame.ItemSellFrame.PostButton.Click", "function" },
			{ "SetOverrideBinding", "function" }, { "ClearOverrideBindings", "function" } })
		if missing then return false, missing end
		for _, f in ipairs(ns.NativeAuction.SellFrames()) do
			f:HookScript("OnShow", function() ns.Safe(P.Hold) end)
			f:HookScript("OnHide", function() ns.Safe(P.Hold) end)
		end
		return true
	end)
	P.Hold()
end

ns.On("AUCTION_HOUSE_CLOSED", function()
	P.sent, P.asked, byHand = nil, nil, 0
	P.Hold()
end)
ns.On("PLAYER_REGEN_DISABLED", function() P.Hold(true) end)
for _, event in ipairs({ "PLAYER_REGEN_ENABLED", "UPDATE_BINDINGS" }) do
	ns.On(event, function() P.Hold() end)
end
-- The game asks, or says no: nothing is on its way.
for _, event in ipairs({ "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_MULTISELL_FAILURE" }) do
	ns.On(event, P.Done)
end
