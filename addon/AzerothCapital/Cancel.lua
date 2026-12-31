-- Azeroth Capital: the undercut auctions, one click each, on the game's
-- Auctions tab.
--
-- Beside the game's own Cancel button: one line that says what the quiet
-- check of your auctions found (AuctionQueue.lua) and, while there are
-- auctions worth cancelling, one button that names the next («Annulla la
-- prossima: 5× … · 12g 40s»). A click on it cancels that auction, one: the
-- call the game's own button ends in (C_AuctionHouse.CancelAuction, which
-- the client takes only inside a click), made in this button's OnClick
-- and nowhere else. No loop, no timer and no key cancels. The next
-- auction is named once the game has answered (AUCTION_CANCELED), or
-- refused (AUCTION_HOUSE_SHOW_ERROR).
--
-- Named: only an auction the check searched this visit whose row says
-- «Annulla» (NativeAuction.lua A.Verdict: the same judgement), the most
-- gold first. Never one that waits, one sold, one with a bid or one the
-- client would charge for (C_AuctionHouse.GetCancelCost): those are
-- counted and left to the game's button.
--
-- The line and the button are children of the game's Cancel button: they
-- come and go with it (not on the Bids tab, not on another addon's tab,
-- Auctionator's Cancelling included), and nothing of the game's is
-- written, hooked or moved.

local _, ns = ...
local C = {}
ns.Cancel = C

local function T(it, en) return ns.T(it, en) end
local AMBER, GREY = { 1, 0.65, 0 }, { 0.75, 0.75, 0.75 }
local SOLD = 1 -- Enum.AuctionStatus.Sold

C.ANSWER = 8 -- seconds the game has to answer a cancel
C.REFUSALS = 2 -- an auction the game refused to cancel this often is left

-- What is left of the space between the game's money and its Cancel
-- button (its Blizzard_AuctionHouseFrame.xml: about 460 wide).
local BUTTON, LINE, LINE_ALONE = 238, 204, 440

-- What happened this visit: the auctions gone (by the game's id), how many
-- cancelled, how often one was refused, the cancel waiting for its answer
-- ({ id, name, … }) and what to say of the last one (nil: nothing).
local function reset()
	C.gone, C.done, C.refused, C.sent, C.note, C.next = {}, 0, {}, nil, nil, nil
end
reset()

local function owned()
	local f = C_AuctionHouse and C_AuctionHouse.GetOwnedAuctions
	return type(f) == "function" and f() or {}
end

-- What the client would charge to cancel an auction, copper (a share of
-- the bid on it); nil when it does not let it be cancelled now.
function C.Cost(id)
	local can, cost = C_AuctionHouse.CanCancelAuction, C_AuctionHouse.GetCancelCost
	if type(can) == "function" and not can(id) then return nil end
	return type(cost) == "function" and tonumber((cost(id))) or 0
end

local function nameOf(a)
	local name = type(a.itemLink) == "string" and a.itemLink:match("|h%[(.-)%]|h") or nil
	return ns.Plain(name or ns.NativeAuction.ItemName(a.itemKey.itemID))
end

-- An auction of yours, judged: "cancel" and its line for the button,
-- "wait", "bid" (someone bids on it, or the client would charge: second
-- value, how much), or nil (not undercut, or not for this check to say).
local function judged(a)
	local A, Q = ns.NativeAuction, ns.Queue
	local v = A.Verdict(a)
	if not v then return nil end
	if v.hold then return "wait" end
	if not Q.judged[a.auctionID] or (C.refused[a.auctionID] or 0) >= C.REFUSALS then return nil end
	local cost = C.Cost(a.auctionID)
	if not cost then return nil end
	if cost > 0 or a.bidder then return "bid", cost end
	local n = a.quantity or 1
	return "cancel", { id = a.auctionID, n = n, name = nameOf(a), gold = v.mine * n, verdict = v }
end

local function listed(a)
	return type(a) == "table" and a.auctionID ~= nil and a.itemKey ~= nil and a.status ~= SOLD and not C.gone[a.auctionID]
end

-- Your auctions as the check left them: { owned, cancel (the lines, the
-- next first), wait, bids, cost }.
function C.State()
	local st = { owned = 0, cancel = {}, wait = 0, bids = 0, cost = 0 }
	for _, a in ipairs(owned()) do
		if listed(a) then
			st.owned = st.owned + 1
			local what, e = judged(a)
			if what == "cancel" then
				st.cancel[#st.cancel + 1] = e
			elseif what == "wait" then
				st.wait = st.wait + 1
			elseif what == "bid" then
				st.bids, st.cost = st.bids + 1, st.cost + e
			end
		end
	end
	table.sort(st.cancel, function(a, b)
		local x, y = C.refused[a.id] or 0, C.refused[b.id] or 0
		if x ~= y then return x < y end
		if a.gold ~= b.gold then return a.gold > b.gold end
		return a.id < b.id
	end)
	return st
end

-- What the line says, and its colour; nil: nothing. `fresh`: every answer
-- of the check still stands.
function C.Words(st, fresh, incomplete)
	local left = #st.cancel
	if C.note then return C.note, AMBER end
	if C.done > 0 and left == 0 then
		local text = C.done == 1 and T("1 annullata: ritirala alla cassetta, poi rimettila in vendita", "1 cancelled: collect it at the mailbox, then post it again")
			or string.format(T("%d annullate: ritirale alla cassetta, poi rimettile in vendita", "%d cancelled: collect them at the mailbox, then post again"), C.done)
		return text .. (fresh and st.wait > 0 and string.format(T(" · %d da aspettare", " · %d can wait"), st.wait) or ""), GREY
	end
	if incomplete then
		if left > 0 then return string.format(T("Controllo incompleto: %d da annullare finora", "Check incomplete: %d to cancel so far"), left), AMBER end
		return T("Controllo incompleto: il server era occupato o non ha risposto. Riapri la scheda Aste per ripeterlo.",
			"Check incomplete: the server was busy or did not answer. Open the Auctions tab again to check again."), AMBER
	end
	if not fresh or st.owned == 0 then return nil end
	local under = left + st.wait + st.bids
	if under == 0 then
		return st.owned == 1 and T("Nessuno vende sotto la tua asta", "Nobody sells under your auction")
			or string.format(T("Nessuno vende sotto le tue %d aste", "Nobody sells under your %d auctions"), st.owned), GREY
	end
	local parts = {}
	if left > 0 then parts[#parts + 1] = string.format(T("%d da annullare", "%d to cancel"), left) end
	if st.wait > 0 then parts[#parts + 1] = string.format(T("%d da aspettare", "%d can wait"), st.wait) end
	if st.bids > 0 then parts[#parts + 1] = string.format(T("%d con un'offerta", "%d with a bid"), st.bids) end
	return string.format(under == 1 and T("%d delle tue %d ha chi vende sotto", "%d of your %d is undercut") or T("%d delle tue %d hanno chi vende sotto", "%d of your %d are undercut"), under, st.owned)
		.. ": " .. table.concat(parts, ", "), GREY
end

-- A text in the button, the item's name cut short when it does not fit:
-- never the price after it.
local function fit(b, fmt, e)
	local name, fs = e.name, type(b.GetFontString) == "function" and b:GetFontString() or nil
	b:SetText(string.format(fmt, e.n, name, ns.Coins(e.gold)))
	while fs and #name > 4 and (tonumber((fs:GetStringWidth())) or 0) > BUTTON - 16 do
		-- (One character off: a UTF-8 one whole.)
		name = name:gsub("[%z\1-\127\194-\244][\128-\191]*$", ""):gsub("%s+$", "")
		b:SetText(string.format(fmt, e.n, name .. "…", ns.Coins(e.gold)))
	end
end

-- The button's hover: what the click does, why, what it leaves.
function C.Tip(e, st)
	local lines = { { string.format(T("Annulla quest'asta: %d× %s, %s", "Cancel this auction: %d× %s, %s"), e.n, e.name, ns.Coins(e.gold)), { 1, 1, 1 } } }
	local why = ns.NativeAuction.VerdictLines(e.verdict)
	lines[2], lines[3] = why[2], why[3]
	lines[4] = { T("Un clic, un'asta: prima quelle che valgono di più.", "One click, one auction: those worth the most first."), GREY }
	if st and st.bids > 0 then
		lines[5] = { (st.bids == 1 and T("1 ha un'offerta: resta", "1 has a bid: it stays") or string.format(T("%d hanno un'offerta: restano", "%d have a bid: they stay"), st.bids))
			.. (st.cost > 0 and string.format(T(" (annullare costerebbe %s)", " (cancelling would cost %s)"), ns.Coins(st.cost)) or "") .. ".", GREY }
	end
	return lines
end

local function hover(b)
	local tt = GameTooltip
	if not (tt and tt.SetOwner and C.next) then return end
	tt:SetOwner(b, "ANCHOR_TOPLEFT")
	for k, l in ipairs(C.Tip(C.next, C.state)) do
		local c = l[2] or { 0.9, 0.9, 0.9 }
		tt:AddLine(l[1], c[1], c[2], c[3], k > 1)
	end
	tt:Show()
end

-- The line and the button, made the first time there is something to say.
local function build()
	if C.button then return true end
	local ah = AuctionHouseFrame
	local f = type(ah) == "table" and ah.AuctionsFrame or nil
	local cancel = type(f) == "table" and f.CancelAuctionButton or nil
	if type(cancel) ~= "table" then return false end
	local b = CreateFrame("Button", nil, cancel, "UIPanelButtonTemplate")
	b:SetSize(BUTTON, 22)
	b:SetPoint("RIGHT", cancel, "LEFT", -4, 0)
	b:SetNormalFontObject("GameFontNormalSmall")
	b:SetHighlightFontObject("GameFontHighlightSmall")
	b:SetDisabledFontObject("GameFontDisableSmall")
	b:SetScript("OnClick", function() ns.Safe(C.Click) end)
	b:SetScript("OnEnter", function(self) ns.Safe(hover, self) end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b:Hide()
	local line = cancel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	line:SetJustifyH("RIGHT")
	if line.SetMaxLines then line:SetMaxLines(2) end
	line:Hide()
	C.button, C.line, C.anchor = b, line, cancel
	return true
end

-- Paints both from what the check left. True when something is said.
function C.Show()
	local Q = ns.Queue
	local on = Q and ns.NativeAuction and Q.CheckedThisVisit() and not Q.Searching() and ns.Items and ns.Items.AuctionOpen()
	if not on or not build() then
		C.next = nil
		if C.button then
			C.button:Hide()
			C.line:Hide()
		end
		return false
	end
	local st = C.State()
	C.state = st
	local text, colour = C.Words(st, (Q.CheckFresh()), Q.CheckIncomplete())
	local b, line, sent = C.button, C.line, C.sent
	C.next = not sent and st.cancel[1] or nil
	if sent then
		fit(b, T("Annullo: %d× %s · %s", "Cancelling: %d× %s · %s"), sent)
		b:Disable()
		b:Show()
	elseif C.next then
		fit(b, T("Annulla la prossima: %d× %s · %s", "Cancel next: %d× %s · %s"), C.next)
		b:Enable()
		b:Show()
	else
		b:Hide()
	end
	local shown = b:IsShown()
	line:ClearAllPoints()
	line:SetPoint("RIGHT", shown and b or C.anchor, "LEFT", -8, 0)
	line:SetWidth(shown and LINE or LINE_ALONE)
	if text then
		line:SetText(text)
		line:SetTextColor(colour[1], colour[2], colour[3])
		line:Show()
	else
		line:Hide()
	end
	return text ~= nil
end

-- The check no longer stands (over five minutes old, Q.FRESH): your
-- auctions are searched again, as opening the tab does (no click needed),
-- and the button comes back with what it finds.
local function again()
	C.note, C.next = nil, nil
	return ns.NativeAuction.CheckOwned()
end

-- No answer in C.ANSWER seconds: an auction no longer listed went all the
-- same; else the button comes back, and says so.
local function noAnswer(sent)
	if C.sent ~= sent then return end
	for _, a in ipairs(owned()) do
		if type(a) == "table" and a.auctionID == sent.id then
			C.sent, C.note = nil, T("Il gioco non ha risposto: l'asta c'è ancora, riprova.", "The game did not answer: the auction is still there, try again.")
			C.Show()
			return
		end
	end
	C.OnCanceled(sent.id)
end

-- The button's click: the auction it names, if its row still says to
-- cancel it. The one place that cancels.
function C.Click()
	local e = C.next
	if C.sent or not e then return false end
	local stands = false
	for _, a in ipairs(owned()) do
		if listed(a) and a.auctionID == e.id then stands = judged(a) == "cancel" end
	end
	if not stands then
		if ns.Queue.CheckFresh() then C.Show() else again() end
		return false
	end
	local sent = { id = e.id, n = e.n, name = e.name, gold = e.gold }
	C.sent, C.note = sent, nil
	C_AuctionHouse.CancelAuction(e.id)
	C.Show()
	if C.sent == sent and C_Timer and C_Timer.After then C_Timer.After(C.ANSWER, function() ns.Safe(noAnswer, sent) end) end
	return true
end

-- An auction cancelled, by this button or the game's own.
function C.OnCanceled(id)
	id = tonumber(id) or 0
	local sent = C.sent
	local ours = sent ~= nil and (id == 0 or id == sent.id)
	if ours then id = sent.id end
	if id == 0 or C.gone[id] then return end
	C.gone[id], C.done = true, C.done + 1
	if ours then C.sent, C.note = nil, nil end
	-- (Searched again only between two clicks, never under one.)
	if ours and not ns.Queue.CheckFresh() and not ns.Queue.CheckIncomplete() then again() end
	C.Show()
	-- The last one: what to do now, once in the middle of the screen too.
	if ours and not ns.Queue.Searching() and C.state and #C.state.cancel == 0 then
		ns.Flash((C.Words({ owned = 0, cancel = {}, wait = 0, bids = 0, cost = 0 })) .. ".")
	end
end

-- The game's refusal of the cancel sent: the button comes back, the
-- auction refused after the others. (An error about a post or a bid says
-- nothing of it.)
function C.OnError(code)
	local sent = C.sent
	if not sent or not ns.Auctions.ErrorFits(code, "cancel") then return end
	C.sent = nil
	C.refused[sent.id] = (C.refused[sent.id] or 0) + 1
	local U = AuctionHouseUtil
	local ok, why = pcall(function() return U.GetErrorText(code) end)
	why = ok and type(why) == "string" and why ~= "" and not ns.Secret(why) and why or nil
	C.note = why and string.format(T("%s: non annullata (%s)", "%s: not cancelled (%s)"), sent.name, why)
		or string.format(T("%s: il gioco non l'ha annullata", "%s: the game did not cancel it"), sent.name)
	C.Show()
end

ns.On("AUCTION_CANCELED", function(_, id) ns.Safe(C.OnCanceled, id) end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code) ns.Safe(C.OnError, code) end)
-- Your auctions listed again (a post, a sale, a cancel): once for the
-- updates that come together, and only where it can be seen.
ns.On("OWNED_AUCTIONS_UPDATED", function()
	if C.button then ns.Debounce("cancelline", 0.1, C.Show) end
end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	reset()
	C.Show()
end)
