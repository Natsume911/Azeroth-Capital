-- The guard against buying half a recipe. Every place the addon suggests a
-- purchase is read in several states of the player (enough gold for the
-- whole plan, for one set, for none; a reagent of a set missing from the
-- scan; the game's search finding less than the scan; reagents already in
-- the bags; a plan made for another character), and two rules must hold
-- for everything a place suggests at once:
--
--   gold   it never costs more than the player's gold less the plan's
--          reserve (each unit at the cheapest the house shows within its
--          ceiling, the ceiling when nothing tells, a merchant's at its
--          price);
--   sets   no reagent is suggested unless every other reagent of the same
--          craft batch is held, suggested too, or bought from a merchant
--          the plan names: the units suggested and held make whole crafts,
--          none left over. Nor more than the house shows on sale within
--          the ceiling.
--
-- The places: the chips over the auction house's search, the quantity the
-- buy page gets, the tooltip's first line, the Next step key, the Buy list
-- they read (AuctionQueue.lua), Auctionator's shopping list and its
-- Shopping tab (the strip's one button with Auctionator), the merchant's
-- errand, and the plan's list the terminal and /ac shop print.
-- They must also agree on every quantity.
--
--   cd addon/tests && lua5.1 test_never_half_recipe.lua

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local W = dofile("sets_world.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.basket = false -- the strip, without the list beside the window (test_basket.lua)
AzerothCapitalDB.settings.autoScan = false
local A, Q = ns.NativeAuction, ns.Queue
local ah = mock.installBlizzardFrames()
ah:Show()
mock.fire("AUCTION_HOUSE_SHOW")

local NAMES = { Firebloom = W.FIREBLOOM, ["Fire Oil"] = W.FIRE_OIL, Gromsblood = W.GROMSBLOOD, ["Crystal Vial"] = W.VIAL, ["Flying Tiger Goggles"] = W.GOGGLES }
local ITEMS = { W.FIREBLOOM, W.FIRE_OIL, W.VIAL, W.GROMSBLOOD, W.GOGGLES }

local function add(got, item, n)
	if (tonumber(n) or 0) > 0 then got[item] = (got[item] or 0) + n end
end

-- ------------------------------------------------------------ the places

local SOURCES = {}

SOURCES[#SOURCES + 1] = { name = "the chips over the search", read = function()
	A.RefreshChips()
	local got = {}
	for _, b in ipairs(A.bar.chips) do
		if b:IsShown() and b.entry then add(got, b.entry.i, b.entry.need) end
	end
	local more = A.bar.more
	if more and more:IsShown() then
		for _, e in ipairs(more.rest) do add(got, e.i, e.need) end
	end
	return got
end }

SOURCES[#SOURCES + 1] = { name = "the buy page's quantity", read = function()
	local got = {}
	for _, e in ipairs((A.Lines())) do
		A.Search(e)
		local page = ah.CommoditiesBuyFrame
		if page.shown and page.itemID == e.i then
			add(got, e.i, page.BuyDisplay.QuantityInput.value)
		else
			add(got, e.i, e.need) -- not a commodity: the line itself
		end
	end
	return got
end }

SOURCES[#SOURCES + 1] = { name = "the tooltip's first line", merchant = true, read = function()
	local got = {}
	for _, id in ipairs(ITEMS) do
		local t = mock.newTooltip()
		mock.tooltipHooks[1](t, { id = id })
		local first = t.lines[1] or ""
		add(got, id, tonumber(first:match("^Compra fino a (%d+)") or first:match("^Compra (%d+)")))
	end
	return got
end }

SOURCES[#SOURCES + 1] = { name = "the Next step key", read = function()
	local got, seen = {}, {}
	ah.CommoditiesBuyFrame.shown, A.lastChip = false, nil
	for _ = 1, 12 do
		local did = ns.NextAction()
		local item = ah.selected
		if did ~= "search" or seen[item] then break end
		seen[item] = true
		local page = ah.CommoditiesBuyFrame
		local line = A.Line(item)
		add(got, item, (page.shown and page.itemID == item) and page.BuyDisplay.QuantityInput.value or (line and line.need))
	end
	return got
end }

SOURCES[#SOURCES + 1] = { name = "the Buy list", read = function()
	local got = {}
	for _, e in ipairs(Q.BuyList()) do add(got, e.i, e.need) end
	return got
end }

local lists = {}
Auctionator = { API = { v1 = {
	ConvertToSearchString = function(_, t)
		return table.concat({ '"' .. t.searchString .. '"', "", "", "", "", "", "", "", "", t.maxPrice and tostring(t.maxPrice) or "", "", "#", "", t.quantity and tostring(t.quantity) or "" }, ";")
	end,
	CreateShoppingList = function(_, name, terms) lists[name] = terms end,
} } }
SOURCES[#SOURCES + 1] = { name = "Auctionator's shopping list", read = function()
	local shop, deals = ns.Auctionator.Lists(Auctionator.API.v1)
	local got = {}
	for _, list in ipairs({ shop, deals }) do
		for _, term in ipairs(list) do
			local name, quantity = term:match('^"(.-)";.*;(%d*)$')
			add(got, NAMES[name], tonumber(quantity))
		end
	end
	return got
end }

-- Auctionator's Shopping tab at the auction house: the strip's one button
-- (and the key's buy step) search the same list there.
SOURCES[#SOURCES + 1] = { name = "Auctionator's Shopping tab (the strip's button)", read = function()
	local got, byName = {}, {}
	for name, item in pairs(NAMES) do byName[item] = name end
	local savedName = C_Item.GetItemNameByID
	C_Item.GetItemNameByID = function(id) return byName[id] end
	Auctionator.API.v1.MultiSearchAdvanced = function(_, terms)
		for _, t in ipairs(terms) do add(got, NAMES[t.searchString], t.quantity) end
	end
	A.shopped = nil
	A.RefreshChips()
	local b = A.special.auctionator
	if b and b:IsShown() then b:Click() end
	Auctionator.API.v1.MultiSearchAdvanced = nil
	C_Item.GetItemNameByID = savedName
	A.shopped = nil
	A.RefreshChips()
	return got
end }

-- The merchant: its list, with what the chips suggest at the same moment.
SOURCES[#SOURCES + 1] = { name = "the merchant's errand (with the chips)", merchant = true, read = function()
	mock.merchant[#mock.merchant + 1] = { itemID = W.VIAL, price = W.VIAL_PRICE, stackCount = 1, numAvailable = -1 }
	local got = SOURCES[1].read()
	for _, e in ipairs(ns.Errands.VendorList()) do add(got, e.i, e.need) end
	table.remove(mock.merchant)
	return got
end }

SOURCES[#SOURCES + 1] = { name = "the plan's list (terminal, /ac shop)", merchant = true, noDeals = true, read = function()
	local got = {}
	for _, e in ipairs(ns.Sets.All(ns.Sets.Compute())) do add(got, e.i, e.need) end
	return got
end }

-- ------------------------------------------------------------- the rules

-- `merchant`: the place suggests the merchant's reagents too (they count
-- as any other reagent); otherwise they are the merchant's the plan names.
local function never_half_a_recipe(state, o, source, got)
	local label = state .. " · " .. source.name
	-- gold
	local spendable = math.max(0, mock.player.money - W.KEPT)
	local cost = 0
	for item, n in pairs(got) do
		local c, onSale = W.cost(mock, o, item, n)
		cost = cost + c
		if item ~= W.VIAL then
			check(n <= onSale, label .. ": " .. n .. " of item " .. item .. " suggested, " .. onSale .. " on sale within the ceiling")
		end
	end
	check(cost <= spendable, label .. ": suggests " .. cost .. " copper at once, the gold less the reserve is " .. spendable)
	-- sets
	local held = o.bags or {}
	local pool, used = {}, {}
	for item, n in pairs(got) do pool[item] = (pool[item] or 0) + n end
	for item, n in pairs(held) do pool[item] = (pool[item] or 0) + n end
	local merchant = function(r) return r.v and not source.merchant end
	for _, k in ipairs(AzerothCapitalAppData.crafts) do
		local crafts = k.n
		for _, r in ipairs(k.r) do
			if not merchant(r) then crafts = math.min(crafts, math.floor((pool[r.i] or 0) / r.n)) end
		end
		for _, r in ipairs(k.r) do
			if not merchant(r) then
				pool[r.i] = (pool[r.i] or 0) - crafts * r.n
				used[r.i] = (used[r.i] or 0) + crafts * r.n
			end
		end
	end
	for item, n in pairs(got) do
		if item ~= W.GOGGLES and (item ~= W.VIAL or source.merchant) then
			-- What is left once whole crafts are made: only held units may be.
			local spare = math.max(0, (held[item] or 0) - (used[item] or 0))
			check(pool[item] <= spare, label .. ": " .. n .. " of item " .. item .. " suggested, " .. (pool[item] - spare) .. " of them make no whole craft")
		end
	end
end

local STATES = {
	{ "enough gold for the whole plan", {} },
	{ "gold for one set, not two", { money = W.KEPT + 1500 } },
	{ "gold for no set", { money = W.KEPT + 500 } },
	{ "a set's reagent missing from the scan", { gone = { W.FIRE_OIL } } },
	{ "the game's search finds less than the scan", { live = { [W.FIRE_OIL] = { { unitPrice = 280, quantity = 7, numOwnerItems = 0 }, { unitPrice = 900, quantity = 400, numOwnerItems = 0 } } } } },
	{ "reagents already in the bags", { bags = { [W.FIREBLOOM] = 60, [W.GROMSBLOOD] = 10 } } },
	{ "a little gold and a few reagents held", { money = W.KEPT + 2000, bags = { [W.FIREBLOOM] = 3, [W.GROMSBLOOD] = 1 } } },
	{ "a plan made with another character's gold", { who = "Player-1-OTHER" } },
}

for _, s in ipairs(STATES) do
	local state, o = s[1], s[2]
	W.state(mock, ns, o)
	for item, rows in pairs(o.live or {}) do mock.commodityResults[item] = rows end
	local first
	for _, source in ipairs(SOURCES) do
		local got = source.read()
		never_half_a_recipe(state, o, source, got)
		-- Every place says the same quantities of the plan's reagents
		-- (the merchant's are said by those that suggest them).
		first = first or got
		for _, item in ipairs({ W.FIREBLOOM, W.FIRE_OIL, W.GROMSBLOOD, W.GOGGLES }) do
			if not (source.noDeals and item == W.GOGGLES) then
				check((got[item] or 0) == (first[item] or 0), state .. " · " .. source.name .. ": " .. (got[item] or 0) .. " of item " .. item .. ", the chips say " .. (first[item] or 0))
			end
		end
		if source.merchant then
			local vials = 0
			for _, e in ipairs(ns.Sets.Compute().lines) do if e.i == W.VIAL then vials = e.need end end
			check((got[W.VIAL] or 0) == vials, state .. " · " .. source.name .. ": " .. (got[W.VIAL] or 0) .. " vials, the sets' " .. vials)
		end
		-- Not a vacuous guard: with gold for everything every place
		-- suggests the whole plan; with gold for nothing, none of it.
		if state == "enough gold for the whole plan" then
			check((got[W.FIREBLOOM] or 0) == 80 and (got[W.FIRE_OIL] or 0) == 60 and (got[W.GROMSBLOOD] or 0) == 20, state .. " · " .. source.name .. ": the whole plan")
		elseif state == "gold for no set" then
			check(next(got) == nil, state .. " · " .. source.name .. ": nothing at all")
		elseif state == "a plan made with another character's gold" then
			check(not (got[W.FIREBLOOM] or got[W.FIRE_OIL] or got[W.GROMSBLOOD] or got[W.VIAL]), state .. " · " .. source.name .. ": none of the plan")
		end
	end
end

ah:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")
check(#mock.violations == 0, "nothing bought by the addon: the game's buttons buy")
check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. ((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].m or ""))

io.write(string.format("never half a recipe: %d passed, %d failed (%d places × %d states)\n", passed, failures, #SOURCES, #STATES))
os.exit(failures == 0 and 0 or 1)
