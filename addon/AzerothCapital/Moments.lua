-- Azeroth Capital — two things done where the player already is, that would
-- take a search or cost gold:
--
--   * a merchant: a thing just sold there that the auction house pays far
--     more for is said while it can still be bought back (P.Sold);
--   * the bank: what lies there and sells comes to the bags with one click
--     (P.Idle, P.TakeIdle).
--
-- Nothing else speaks here: no value of each thing looted, no sum of what
-- the bags hold. Nothing is sold, bought or posted either.

local _, ns = ...
local P = {}
ns.Moments = P
local function T(it, en) return ns.T(it, en) end
local function num(v) return tonumber(v) or 0 end

-- What is worth a word for the gold this player has: a twentieth of it,
-- from five silver up to one gold.
P.LEAST, P.MOST, P.SHARE = 500, 10000, 20
function P.Worth()
	return math.max(P.LEAST, math.min(P.MOST, num(GetMoney and GetMoney()) / P.SHARE))
end

-- What some units would net at the auction house (Guard.lua G.Outlet), when
-- that is where they go; nil for anything else, a piece of gear «of the …»
-- among it (its price is another's). Second value: its price is to be
-- checked (Home.lua H.Doubt); third: the whole valuation.
function P.AtAuction(itemID, qty, link, bound)
	local G, H = ns.Guard, ns.Home
	if not (itemID and G and G.Outlet) or bound or link and ns.VariantFromLink(link) ~= "" then return nil end
	local v = G.Outlet(itemID, { qty = qty })
	if not (v and v.outlet == "auction" and num(v.auction) > 0) then return nil, nil, v end
	return v.auction, H and H.Doubt and H.Doubt(itemID, v.auction, num(v.merchant), v.ask, v.sold, true) or nil, v
end

-- -------------------------------------------------------------- a merchant

-- What the merchant can still give back: { [key] = { n (lines alike), i,
-- link, qty, price, bound } }.
local function buyback()
	local out = {}
	local count = type(GetNumBuybackItems) == "function" and num(GetNumBuybackItems()) or 0
	for k = 1, type(GetBuybackItemInfo) == "function" and type(GetBuybackItemLink) == "function" and count or 0 do
		local link = GetBuybackItemLink(k)
		local _, _, price, qty, _, _, bound = GetBuybackItemInfo(k)
		local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
		if id then
			local key = table.concat({ link, num(qty), num(price) }, "|")
			out[key] = out[key] or { n = 0, i = id, link = link, qty = math.max(1, num(qty)), price = num(price), bound = bound and true or false }
			out[key].n = out[key].n + 1
		end
	end
	return out
end

-- Sold here a moment ago and worth far more at the auction house: said while
-- the merchant still gives it back. A price to check (few buy it) counts
-- when it is P.FAR times what the merchant paid, and is said as what is
-- asked: to look before it is gone costs nothing. `before`, `now`: the
-- merchant's list.
P.FAR = 5
function P.Sold(before, now)
	local best
	for key, e in pairs(now) do
		if e.n > num(before[key] and before[key].n) then
			local gold, doubt, v = P.AtAuction(e.i, e.qty, e.link, e.bound)
			local lost = gold and (not doubt or gold >= e.price * P.FAR) and gold - e.price or 0
			if lost >= P.Worth() and (not best or lost > best.lost) then best = { e = e, gold = doubt and v.ask * e.qty or gold, lost = lost, doubt = doubt } end
		end
	end
	if not best then return nil end
	local e = best.e
	local name = (e.qty > 1 and (e.qty .. " × ") or "") .. ns.Plain(e.link:match("%[(.-)%]") or "#" .. e.i)
	local tab = type(BUYBACK) == "string" and BUYBACK or T("Riacquista", "Buyback")
	local text = best.doubt and T("%s: venduto qui per %s, all'asta lo chiedono a %s. Lo riprendi dalla scheda «%s».", "%s: sold here for %s, asked at %s at auction. Take it back from the \"%s\" tab.")
		or T("%s: venduto qui per %s, all'asta rende circa %s. Lo riprendi dalla scheda «%s».", "%s: sold here for %s, the auction house brings about %s. Take it back from the \"%s\" tab.")
	ns.Notify("alert", string.format(text, name, ns.Coins(e.price), ns.Coins(best.gold), tab), { key = "buyback:" .. e.i, urgent = true, sound = ns.db and ns.db.settings.alertSound ~= false,
		short = string.format(T("%s: all'asta vale %s, riprendilo (%s)", "%s: worth %s at auction, take it back (%s)"), name, ns.Coins(best.gold), tab) })
	return best
end

local had
local function checkSold()
	if not (had and ns.Guard and ns.Guard.Enabled()) then return end
	local before = had
	had = buyback()
	P.Sold(before, had)
end

ns.On("MERCHANT_SHOW", function() had = buyback() end)
ns.On("MERCHANT_CLOSED", function() had = nil end)
for _, event in ipairs({ "MERCHANT_UPDATE", "BAG_UPDATE_DELAYED" }) do
	ns.On(event, function() if had then ns.Debounce("moments.sold", 0.3, checkSold) end end)
end

-- ---------------------------------------------------------------- the bank

-- What lies in the bank and sells: { { i, n, gold, name, hand (only the
-- player's own click may take it) }, … } the most gold first, and the sum.
-- Nothing bound, kept, worth more disenchanted to this character, or needed
-- by a profession, a raid night, a quest or the plan.
function P.Idle()
	local E, N, A = ns.Errands, ns.Native, ns.NativeAuction
	local out, sum = {}, 0
	if not (C_Container and ns.BankIDs and N and ns.Guard) then return out, sum end
	local skip = {}
	for _, id in ipairs(A and A.KeptItems and A.KeptItems() or {}) do skip[id] = true end
	for id in pairs(ns.Never and ns.Never.Items() or {}) do skip[id] = true end
	for id in pairs(ns.Disenchant and ns.Disenchant.Held and ns.Disenchant.Held() or {}) do skip[id] = true end
	for _, e in ipairs(E.BankNeeds()) do if not e.idle then skip[e.i] = true end end
	local sets = ns.AppData() and ns.Sets and ns.Sets.Current and ns.Sets.Current() or nil
	local bags, count, order = {}, {}, {}
	for _, bag in ipairs(ns.BagIDs and ns.BagIDs() or {}) do bags[bag] = true end
	for _, bag in ipairs(ns.BankIDs()) do
		for slot = 1, not bags[bag] and num(C_Container.GetContainerNumSlots(bag)) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local id = info and info.itemID
			if id and not skip[id] and not info.isBound and ns.VariantFromLink(info.hyperlink) == "" then
				if not count[id] then order[#order + 1] = id end
				count[id] = num(count[id]) + math.max(1, num(info.stackCount))
			end
		end
	end
	local needed = N.NeededNow()
	for _, id in ipairs(order) do
		local free = not N.Needs(id, needed) and not (sets and ns.Sets.ReagentHead(sets, id)) and N.Spare(id, count[id]) or 0
		if free > 0 and ns.Disenchant and ns.Disenchant.Rather and ns.Disenchant.Rather(id) then free = 0 end
		local gold, doubt
		if free > 0 then gold, doubt = P.AtAuction(id, free) end
		if gold and not doubt then
			out[#out + 1] = { i = id, n = free, gold = gold, name = ns.Plain(ns.Items and ns.Items.Name(id) or "#" .. id), hand = E.Usable(id) or nil }
			sum = sum + gold
		end
	end
	table.sort(out, function(a, b)
		if a.gold ~= b.gold then return a.gold > b.gold end
		return a.i < b.i
	end)
	return out, math.floor(sum + 0.5)
end

-- The player closed the bank's panel: it comes back once there is half as
-- much again in the bank.
P.GROWN = 1.5
function P.BankWanted(sum)
	local c = ns.Char and ns.Char()
	if not ns.Errands.AutoOn("bank") or sum < P.Worth() then return false end
	return sum >= num(c and c.idleSeen) * P.GROWN
end

local function closed()
	local c = ns.Char and ns.Char()
	if c and P.idleSum then c.idleSeen = P.idleSum end
	if P.bankFrame then P.bankFrame:Hide() end
end

-- Takes what sells from the bank (Errands.lua moves it, a stack at a time).
function P.TakeIdle()
	local E = ns.Errands
	if E.bankRunning then return E.ToggleBank() end
	local want = {}
	local bags = C_Item and C_Item.GetItemCount
	for _, e in ipairs(P.idle or {}) do if not e.hand then want[e.i] = num(bags and bags(e.i, false)) + e.n end end
	if next(want) == nil then return false end
	if P.bankFrame then P.bankFrame:Hide() end
	return E.TakeToSell(want)
end

-- The panel beside the bank: «Ferme qui: circa 24g 64s». After the errand
-- that takes what the plan needs, and never with its panel.
function P.RefreshBank()
	local E = ns.Errands
	if not E.atBank or E.bankRunning or E.idle or E.bankFrame and E.bankFrame:IsShown() then
		if P.bankFrame then P.bankFrame:Hide() end
		return nil
	end
	local rows, sum = P.Idle()
	P.idle, P.idleSum = rows, sum
	if not P.BankWanted(sum) then
		if P.bankFrame then P.bankFrame:Hide() end
		return nil
	end
	local f = P.bankFrame
	if not f then
		f = E.Panel("AzerothCapitalIdlePanel", T("Fermo in banca", "Lying in the bank"), P.TakeIdle, "bank", "bankIdle")
		P.bankFrame = f
		f.close:SetScript("OnClick", function() ns.Safe(closed) end)
	end
	local lines, byHand = { string.format(T("Si vende per circa %s", "Sells for about %s"), ns.Coins(sum)) }, 0
	local shown = #rows == 5 and 5 or 4 -- (one is named, not counted)
	for k, e in ipairs(rows) do
		if e.hand then byHand = byHand + 1 end
		if k <= shown then lines[#lines + 1] = string.format("%d× %s · %s", e.n, e.name, ns.Coins(e.gold)) end
	end
	if #rows > shown then lines[#lines + 1] = string.format(T("+%d altri", "+%d more"), #rows - shown) end
	E.SetLines(f, lines)
	f.status:SetText(byHand > 0 and T("Pozioni e simili: clic destro su ognuna.", "Potions and the like: right-click each one.") or "")
	f.button:SetText(T("Prendi per vendere", "Take it to sell"))
	if byHand < #rows then f.button:Show() else f.button:Hide() end
	E.ShowPanel(f, "bank", true)
	return rows
end
local function bankSoon() ns.Debounce("moments.bank", 0.6, P.RefreshBank) end
ns.On("BANKFRAME_OPENED", bankSoon)
ns.On("BAG_UPDATE_DELAYED", function() if ns.Errands.atBank then bankSoon() end end)
ns.On("BANKFRAME_CLOSED", function()
	ns.Errands.idle = nil
	if P.bankFrame then P.bankFrame:Hide() end
end)
