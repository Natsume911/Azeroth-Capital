-- Tests of "we say what to buy, Auctionator does it": the bridge to
-- Auctionator's Shopping tab (Auctionator.lua A.Shop), the profession
-- window's «Buy the materials» (NativeCraft.lua, Sets.lua S.ForRecipe),
-- the strip over the auction house's search on one recipe or as one
-- Auctionator button (NativeAuction.lua), the Next step key serving the
-- side you are on, and the undercut labels that say what to do. Against
-- the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_shop.lua
--
-- The world: sets_world.lua (Elixir of Greater Firepower ×20: 3 Firebloom,
-- 1 Crystal Vial from a merchant, 3 Fire Oil; Elixir of Brute Force ×10).
-- Auctionator's API is a stand-in that records what it is asked and checks
-- what its public API checks (MultiSearch.lua's contract). The mock fails
-- any purchase, post or cancel the addon would make by itself.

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
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end
local function joined(t) return table.concat(t or {}, "\n") end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.basket = false -- the strip, without the list beside the window (test_basket.lua)
AzerothCapitalDB.settings.autoScan = false
local A, K, S, Au, N = ns.NativeAuction, ns.NativeCraft, ns.Sets, ns.Auctionator, ns.Native
local ah, prof = mock.installBlizzardFrames()

-- The names the game client gives (an Italian client's own: what its
-- auction house searches), not the app's.
local CLIENT = { [W.FIREBLOOM] = "Fiordifuoco", [W.FIRE_OIL] = "Olio di fuoco", [W.GROMSBLOOD] = "Sanguegrom", [W.VIAL] = "Fiala di cristallo", [W.GOGGLES] = "Occhiali della tigre" }
C_Item.GetItemNameByID = function(id) return CLIENT[id] end

-- ------------------------------------------------ Auctionator's API, a stand-in
-- MultiSearchAdvanced(callerID, terms) as its public API documents it:
-- string keys, number/string/boolean values; a value wrapped in double
-- quotes or holding ; or ^ is refused with an error.
local asked = {}
local function auctionator(withSearch)
	local v1 = {
		ConvertToSearchString = function(_, t) return '"' .. t.searchString .. '"' end,
		CreateShoppingList = function() end,
	}
	if withSearch then
		v1.MultiSearchAdvanced = function(caller, terms)
			for i, t in ipairs(terms) do
				if type(t.searchString) ~= "string" then error("search term " .. i .. " must have searchString key") end
				for k, v in pairs(t) do
					if type(k) ~= "string" or not (type(v) == "number" or type(v) == "string" or type(v) == "boolean") then error("Bad search term " .. i) end
					if type(v) == "string" and (v:match('^".*"$') or v:match("[;^]")) then error("Search term " .. i .. " key " .. k .. " contains ; or ^ or is wrapped in \"") end
				end
			end
			asked[#asked + 1] = { caller = caller, terms = terms }
		end
	end
	Auctionator = { API = { v1 = v1 } }
	mock.addons.Auctionator = true
end
local function noAuctionator() Auctionator, mock.addons.Auctionator = nil, nil end
local function termOf(call, name)
	for _, t in ipairs(call and call.terms or {}) do if t.searchString == name then return t end end
	return nil
end
local function lastFlash() return mock.onScreen[#mock.onScreen] or "" end

-- =====================================================================
-- 1. The bridge
-- =====================================================================
W.state(mock, ns, {})
do
	auctionator(true)
	check(not Au.CanShop(), "the auction house closed: Auctionator's Shopping tab cannot search")
	local r = Au.Shop({ { i = W.FIREBLOOM, need = 10, max = 110 } })
	check(not r.ok and r.err == "closed" and #asked == 0, "closed: nothing asked of Auctionator")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	check(Au.CanShop(), "open, with an Auctionator that offers the search: it can")
	-- Our lines in either shape; one name not loaded yet, one Auctionator
	-- refuses.
	CLIENT[777001], CLIENT[777002] = nil, "Pozione; forte"
	mock.loadRequests = {}
	mock.onScreen = {}
	r = Au.Shop({
		{ i = W.FIREBLOOM, need = 80, max = 110, name = "Firebloom" },
		{ item = W.FIRE_OIL, quantity = 60, ceiling = 300 },
		{ i = 777001, need = 2, max = 500, name = "Mystery" },
		{ i = 777002, need = 1, max = 100, name = "Semicolon" },
		{ i = W.GROMSBLOOD, need = 0, max = 400 },
	}, "per 20 × Elixir of Greater Firepower")
	local call = asked[#asked]
	check(r.ok and #asked == 1 and call.caller == "AzerothCapital", "one search, under our caller name")
	local fb, oil = termOf(call, "Fiordifuoco"), termOf(call, "Olio di fuoco")
	check(fb and fb.isExact == true and fb.quantity == 80 and fb.maxPrice == 110, "the client's own name, exact, the quantity and the most to pay in copper: " .. tostring(fb and fb.quantity))
	check(oil and oil.quantity == 60 and oil.maxPrice == 300 and #call.terms == 2, "the other shape too; a line with nothing to buy is left out: " .. #call.terms)
	check(not termOf(call, "Firebloom"), "never the app's name: the client's searches its own language")
	check(#r.skipped == 2 and r.skipped[1].i == 777001 and r.skipped[1].why == "loading" and r.skipped[2].why == "characters", "what was not searched, and why")
	check(mock.loadRequests[1] == 777001, "the name not loaded yet is asked for")
	-- (Too long for the middle of the screen: whole in the chat too.)
	local said = mock.printed[#mock.printed] or ""
	check(has(lastFlash(), "Auctionator cerca 2 righe per 20 × Elixir of Greater Firepower: compri coi suoi pulsanti.") and has(said, "Non cercati: Mystery (il gioco non ha ancora caricato il nome")
		and has(said, "Semicolon (Auctionator non accetta il nome"), "said where the player looks: " .. said)
	check(AzerothCapitalDB.auctionatorShop and AzerothCapitalDB.auctionatorShop.searched == 2 and AzerothCapitalDB.auctionatorShop.skipped == 2, "kept for the self-test")
	-- A name Auctionator refuses: what was said points at the list over
	-- the game's search, so it is back for the rest of the visit (the
	-- chips, not the one button) and every search goes there.
	local function visit()
		ah:Hide()
		mock.fire("AUCTION_HOUSE_CLOSED")
		ah:Show()
		mock.fire("AUCTION_HOUSE_SHOW")
	end
	check(not Au.CanShop() and A.bar.chips[1]:IsShown() and not (A.special.auctionator and A.special.auctionator:IsShown()), "a name refused: the chips back for this visit")
	visit()
	check(Au.CanShop() and A.special.auctionator:IsShown() and not A.bar.chips[1]:IsShown(), "a new visit: Auctionator's button again")
	-- Auctionator refuses: its error is caught, the game goes on.
	local saved = Auctionator.API.v1.MultiSearchAdvanced
	Auctionator.API.v1.MultiSearchAdvanced = function() error("Auction house is not open") end
	local errors = #(AzerothCapitalDB.errors or {})
	local ok, res = pcall(Au.Shop, { { i = W.FIREBLOOM, need = 1, max = 110 } })
	check(ok and res and not res.ok and has(res.err, "Auction house is not open") and has(AzerothCapitalDB.auctionatorShop.err, "not open"), "an error inside Auctionator is caught, never raised: " .. tostring(res and res.err))
	check(#(AzerothCapitalDB.errors or {}) == errors and has(lastFlash(), "Auctionator non ha accettato la ricerca"), "and said, not recorded as ours")
	check(not Au.CanShop() and A.bar.chips[1]:IsShown() and not A.special.auctionator:IsShown(), "and the list it points at is there: the chips back for the visit")
	Auctionator.API.v1.MultiSearchAdvanced = saved
	-- An Auctionator without the search (an older release): not offered.
	visit()
	auctionator(false)
	check(not Au.CanShop(), "an Auctionator without MultiSearchAdvanced: the game's own window, as before")
	-- In English.
	auctionator(true)
	ns.SetLanguage("en")
	Au.Shop({ { i = W.FIREBLOOM, need = 3, max = 110 } }, "for 1 × Elixir")
	check(has(lastFlash(), "Auctionator searches 1 line for 1 × Elixir: you buy with its buttons."), "in English: " .. lastFlash())
	ns.SetLanguage("it")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	asked = {}
	noAuctionator()
end

-- =====================================================================
-- 2. «Buy the materials» in the profession window
-- =====================================================================
local page, form, box = prof.CraftingPage, prof.CraftingPage.SchematicForm, prof.CraftingPage.CreateMultipleInputBox
prof:Show()
mock.fire("TRADE_SKILL_SHOW")
check(N.by["craft:buy"].state == "attached", "the button attaches to the game's recipe pane: " .. tostring(N.by["craft:buy"].why))
local button = K.buy and K.buy.button
local function pick(spell)
	page:SelectRecipe({ recipeID = spell })
	return K.buy.state
end
-- The number beside the button, moved a press at a time to `n`.
local function many(n)
	for _ = 1, 60 do
		local now = K.buy.state.set.crafts
		if now == n then break end
		local a = now < n and K.buy.more or K.buy.less
		rawget(a, "OnMouseDown")(a, "LeftButton")
		rawget(a, "OnMouseUp")(a, "LeftButton")
	end
	return K.buy.state.set.crafts
end
-- A recipe outside the plan, as the profession window read it.
local GIANTS, OGRE = 50001, 50002
ns.db.schematics[GIANTS] = { name = "Elixir of Giants", prof = "Alchemy", out = 9206, min = 1, max = 1, r = { { W.GROMSBLOOD, 2 }, { W.FIREBLOOM, 1 } } }
ns.db.schematics[OGRE] = { name = "Ogre's Strength", prof = "Alchemy", out = 9207, min = 1, max = 1, r = { { W.GROMSBLOOD, 1 }, { 777003, 2 } } }

-- How many crafts: the plan's, the path's stretch, the player's.
W.state(mock, ns, {})
do
	local n, from = K.Crafts(W.ELIXIR)
	check(n == 20 and from == "plan", "a planned recipe: the plan's crafts left: " .. n .. " " .. from)
	box.value = 4
	n, from = K.Crafts(GIANTS)
	check(n == 1 and from == "one", "any other recipe, and nothing says how many: one, whatever the game's own box allows with what the bags hold: " .. n .. " " .. from)
	-- The path's stretch: its crafts, and its ceilings (a tenth over the
	-- path's price, Leveling.lua L.Shopping).
	local C = ns.CraftQueue
	local savedStep, savedInfo = C.PathStep, C_TradeSkillUI.GetBaseProfessionInfo
	C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 200, maxSkillLevel = 225 } end
	local row = { kind = "c", share = 1, crafts = 7, from = 200, to = 210,
		step = { id = GIANTS, x = 7, m = { { W.GROMSBLOOD, 14, 0, 14, 0, 0, "auction", 0, "Gromsblood" }, { W.FIREBLOOM, 7, 0, 7, 0, 0, "auction", 0, "Firebloom" } } } }
	local path = { buy = { { W.GROMSBLOOD, 10, 0, 3500 }, { W.FIREBLOOM, 10, 0, 1000 } } }
	C.PathStep = function() return { spell = GIANTS, name = "Elixir of Giants", crafts = 7, n = 0, ready = 0, known = true, row = row, path = path } end
	n, from = K.Crafts(GIANTS)
	check(n == 7 and from == "path", "the path's recipe: its stretch: " .. n .. " " .. from)
	local r = K.Set(GIANTS)
	local grom
	for _, g in ipairs(r.reagents) do if g.i == W.GROMSBLOOD then grom = g end end
	-- Firebloom has a line in the plan: the plan's ceiling stands.
	check(grom and grom.from == "plan" and grom.max == 400, "a reagent the plan buys: the plan's most to pay")
	local saveShop = AzerothCapitalAppData.shopping
	AzerothCapitalAppData.shopping = {}
	r = K.Set(GIANTS)
	for _, g in ipairs(r.reagents) do if g.i == W.GROMSBLOOD then grom = g end end
	check(grom.from == "path" and grom.max == 386 and r.fit == 7, "one the plan does not buy: the path's (350 a tenth over, 386): " .. tostring(grom.max) .. " " .. tostring(grom.from) .. " " .. r.fit)
	C.PathStep, C_TradeSkillUI.GetBaseProfessionInfo = savedStep, savedInfo
	-- Neither the plan nor the path: a tenth over its price at this house
	-- (the path's own rule), and a merchant's reagent by the merchants
	-- visited.
	pick(GIANTS)
	check(many(4) == 4, "moved to four")
	r = K.Set(GIANTS)
	for _, g in ipairs(r.reagents) do if g.i == W.GROMSBLOOD then grom = g end end
	local value = select(2, ns.Guard.Ask(W.GROMSBLOOD))
	check(grom.from == "price" and grom.max == ns.Leveling.Ceiling(value) and r.crafts == 4 and r.from == "chosen", "as many as the player says: today's price plus a tenth: " .. tostring(grom.max))
	local savedVendor = ns.VendorBuyPrice
	ns.VendorBuyPrice = function(id) if id == W.VIAL then return 20 end return savedVendor(id) end
	ns.db.schematics[50003] = { name = "Mixture", prof = "Alchemy", out = 9208, min = 1, max = 1, r = { { W.VIAL, 1 }, { W.GROMSBLOOD, 1 } } }
	r = K.Set(50003)
	check(#r.merchant == 1 and r.merchant[1].i == W.VIAL and r.merchant[1].max == 20 and #r.lines == 1 and r.lines[1].i == W.GROMSBLOOD, "a merchant sells the vial: from the merchant, not at auction")
	ns.VendorBuyPrice = savedVendor
	AzerothCapitalAppData.shopping = saveShop
end

-- What to buy: the need less what is held, complete sets only, the
-- merchant's apart.
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 30 } })
do
	local st = pick(W.ELIXIR)
	local r = st.set
	local need = {}
	for _, e in ipairs(r.lines) do need[e.i] = e.need end
	check(r.crafts == 20 and r.fit == 20 and need[W.FIREBLOOM] == 30 and need[W.FIRE_OIL] == 60, "20 crafts: 60 Firebloom less the 30 held, 60 Fire Oil")
	check(need[W.VIAL] == nil and #r.merchant == 1 and r.merchant[1].i == W.VIAL and r.merchant[1].need == 20, "the merchant's vials are not on the auction house's list")
	check(button:IsShown() and button:IsEnabled() and st.level == "closed" and st.mode == "remember" and st.why == "Apri la casa d'aste: te la proporrà per prima.", "the auction house closed: on, to remember it, and says to open it: " .. tostring(st.why))
	-- Looked at (the window picks a recipe by itself as it opens, the bags
	-- and the gold redraw it): never remembered without a click.
	check(K.Remembered() == nil, "looked at only: not remembered")
	mock.onScreen = {}
	button:Click()
	check(K.Remembered() and K.Remembered().spell == W.ELIXIR and K.Remembered().crafts == 20 and K.Remembered().from == "plan", "a click: the recipe is remembered for it")
	check(lastFlash() == "Elixir of Greater Firepower: ricordata. Apri la casa d'aste: te la proporrà per prima.", "and said: " .. lastFlash())
	check(#mock.violations == 0 and #mock.calls == 0, "nothing bought")
	-- Its hover: the set's overview.
	K.ForgetRemembered()
	GameTooltip = mock.newTooltip()
	rawget(button, "OnEnter")(button)
	local tip = joined(GameTooltip.lines)
	check(has(tip, "Compra i materiali") and has(tip, "Clic: ricorda questa ricetta per la casa d'aste.") and has(tip, "Apri la casa d'aste") and has(tip, "20 creazioni: quelle rimaste nel piano"), "the hover: what it does, how many crafts and why: " .. tip)
	check(has(tip, "Firebloom: ne hai 30 · da comprare 30 · al massimo 1s 10c (prezzo massimo del piano), dalla scansione"), "per reagent: held, to buy, the most to pay and where it comes from: " .. tip)
	check(has(tip, "Crystal Vial: ne hai 0 · 20 dal mercante, 20c l'uno") and has(tip, "Totale: ") and has(tip, "per 20 × Elixir of Greater Firepower"), "the merchant's named as such, then the total: " .. tip)
	check(has(tip, "Puoi spendere 75g: la riserva di 25g resta da parte."), "and the gold behind it")
	ns.SetLanguage("en")
	K.ForgetRemembered()
	st = pick(W.ELIXIR)
	check(st.why == "Open the auction house: it will offer this recipe first." and has(button:GetText() or "Buy the materials", "Buy the materials"), "in English: " .. tostring(st.why))
	ns.SetLanguage("it")
end

-- Only complete sets: the gold for five crafts buys five crafts' worth.
W.state(mock, ns, { money = W.KEPT + 5 * 1070 + 500 })
do
	local r = pick(W.ELIXIR).set
	local need = {}
	for _, e in ipairs(r.lines) do need[e.i] = e.need end
	check(r.fit == 5 and need[W.FIREBLOOM] == 15 and need[W.FIRE_OIL] == 15 and r.merchant[1].need == 5, "gold for 5 of 20 crafts: 5 whole sets, never 6 Firebloom without their Fire Oil")
	check(S.FitText(r.batch) == "5 di 20 creazioni: l'oro non basta per le altre", "and says why only 5: " .. tostring(S.FitText(r.batch)))
end

-- A set that cannot close: off, and why.
W.state(mock, ns, { money = W.KEPT + 500 })
do
	local st = pick(W.ELIXIR)
	check(not button:IsEnabled() and st.level == "cannot" and st.why == "Elixir of Greater Firepower: l'oro non basta per tutti i materiali di una creazione", "the gold for no craft: " .. tostring(st.why))
end
W.state(mock, ns, { gone = { W.FIRE_OIL } })
do
	local st = pick(W.ELIXIR)
	check(st.level == "cannot" and has(st.why, "nessuno vende Fire Oil sotto il prezzo massimo"), "nothing on sale within the most to pay: " .. tostring(st.why))
end
W.state(mock, ns, {})
do
	box.value = 2
	local st = pick(OGRE)
	check(st.level == "cannot" and st.why == "Ogre's Strength: nessuno vende #777003 sotto il prezzo massimo — non comprare il resto", "a reagent the scan of a moment ago found nobody selling: " .. tostring(st.why))
	-- Everything held: nothing to buy.
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 60, [W.FIRE_OIL] = 60, [W.VIAL] = 20 } })
	st = pick(W.ELIXIR)
	check(st.level == "held" and st.why == "Hai tutti i materiali." and not button:IsEnabled(), "all held: " .. tostring(st.why))
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 60, [W.FIRE_OIL] = 60 } })
	st = pick(W.ELIXIR)
	check(st.level == "merchant" and st.why == "Solo dal mercante: 20 Crystal Vial.", "only the merchant's left: " .. tostring(st.why))
	-- A recipe nothing knows the reagents of: no button.
	page:SelectRecipe({ recipeID = 99998 })
	check(not button:IsShown(), "a recipe whose reagents are not known: no button")
end

-- How many, beside the button: one a press, by round steps while it is held
-- or with the wheel. Every material, the total and the list follow.
W.state(mock, ns, {})
do
	local less, more, count, wheel = K.buy.less, K.buy.more, K.buy.count, rawget(K.buy.pick, "OnMouseWheel")
	local function down(a) rawget(a, "OnMouseDown")(a, "LeftButton") end
	local function up(a) rawget(a, "OnMouseUp")(a, "LeftButton") end
	local function number() return tonumber(count:GetText()) end
	-- Held until the number is there; how long it took.
	local function held(a, n)
		local from = mock.now
		down(a)
		while number() < n and mock.now - from < 30 do
			mock.now = mock.now + 0.05
			if rawget(a, "OnUpdate") then rawget(a, "OnUpdate")(a, 0.05) end
		end
		up(a)
		return mock.now - from
	end
	ns.Follow.Stop()
	K.ForgetRemembered()
	K.hand = {}
	pick(GIANTS)
	check(K.buy.pick:IsShown() and number() == 1 and not less:IsEnabled() and more:IsEnabled(), "nothing says how many: one, and no less: " .. tostring(count:GetText()))
	local took = held(more, 50)
	check(number() == 50 and took > 1 and took < 4, "held: fifty with one press, in " .. tostring(took) .. " seconds: " .. tostring(count:GetText()))
	check(not rawget(more, "OnUpdate"), "let go: it stops")
	local r = K.buy.state.set
	local need = {}
	for _, g in ipairs(r.reagents) do need[g.i] = (g.have or 0) + (g.buy or 0) end
	check(r.crafts == 50 and need[W.GROMSBLOOD] == 100 and need[W.FIREBLOOM] == 50, "the materials of fifty: " .. tostring(need[W.GROMSBLOOD]))
	wheel(K.buy.pick, -1)
	check(number() == (r.fit < 50 and r.fit or 45), "down: to as many as the gold and what is on sale make, else by five: " .. tostring(count:GetText()) .. " of " .. r.fit)
	wheel(K.buy.pick, 1)
	check(number() == 50, "the wheel, up: " .. tostring(count:GetText()))
	-- Any number: near it held down, then one a press.
	K.hand = {}
	pick(GIANTS)
	held(more, 10)
	for _ = 1, 3 do down(more) up(more) end
	check(number() == 13, "thirteen: " .. tostring(count:GetText()))
	K.buy.state.set.fit = 0
	down(less) up(less)
	check(number() == 12, "and one less: " .. tostring(count:GetText()))
	-- Its round steps: one to ten, by fives to fifty, by tens to two hundred.
	local seen = {}
	K.hand = {}
	pick(GIANTS)
	while number() < 300 do
		wheel(K.buy.pick, 1)
		seen[#seen + 1] = number()
	end
	check(table.concat(seen, " ") == "2 3 4 5 6 7 8 9 10 15 20 25 30 35 40 45 50 60 70 80 90 100 110 120 130 140 150 160 170 180 190 200 250 300", "up: " .. table.concat(seen, " "))
	local back = {}
	while number() > 1 do
		K.buy.state.set.fit = 0
		wheel(K.buy.pick, -1)
		back[#back + 1] = number()
	end
	check(#back == #seen and back[1] == 250 and back[#back] == 1, "and down the same way: " .. table.concat(back, " "))
	-- The plan's own number is never passed without a stop, and is the plan's
	-- again there.
	pick(W.ELIXIR)
	check(number() == 20, "the plan's twenty")
	K.buy.state.set.crafts = 18
	K.hand[W.ELIXIR] = { n = 18, at = ns.Now() }
	K.Move(1, true)
	check(number() == 20 and K.hand[W.ELIXIR] == nil and select(2, K.Crafts(W.ELIXIR)) == "plan", "from eighteen: twenty, the plan's: " .. tostring(count:GetText()))
	K.Move(1, true)
	check(number() == 25 and select(2, K.Crafts(W.ELIXIR)) == "chosen", "then twenty-five, the player's")
	-- Its hover: the number, why, the materials and the total; moved under the
	-- pointer, it follows.
	GameTooltip = mock.newTooltip()
	rawget(more, "OnEnter")(more)
	local tip = joined(GameTooltip.lines)
	check(has(tip, "25 × Elixir of Greater Firepower") and has(tip, "quelle che hai scelto") and not has(tip, "Clic:"), "its hover: " .. tip)
	GameTooltip = mock.newTooltip()
	down(more) up(more)
	check(has(joined(GameTooltip.lines), "26 × Elixir of Greater Firepower"), "follows: " .. joined(GameTooltip.lines))
	K.Move(1, true)
	GameTooltip.Hide = function() end
	rawget(more, "OnLeave")(more)
	-- Bought for: the list takes that many, the number stays, and nothing
	-- asks to update the list.
	button:Click()
	check(K.Remembered().crafts == 30 and ns.Follow.Left(W.ELIXIR) == 30, "thirty on the list, and followed")
	check(number() == 30 and button:GetText() == "Togli dalla lista", "still thirty, on the list: " .. tostring(button:GetText()))
	K.hand = {}
	pick(W.ELIXIR)
	check(number() == 30 and button:GetText() == "Togli dalla lista", "after a /reload too: " .. tostring(count:GetText()) .. " " .. tostring(button:GetText()))
	-- Two made: twenty-eight left, the same line.
	K.Move(-1)
	K.Move(1)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", W.ELIXIR)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", W.ELIXIR)
	pick(W.ELIXIR)
	check(number() == 28 and button:GetText() == "Togli dalla lista", "two made: " .. tostring(count:GetText()) .. " " .. tostring(button:GetText()))
	button:Click()
	check(K.Remembered() == nil and ns.Follow.Left(W.ELIXIR) == nil and number() == 20, "taken off: the plan's again: " .. tostring(count:GetText()))
	-- Moved, then half an hour of nothing: the plan's.
	K.Move(1)
	local was = mock.now
	mock.now = mock.now + K.CHOSEN + 60
	pick(W.ELIXIR)
	check(number() == 20, "half an hour later: " .. tostring(count:GetText()))
	mock.now = was
	-- A recipe that pays and nobody has asked for: as many as Today says.
	local H = ns.Home
	local said, toMake = nil, H.ToMake
	H.ToMake = function(v) said = v.spell return 12 end
	local C, valued = ns.CraftQueue, ns.CraftQueue.Value
	C.Value = function(spell, ...) local v = valued(spell, ...) if v and spell == GIANTS then v.profit = 500 end return v end
	K.Forget()
	K.hand = {}
	pick(GIANTS)
	check(number() == 12 and said == GIANTS and select(2, K.Crafts(GIANTS)) == "pays", "one that pays: as many as it pays to make: " .. tostring(count:GetText()))
	C.Value = function(spell, ...) local v = valued(spell, ...) if v and spell == GIANTS then v.profit = -1 end return v end
	K.Forget()
	pick(GIANTS)
	check(number() == 1, "one that loses: one: " .. tostring(count:GetText()))
	H.ToMake, C.Value = toMake, valued
	K.Forget()
	check(#mock.violations == 0 and #mock.calls == 0, "nothing bought")
end

-- The auction house open, without Auctionator: the strip on this recipe.
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 30 } })
do
	K.ForgetRemembered()
	ah:Show()
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	mock.fire("AUCTION_HOUSE_SHOW")
	local bar = A.bar
	check(bar.chips[1]:IsShown() and not (A.special.auctionator and A.special.auctionator:IsShown()), "without Auctionator: the chips, as before")
	local st = pick(W.ELIXIR)
	check(st.enabled and st.mode == "chips" and button:IsEnabled(), "open: on, the strip's way")
	button:Click()
	check(A.recipe and A.recipe.spell == W.ELIXIR and bar.label:GetText() == "Per 20 × Elixir of Greater Firepower:", "the strip serves this recipe alone, titled: " .. tostring(bar.label:GetText()))
	local shown = {}
	for _, b in ipairs(bar.chips) do if b:IsShown() and b.entry then shown[#shown + 1] = b.entry.i end end
	check(#shown == 2 and shown[1] == W.FIREBLOOM and shown[2] == W.FIRE_OIL, "only its reagents to buy at auction (no vial, no Gromsblood of the other craft): " .. table.concat(shown, ","))
	check(A.special.back:IsShown() and A.special.back.text:GetText() == "Tutta la lista", "a way back to the whole list")
	check(has(bar.why:GetText(), "Dal mercante: 20 Crystal Vial") and bar.why:IsShown(), "the merchant's said in its line: " .. tostring(bar.why:GetText()))
	local d = ah.CommoditiesBuyFrame.BuyDisplay
	check(ah.selected == W.FIREBLOOM and ah.CommoditiesBuyFrame:IsShown() and d.QuantityInput.value == 30, "the first reagent's buy page opens, the quantity written: " .. tostring(d.QuantityInput.value))
	-- The key goes through the recipe's lines.
	check(ns.NextAction() == "search" and ah.selected == W.FIRE_OIL and d.QuantityInput.value == 60, "the key: the next reagent of the recipe")
	-- Back.
	A.special.back:Click()
	check(A.recipe == nil and bar.label:GetText() == "Da comprare:" and not A.special.back:IsShown(), "back to the whole list")
	-- The recipe bought in full: back by itself, said.
	button:Click()
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 60, [W.FIRE_OIL] = 60 } })
	A.RefreshChips()
	check(A.recipe == nil and has(lastFlash(), "Elixir of Greater Firepower: dal mercante restano 20 Crystal Vial."), "its set bought: the whole list is back, and what is left is said: " .. lastFlash())
	check(#mock.violations == 0 and #mock.calls == 0, "nothing bought: the game's Buy button buys")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- With Auctionator: one click, its Shopping tab, filtered.
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 30 } })
do
	auctionator(true)
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	local st = pick(W.ELIXIR)
	check(st.enabled and st.mode == "auctionator", "with Auctionator: its way")
	GameTooltip = mock.newTooltip()
	rawget(button, "OnEnter")(button)
	check(has(joined(GameTooltip.lines), "Clic: la scheda Shopping di Auctionator cerca questi materiali"), "its hover says so")
	asked = {}
	button:Click()
	local call = asked[1]
	local fb, oil = termOf(call, "Fiordifuoco"), termOf(call, "Olio di fuoco")
	check(#asked == 1 and fb and fb.quantity == 30 and fb.maxPrice == 110 and oil and oil.quantity == 60 and oil.maxPrice == 300, "the set's lines: client names, quantities, ceilings")
	check(not termOf(call, "Fiala di cristallo") and #call.terms == 2, "the merchant's vial is not searched")
	check(has(lastFlash(), "Auctionator cerca 2 righe per 20 × Elixir of Greater Firepower"), "and said: " .. lastFlash())
	check(A.recipe == nil, "the strip stays on the whole list")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	noAuctionator()
end

-- Remembered with the auction house closed: offered first when it opens.
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 30 } })
do
	K.ForgetRemembered()
	pick(W.ELIXIR)
	-- Another recipe looked at after it (the window's own pick, the bags
	-- redrawing it) never takes its place.
	button:Click()
	pick(GIANTS)
	check(K.Remembered() and K.Remembered().spell == W.ELIXIR, "remembered by the click, not by the recipe looked at after")
	ah:Show()
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	mock.fire("AUCTION_HOUSE_SHOW")
	check(A.recipe and A.recipe.spell == W.ELIXIR and K.Remembered() == nil and ns.Follow.Left(W.ELIXIR) == 20, "asked for, so followed (Follow.lua): the strip opens on it, no click")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- No longer followed, still remembered: offered first, one click away.
	pick(W.ELIXIR)
	button:Click()
	ns.Follow.Stop()
	ah:Show()
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	mock.fire("AUCTION_HOUSE_SHOW")
	local chip = A.special.remembered
	check(chip and chip:IsShown() and chip.text:GetText() == "|cffd9b866Per 20 × Elixir of Greater Firepower|r", "the strip's first entry: the recipe: " .. tostring(chip and chip.text:GetText()))
	GameTooltip = mock.newTooltip()
	GameTooltip.SetOwner = function() end
	rawget(chip, "OnEnter")(chip)
	check(has(joined(GameTooltip.lines), "la ricetta che hai guardato nella finestra della professione") and has(joined(GameTooltip.lines), "Fire Oil: ne hai 0 · da comprare 60"), "its hover: the set's overview")
	chip:Click()
	check(A.recipe and A.recipe.spell == W.ELIXIR and ah.selected == W.FIREBLOOM and K.Remembered() == nil, "a click: the strip on that recipe, its first page open; no longer remembered")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(A.recipe == nil, "closing the auction house ends it")
	-- With Auctionator, the remembered recipe's chip searches its set there.
	pick(W.ELIXIR)
	button:Click()
	auctionator(true)
	asked = {}
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	A.special.remembered:Click()
	check(#asked == 1 and termOf(asked[1], "Fiordifuoco") and termOf(asked[1], "Fiordifuoco").quantity == 30, "with Auctionator: the remembered recipe's set in its Shopping tab")
	-- Kept a day at most.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	pick(W.ELIXIR)
	button:Click()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.now = mock.now + 25 * 3600
	check(K.Remembered() == nil, "a day later it is forgotten")
	mock.now = mock.now - 25 * 3600
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	noAuctionator()
end

-- Several recipes on one shopping list: the materials of all of them
-- together, what is held and the gold counted once.
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 30 } })
do
	K.ForgetRemembered()
	ns.db.schematics[50004] = { name = "Fire Draught", prof = "Alchemy", out = 9209, min = 1, max = 1, r = { { W.FIREBLOOM, 2 }, { W.GROMSBLOOD, 1 } } }
	pick(W.ELIXIR)
	check(button:GetText() == "Compra i materiali", "an empty list: the button as before: " .. tostring(button:GetText()))
	button:Click()
	check(button:GetText() == "Togli dalla lista", "on the list: a click takes it off: " .. tostring(button:GetText()))
	pick(50004)
	many(5)
	check(button:GetText() == "Aggiungi alla lista", "another recipe: added, not in its place: " .. tostring(button:GetText()))
	GameTooltip = mock.newTooltip()
	rawget(button, "OnEnter")(button)
	check(has(joined(GameTooltip.lines), "Sulla lista: 20 × Elixir of Greater Firepower") and has(joined(GameTooltip.lines), "tutte insieme"), "its hover: what is on the list: " .. joined(GameTooltip.lines))
	button:Click()
	check(has(lastFlash(), "Fire Draught: sulla lista della spesa, 2 ricette."), "said: " .. lastFlash())
	-- Another count of one already there: the same line, for that many.
	many(7)
	check(button:GetText() == "Aggiorna la lista", "another count: " .. tostring(button:GetText()))
	GameTooltip = mock.newTooltip()
	rawget(button, "OnEnter")(button)
	check(has(joined(GameTooltip.lines), "passa da 5 a 7 creazioni"), "its hover: from how many to how many")
	button:Click()
	check(K.OnList(50004) == 2 and K.Remembered().recipes[2].crafts == 7, "its count changed, never a second line")
	many(5)
	button:Click()
	local rec = K.Remembered()
	check(rec and rec.recipes and #rec.recipes == 2 and rec.recipes[1].spell == W.ELIXIR and rec.recipes[2].crafts == 5, "both kept, in the order of the clicks")
	-- 60 + 10 Firebloom less the 30 held: 40, never 30 + 10 less 30 twice.
	local set = A.RecipeSet(rec)
	local need = {}
	for _, e in ipairs(set.lines) do need[e.i] = (need[e.i] or 0) + e.need end
	check(set.many == 2 and need[W.FIREBLOOM] == 40 and need[W.FIRE_OIL] == 60 and need[W.GROMSBLOOD] == 5, "one line an item, what is held counted once: " .. tostring(need[W.FIREBLOOM]))
	check(set.cost == set.batches[1].cost + set.batches[2].cost and set.cost > 0, "the total is the two recipes'")
	local text = {}
	for _, l in ipairs(K.Overview(set)) do text[#text + 1] = l[1] end
	text = table.concat(text, " / ")
	check(has(text, "20 × Elixir of Greater Firepower: ") and has(text, "5 × Fire Draught: ") and has(text, "Firebloom: da comprare 40") and has(text, "per 2 ricette"), "the overview: " .. text)
	-- At the auction house: one chip, the whole list on the strip.
	ah:Show()
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	mock.fire("AUCTION_HOUSE_SHOW")
	check(A.recipe and A.recipe.recipes and #A.recipe.recipes == 2 and K.Remembered() ~= nil, "both followed: the strip opens on them")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	ns.Follow.Stop()
	ah:Show()
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	mock.fire("AUCTION_HOUSE_SHOW")
	local chip = A.special.remembered
	check(chip:IsShown() and chip.text:GetText() == "|cffd9b866Per 2 ricette|r", "the strip's first entry: the list: " .. tostring(chip.text:GetText()))
	chip:Click()
	check(A.recipe and A.recipe.recipes and A.bar.label:GetText() == "Per 2 ricette:" and ah.selected == W.FIREBLOOM and ah.CommoditiesBuyFrame.BuyDisplay.QuantityInput.value == 40, "the strip on it, the first page open, 40 written: " .. tostring(A.bar.label:GetText()))
	-- Left half done, it is there at the next visit.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(A.recipe == nil and K.Remembered() ~= nil, "bought in part: still on the list")
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 70, [W.FIRE_OIL] = 60 } })
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	A.special.remembered:Click()
	local left = {}
	for _, b in ipairs(A.bar.chips) do if b:IsShown() and b.entry then left[#left + 1] = b.entry.i end end
	check(#left == 1 and left[1] == W.GROMSBLOOD, "only what is still missing: " .. table.concat(left, ","))
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 70, [W.FIRE_OIL] = 60, [W.GROMSBLOOD] = 5 } })
	A.RefreshChips()
	check(A.recipe == nil and K.Remembered() == nil and has(lastFlash(), "2 ricette: dal mercante restano 20 Crystal Vial."), "all bought: the list is done, and what is left is said: " .. lastFlash())
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- With Auctionator: the whole list searched there, and done once bought.
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 30 } })
	pick(W.ELIXIR)
	button:Click()
	pick(50004)
	many(5)
	button:Click()
	auctionator(true)
	asked = {}
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	A.special.remembered:Click()
	check(#asked == 1 and termOf(asked[1], "Fiordifuoco") and termOf(asked[1], "Fiordifuoco").quantity == 40 and has(lastFlash(), "per 2 ricette"), "with Auctionator: one search for the two: " .. lastFlash())
	check(K.Remembered() ~= nil, "searched, not bought yet: still on the list")
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 70, [W.FIRE_OIL] = 60, [W.GROMSBLOOD] = 5 } })
	A.RefreshChips()
	check(K.Remembered() == nil and not A.special.remembered:IsShown(), "bought there: never offered again")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	noAuctionator()
	-- One that can no longer close is still taken off.
	W.state(mock, ns, { bags = {} })
	pick(W.ELIXIR)
	button:Click()
	W.state(mock, ns, { bags = {}, money = W.KEPT })
	pick(W.ELIXIR)
	check(button:IsEnabled() and button:GetText() == "Togli dalla lista", "no gold for it now: it can be taken off: " .. tostring(button:GetText()))
	button:Click()
	check(K.Remembered() == nil and not K.buy.state.enabled, "taken off")
	-- Taken off with a second click; the gold is one for the two.
	W.state(mock, ns, { bags = {} })
	pick(W.ELIXIR)
	button:Click()
	pick(50004)
	many(5)
	button:Click()
	button:Click()
	rec = K.Remembered()
	check(rec and rec.spell == W.ELIXIR and not rec.recipes and has(lastFlash(), "Fire Draught: tolta dalla lista della spesa."), "a second click takes it off: " .. lastFlash())
	button:Click()
	W.state(mock, ns, { bags = {}, money = W.KEPT + 5 * 1070 + 500 })
	set = A.RecipeSet(K.Remembered())
	check(set.batches[1].fit == 5 and set.batches[2].fit == 0 and set.cost <= set.spendable, "the gold of the first recipe is not spent again by the second: " .. set.batches[1].fit .. " " .. set.batches[2].fit)
	-- A recipe remembered by an earlier version is still there.
	K.ForgetRemembered()
	ns.Char().shopRecipe = { s = 50004, n = 5, from = "box", at = ns.Now() }
	check(K.Remembered() and K.Remembered().spell == 50004 and ns.Char().shopRecipe == nil, "one recipe remembered by 0.20: kept")
	-- Eight at most, said.
	K.ForgetRemembered()
	for i = 1, K.LIST_MAX do K.Remember({ spell = 60000 + i, crafts = 1, from = "box", name = "R" .. i }) end
	W.state(mock, ns, { bags = {} })
	pick(50004)
	button:Click()
	check(has(lastFlash(), "ha già 8 ricette") and K.OnList(50004) == 8, "a full list says so: " .. lastFlash())
	check(#mock.violations == 0 and #mock.calls == 0, "nothing bought: the game's Buy button buys")
end
prof:Hide()
mock.fire("TRADE_SKILL_CLOSE")
K.ForgetRemembered()

-- =====================================================================
-- 3. The auction house with Auctionator: one button instead of the chips
-- =====================================================================
W.state(mock, ns, {})
do
	auctionator(true)
	ah:Show()
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	mock.fire("AUCTION_HOUSE_SHOW")
	local bar = A.bar
	local b = A.special.auctionator
	local chips = 0
	for _, c in ipairs(bar.chips) do if c:IsShown() then chips = chips + 1 end end
	check(b and b:IsShown() and b.text:GetText() == "Compra la lista di oggi con Auctionator" and chips == 0 and not (bar.more and bar.more:IsShown()), "the chips give way to one button: " .. tostring(b and b.text:GetText()))
	GameTooltip = mock.newTooltip()
	GameTooltip.SetOwner = function() end
	rawget(b, "OnEnter")(b)
	check(has(joined(GameTooltip.lines), "Firebloom ×80 max 1s 10c") and has(joined(GameTooltip.lines), "Compri coi suoi pulsanti"), "its hover lists the lines: " .. joined(GameTooltip.lines))
	asked = {}
	b:Click()
	local call = asked[1]
	check(#asked == 1 and #call.terms == 4 and termOf(call, "Fiordifuoco").quantity == 80 and termOf(call, "Olio di fuoco").quantity == 60
		and termOf(call, "Sanguegrom").quantity == 20 and termOf(call, "Occhiali della tigre").quantity == 2 and termOf(call, "Occhiali della tigre").maxPrice == 1000,
		"the whole list, the same complete sets and the bargain: " .. (call and #call.terms or 0))
	check(not termOf(call, "Fiala di cristallo"), "the merchant's never")
	-- Today's buy action for a bargain at the auction house goes there too.
	local act = ns.Home.Action({ kind = "deal", item = W.GOGGLES, n = 2, max = 1000, what = "2× Flying Tiger Goggles: occasione" })
	check(act and act.label == "Cercalo con Auctionator", "Today's bargain at the auction house: with Auctionator: " .. tostring(act and act.label))
	asked = {}
	check(act.run() == true and #asked == 1 and #asked[1].terms == 1 and asked[1].terms[1].searchString == "Occhiali della tigre" and asked[1].terms[1].quantity == 2, "its button searches it in the Shopping tab")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	noAuctionator()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	act = ns.Home.Action({ kind = "deal", item = W.GOGGLES, n = 2, max = 1000 })
	check(act and act.label == "Cercalo alla casa d'aste" and A.bar.chips[1]:IsShown() and not A.special.auctionator:IsShown(), "without Auctionator: as before")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- =====================================================================
-- 4. The Next step key serves the side you are on
-- =====================================================================
W.state(mock, ns, {})
do
	ns.Follow.Stop() -- (the whole list, with nothing followed)
	AzerothCapitalAppData.posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } }
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	ah.CommoditiesSellFrame.shown, ah.ItemSellFrame.shown, ah.CommoditiesBuyFrame.shown = false, false, false
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	check(A.Side() == "buy" and ns.NextAction() == "search" and ah.selected == W.FIREBLOOM, "on the buy views: buying first")
	-- The sell tab: selling first, while there is still something to buy.
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.ItemSell)
	check(A.Side() == "sell" and #A.Lines() > 0, "on the sell views, with lines still to buy")
	check(ns.NextAction() == "sell" and ah.CommoditiesSellFrame.location and ah.CommoditiesSellFrame.location.slot == 3, "the key sells first: the next post in the game's sell window")
	-- A client without the display mode: the sell window shown says it.
	local get = ah.GetDisplayMode
	ah.GetDisplayMode = nil
	check(A.Side() == "sell", "without the mode: the sell window shown")
	ah.CommoditiesSellFrame.shown = false
	check(A.Side() == "buy", "none shown: the buy side")
	ah.GetDisplayMode = get
	-- With Auctionator: the buy step once (its Shopping tab), then selling.
	auctionator(true)
	asked = {}
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	check(ns.NextAction() == "auctionator" and #asked == 1 and #asked[1].terms == 4, "with Auctionator, the buy step: today's list in its Shopping tab")
	check(ns.NextAction() == "sell" and #asked == 1, "then the key moves on to selling")
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	check(ns.NextAction() == "sell" and #asked == 1, "once a visit")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	check(ns.NextAction() == "auctionator" and #asked == 2, "a new visit: again")
	-- Nothing left to sell: on the sell side the key buys.
	noAuctionator()
	AzerothCapitalAppData.posts = {}
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.CommoditiesSell)
	check(ns.NextAction() == "search", "nothing to sell: the sell side searches what to buy")
	check(#mock.violations == 0 and #mock.calls == 0, "the key never buys, posts or cancels")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- =====================================================================
-- 5. The undercut labels say what to do
-- =====================================================================
W.state(mock, ns, {})
do
	AzerothCapitalAppData.prices[765] = { 60, 60, 3000 } -- 300 sold a day
	AzerothCapitalAppData.posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } }
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	local auction = { auctionID = 41, itemKey = { itemID = 765 }, quantity = 7, buyoutAmount = 60, status = 0, timeLeftSeconds = 43200 }
	local function row()
		local r = mock.widget()
		r.rowData = auction
		r.scripts = {}
		rawset(r, "HookScript", function(self, name, fn) self.scripts[name] = fn end)
		rawset(r, "CreateFontString", function()
			local fs = mock.widget()
			rawset(fs, "SetTextColor", function(self, cr, cg, cb) rawset(self, "color", { cr, cg, cb }) end)
			return fs
		end)
		return r
	end
	local function live(levels) ns.Guard.live[765] = { at = ns.Now(), levels = levels, total = 0 } end
	-- 100 units under yours, more than a quarter of the 300 sold a day, and
	-- going under them stays above the plan's 40c: cancel.
	live({ { 50, 100, "Varek" } })
	local r1 = row()
	check(A.PaintRow(r1), "an undercut auction is labelled")
	local label = A.Added(r1).label
	check(label:GetText() == "Annulla · sotto: 50c · Varek" and label.color[1] == 1 and label.color[2] < 0.5, "red «Annulla» when a cancel and a new post pay: " .. tostring(label:GetText()))
	GameTooltip = mock.newTooltip()
	GameTooltip.IsShown = function(self) return self.shown == true end
	r1.scripts.OnEnter(r1)
	local tip = joined(GameTooltip.lines)
	check(has(tip, "Annullala e rimettila") and has(tip, "100 in vendita sotto il tuo prezzo di 60c, il più basso a 50c (Varek).") and has(tip, "Rimetterla a 49c resta sopra il tuo minimo di 40c; annullando perdi il deposito."),
		"its hover says why: " .. tip)
	check(has(tip, "Annulli col pulsante qui sotto che la nomina, o con quello del gioco."), "and which buttons cancel")
	-- The game's own tooltip of the row comes first: ours is added under it.
	GameTooltip = mock.newTooltip()
	GameTooltip.IsShown = function(self) return self.shown == true end
	GameTooltip:AddLine("Silverleaf")
	GameTooltip:Show()
	r1.scripts.OnEnter(r1)
	check(GameTooltip.lines[1] == "Silverleaf" and has(GameTooltip.lines[2], "Annullala"), "under the game's own lines, never in place of them")
	-- The game builds the row's tooltip again every moment it stays under
	-- the mouse (its UpdateTooltip), clearing it: the reasons come back
	-- with each build, once.
	local function gameTooltip()
		local tt = mock.newTooltip()
		tt.IsShown = function(self) return self.shown == true end
		tt.HookScript = function(self, name, fn) if name == "OnTooltipCleared" then self.cleared = fn end end
		local setOwner = tt.SetOwner
		tt.SetOwner = function(self, owner)
			self.lines, self.colors = {}, {}
			if self.cleared then self.cleared(self) end
			return setOwner(self, owner)
		end
		return tt
	end
	local function times(part)
		local n = 0
		for _, l in ipairs(GameTooltip.lines) do if has(l, part) then n = n + 1 end end
		return n
	end
	GameTooltip = gameTooltip()
	r1.rowData = auction
	AuctionHouseUtil.SetAuctionHouseTooltip(r1, auction)
	r1.scripts.OnEnter(r1)
	check(times("Annullala e rimettila") == 1 and times("Annulli col pulsante") == 1, "the game's build and the hover: the reasons once: " .. joined(GameTooltip.lines))
	AuctionHouseUtil.SetAuctionHouseTooltip(r1, auction)
	check(times("Annullala e rimettila") == 1 and times("100 in vendita sotto il tuo prezzo") == 1, "the game's refresh a moment later: the reasons back, once: " .. joined(GameTooltip.lines))
	AuctionHouseUtil.SetAuctionHouseTooltip(r1, auction)
	check(times("Annullala e rimettila") == 1, "and at every refresh")
	-- Another row's tooltip, not labelled: nothing of ours.
	local plain = row()
	AuctionHouseUtil.SetAuctionHouseTooltip(plain, auction)
	check(times("Annullala") == 0, "a row without a label: nothing added to its tooltip")
	-- Few units ahead: they sell soon. Wait, amber.
	live({ { 50, 60, "Varek" } })
	local r2 = row()
	A.PaintRow(r2)
	label = A.Added(r2).label
	check(label:GetText() == "Aspetta · sotto: 50c · Varek" and label.color[1] == 1 and label.color[2] > 0.7, "amber «Aspetta» when the units ahead sell soon: " .. tostring(label:GetText()))
	GameTooltip = mock.newTooltip()
	GameTooltip.IsShown = function(self) return self.shown == true end
	r2.scripts.OnEnter(r2)
	tip = joined(GameTooltip.lines)
	check(has(tip, "Aspetta: annullarla non conviene") and has(tip, "Sono meno di un quarto di quanti se ne vendono in un giorno (300)"), "and why: " .. tip)
	-- Under the floor: wait.
	live({ { 40, 500, "Varek" } })
	local r3 = row()
	A.PaintRow(r3)
	label = A.Added(r3).label
	GameTooltip = mock.newTooltip()
	GameTooltip.IsShown = function(self) return self.shown == true end
	r3.scripts.OnEnter(r3)
	check(label:GetText() == "Aspetta · sotto: 40c · Varek" and has(joined(GameTooltip.lines), "Per passarle davanti scenderesti a 39c, sotto il tuo minimo di 40c."), "amber when going under would pass the floor: " .. joined(GameTooltip.lines))
	-- The same judgement as the quiet check of your auctions.
	check(ns.Queue.Hold(765, 50, 100) == nil and ns.Queue.Hold(765, 50, 60) == "soon" and ns.Queue.Hold(765, 40, 500) == "floor", "one rule (AuctionQueue.lua Q.Hold)")
	-- No longer undercut: the label and its reason go.
	live({ { 70, 100, "Varek" } })
	A.PaintRow(r1)
	check(not A.Added(r1).label:IsShown(), "no longer undercut: no label")
	GameTooltip = mock.newTooltip()
	GameTooltip.IsShown = function(self) return self.shown == true end
	r1.scripts.OnEnter(r1)
	check(#GameTooltip.lines == 0, "and no reason on its hover")
	-- In English.
	ns.SetLanguage("en")
	live({ { 50, 100, "Varek" } })
	A.PaintRow(r1)
	check(A.Added(r1).label:GetText() == "Cancel · undercut: 50c · Varek", "in English: " .. tostring(A.Added(r1).label:GetText()))
	live({ { 50, 60, "Varek" } })
	A.PaintRow(r1)
	check(A.Added(r1).label:GetText() == "Wait · undercut: 50c · Varek", "Wait, in English")
	ns.SetLanguage("it")
	check(#mock.violations == 0 and #mock.calls == 0, "nothing cancelled: the game's Cancel button does")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- With Auctionator, the key's step is done only once the search went
-- through whole: a first visit whose names the game has not loaded yet
-- searches nothing, and the next press searches again (never «the list is
-- in Auctionator's tab» for a list that is not). A search Auctionator
-- refuses: the chips back, and the key searches in the game's window.
W.state(mock, ns, {})
do
	auctionator(true)
	ah:Show()
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	mock.fire("AUCTION_HOUSE_SHOW")
	AzerothCapitalAppData.posts = {}
	local byID, info = C_Item.GetItemNameByID, C_Item.GetItemInfo
	C_Item.GetItemNameByID, C_Item.GetItemInfo = function() return nil end, function() return nil end
	asked, mock.onScreen = {}, {}
	check(ns.NextAction() == "auctionator" and #asked == 0 and has(lastFlash(), "non ha ancora caricato il nome"), "the names not loaded yet: nothing searched, said: " .. lastFlash())
	C_Item.GetItemNameByID, C_Item.GetItemInfo = byID, info
	check(ns.NextAction() == "auctionator" and #asked == 1 and #asked[1].terms == 4, "the next press searches again, whole now")
	check(ns.NextAction() == "idle" and #asked == 1 and has(lastFlash(), "La lista di oggi è nella scheda Shopping di Auctionator"), "then the key moves on: " .. lastFlash())
	-- A new visit; Auctionator fails (its Shopping tab renamed, say).
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	local saved = Auctionator.API.v1.MultiSearchAdvanced
	Auctionator.API.v1.MultiSearchAdvanced = function() error("attempt to index global 'AuctionatorTabs_Shopping' (a nil value)") end
	check(ns.NextAction() == "auctionator" and has(lastFlash(), "Auctionator non ha accettato la ricerca: usa la lista sopra la ricerca del gioco."), "a failed search: said")
	check(A.bar.chips[1]:IsShown() and not A.special.auctionator:IsShown(), "and the list it points at is there")
	asked = {}
	local did = ns.NextAction()
	check(did == "search" and #asked == 0 and A.Line(ah.selected) ~= nil, "the key now searches the list in the game's window: " .. tostring(did) .. " " .. tostring(ah.selected))
	Auctionator.API.v1.MultiSearchAdvanced = saved
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	noAuctionator()
end

-- One recipe on the strip: its sets worked out once while the bags, the
-- gold, the scan and the searches stay as they are (the strip, the buy page
-- and the key ask for them many times a search), again when one moves; a
-- run of search answers redraws the strip once.
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 30 } })
do
	ah:Show()
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	mock.fire("AUCTION_HOUSE_SHOW")
	local forRecipe = ns.Sets.ForRecipe
	local calls = 0
	ns.Sets.ForRecipe = function(...) calls = calls + 1 return forRecipe(...) end
	A.ShowRecipe({ spell = W.ELIXIR, crafts = 20, from = "plan" })
	calls = 0
	for _ = 1, 5 do A.Lines() end
	A.WriteBuyQuantity(W.FIREBLOOM)
	A.UpdateCeiling()
	A.RefreshChips()
	check(calls == 0 and A.Line(W.FIREBLOOM) and A.Line(W.FIREBLOOM).need == 30, "asked many times, worked out once: " .. calls)
	mock.fire("BAG_UPDATE_DELAYED")
	A.Lines()
	A.Lines()
	check(calls == 1, "the bags moved: once more: " .. calls)
	mock.player.money = mock.player.money - 100
	A.Lines()
	check(calls == 2, "the gold moved: once more: " .. calls)
	A.ShowRecipe({ spell = W.ELIXIR, crafts = 5, from = "box" })
	check(calls == 3, "another count: its own sets: " .. calls)
	ns.Sets.ForRecipe = forRecipe
	-- Search answers in a row: the strip redrawn once.
	local queue = {}
	local timer = C_Timer.After
	C_Timer.After = function(_, fn) queue[#queue + 1] = fn end
	local refresh, redraws = A.RefreshChips, 0
	A.RefreshChips = function(...) redraws = redraws + 1 return refresh(...) end
	for _ = 1, 3 do mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", W.FIREBLOOM) end
	local guard = 0
	while #queue > 0 and guard < 50 do
		local fn = table.remove(queue, 1)
		fn()
		guard = guard + 1
	end
	C_Timer.After, A.RefreshChips = timer, refresh
	check(redraws == 1, "three answers: the strip redrawn once: " .. redraws)
	A.ShowRecipe(nil)
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- A piece of gear with a random suffix is judged on its own variant only:
-- the Auctions tab's check searches each key of the item, and the item's
-- book is whichever came last (a Bear's price is no reason to cancel an
-- Eagle). The scan stands in for the search only when it is newer.
W.state(mock, ns, {})
do
	local G, Sc = ns.Guard, ns.Scan
	local GEAR = 15210
	local EAGLE, BEAR = mock.link(GEAR, { 1020 }, "of the Eagle"), mock.link(GEAR, { 1021 }, "of the Bear")
	local eagle = { auctionID = 61, itemKey = { itemID = GEAR }, itemLink = EAGLE, quantity = 1, buyoutAmount = 9000, status = 0 }
	G.live, G.liveVariants = {}, {}
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	-- The Eagle's key searched first (only yours), then the Bear's.
	G.Remember(GEAR, { { unit = 9000, qty = 1, own = true, link = EAGLE } }, false)
	G.Remember(GEAR, { { unit = 5000, qty = 1, seller = "Varek", link = BEAR } }, false)
	check(G.live[GEAR].levels[1][1] == 5000 and A.Undercut(eagle) == nil, "the Eagle is never «undercut» by a Bear: " .. tostring(A.Undercut(eagle)))
	-- Its own variant under it: labelled.
	G.Remember(GEAR, { { unit = 8000, qty = 2, seller = "Mira", link = EAGLE } }, false)
	local c, who, ahead = A.Undercut(eagle)
	check(c == 8000 and who == "Mira" and ahead == 2, "another Eagle under it: undercut, by its seller: " .. tostring(c))
	-- Neither its search nor a scan of its variant: no label.
	G.live, G.liveVariants = {}, {}
	G.Remember(GEAR, { { unit = 5000, qty = 1, seller = "Varek", link = BEAR } }, false)
	check(A.Undercut(eagle) == nil, "nothing seen of its variant: no label")
	-- The scan's levels of its variant (your own listings out of them),
	-- newer than any search of it.
	mock.now = mock.now + 400
	ns.db.scan.at = mock.now - 60
	ns.db.scan.variants = { [GEAR] = { ["b:1020"] = "7000 3 3 7000 7000 3", ["b:1021"] = "4000 1 1 4000 4000 1" } }
	c, who, ahead = A.Undercut(eagle)
	check(c == 7000 and who == nil and ahead == 3, "the scan of its variant: undercut at 70s, no name: " .. tostring(c))
	ns.db.scan.variants[GEAR]["b:1020"] = nil
	check(A.Undercut(eagle) == nil, "the scan saw no other Eagle: no label (never the Bear's 40s)")
	-- A search of the Eagle newer than the scan (two others at 65s) stands
	-- as long as a scan does, two hours, as the seller's guard takes it
	-- (Guard.lua G.VariantBook): not only for its first three minutes.
	mock.now = mock.now + 10
	G.Remember(GEAR, { { unit = 6500, qty = 2, seller = "Mira", link = EAGLE }, { unit = 9000, qty = 1, own = true, link = EAGLE } }, false)
	Sc.Saw(Sc.VariantKey(GEAR, ns.VariantFromLink(EAGLE)), 6500, 2)
	mock.now = mock.now + 600
	c, who, ahead = A.Undercut(eagle)
	check(c == 6500 and who == "Mira" and ahead == 2, "ten minutes after a search of its variant, newer than the scan: still labelled, its seller named: " .. tostring(c))
	-- That search's levels no longer at hand (a reload): its lowest price
	-- and units.
	G.liveVariants = {}
	c, who, ahead = A.Undercut(eagle)
	check(c == 6500 and who == nil and ahead == 2, "the search's lowest price and units: " .. tostring(c))
	-- A newer search that saw no other Eagle: no label from the older one.
	mock.now = mock.now + 10
	G.Remember(GEAR, { { unit = 9000, qty = 1, own = true, link = EAGLE } }, false)
	mock.now = mock.now + 600
	check(A.Undercut(eagle) == nil, "a newer search saw no other Eagle: no label")
	G.liveVariants = {}
	mock.now = mock.now + 2 * 3600
	check(A.Undercut(eagle) == nil, "two hours on: no label")
	ns.db.scan.variants = nil

	-- A plain item: a search 3 minutes ago that saw nothing under yours,
	-- and a scan from before it that did. The search is the newer word:
	-- no label from the older scan once the search is 180 s old.
	local herb = { auctionID = 62, itemKey = { itemID = 765 }, quantity = 7, buyoutAmount = 60 * 7, status = 0 }
	ns.db.scan.at = mock.now - 1200
	ns.db.scan.items[765] = { 50, 100, 1, 50, { 50, 100 } }
	G.live[765] = { at = mock.now - 200, levels = { { 70, 100, "Varek" } }, total = 100 }
	check(A.Undercut(herb) == nil, "the scan older than the last search: no «Annulla» from it")
	ns.db.scan.at = mock.now - 60
	check(A.Undercut(herb) == 50, "a scan newer than the search: it tells")
	G.live[765] = nil
	ns.db.scan.at = mock.now - 1200
	check(A.Undercut(herb) == 50, "no search at all: the scan under two hours old, as before")
	G.live, G.liveVariants = {}, {}
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- =====================================================================
-- Auctionator's lists, made while the house is closed: each term names
-- the item as the client does (its search and its exact match are in the
-- client's language), the app's name only while the client has not loaded
-- the item; a name Auctionator refuses is left out.
-- =====================================================================
W.state(mock, ns, {})
do
	local lists = {}
	Auctionator = { API = { v1 = {
		ConvertToSearchString = function(_, t) return '"' .. t.searchString .. '"' end,
		CreateShoppingList = function(_, name, terms) lists[name] = terms end,
	} } }
	mock.addons.Auctionator = true
	local function names(which)
		local out = {}
		for _, t in ipairs(lists[which[1]] or lists[which[2]] or {}) do out[#out + 1] = t:match('^"(.-)"$') or t end
		table.sort(out)
		return table.concat(out, ", ")
	end
	check(Au.Push() and names(Au.SHOP) == "Fiordifuoco, Olio di fuoco, Sanguegrom" and names(Au.DEALS) == "Occhiali della tigre",
		"the lists in the client's names: " .. names(Au.SHOP) .. " / " .. names(Au.DEALS))
	local grom, oil = CLIENT[W.GROMSBLOOD], CLIENT[W.FIRE_OIL]
	CLIENT[W.GROMSBLOOD], CLIENT[W.FIRE_OIL] = nil, 'Olio "di" fuoco'
	mock.loadRequests = {}
	Au.Push()
	check(names(Au.SHOP) == "Fiordifuoco, Gromsblood", "a name not loaded yet: the app's meanwhile; one Auctionator refuses: left out: " .. names(Au.SHOP))
	local asked = false
	for _, id in ipairs(mock.loadRequests) do if id == W.GROMSBLOOD then asked = true end end
	check(asked, "and the name not loaded is asked for, for the next push")
	CLIENT[W.GROMSBLOOD], CLIENT[W.FIRE_OIL] = grom, oil
	noAuctionator()
end

-- =====================================================================
-- An essence bought as the other one of its tier: Auctionator's list
-- searches the form to buy, with its quantity and its most to pay.
-- =====================================================================
W.state(mock, ns, {})
do
	local LESSER, GREATER, ENCHANT = 16202, 16203, 90001
	CLIENT[LESSER], CLIENT[GREATER] = "Essenza Eterna Inferiore", "Essenza Eterna Superiore"
	local d = AzerothCapitalAppData
	d.crafts = { { spell = ENCHANT, n = 3, profit = 30000, name = "Enchant Demo", r = { { i = LESSER, n = 2 } } } }
	d.shopping = { { i = LESSER, n = 6, cost = 90000, max = 16000, vendor = false, u = { { s = ENCHANT, n = 6 } }, name = "Lesser Eternal Essence" } }
	d.deals = {}
	ns.db.scan.items[LESSER] = { 15000, 40, 1, 15000, { 15000, 40 } }
	ns.db.scan.items[GREATER] = { 36000, 10, 1, 36000, { 36000, 10 } }
	local terms = {}
	Auctionator = { API = { v1 = {
		ConvertToSearchString = function(_, t)
			terms[#terms + 1] = t
			return '"' .. t.searchString .. '"'
		end,
		CreateShoppingList = function() end,
	} } }
	mock.addons.Auctionator = true
	Au.Push()
	check(#terms == 1 and terms[1].searchString == "Essenza Eterna Superiore" and terms[1].quantity == 2 and terms[1].maxPrice == 48000,
		"two Greater to split, at three times a Lesser's most to pay: " .. tostring(terms[1] and terms[1].searchString) .. " " .. tostring(terms[1] and terms[1].quantity))
	-- At the auction house, the list's one button searches the same.
	local lines = Au.Terms(ns.Sets.All(ns.Sets.Compute()))
	check(#lines == 1 and lines[1].searchString == "Essenza Eterna Superiore" and lines[1].quantity == 2 and lines[1].maxPrice == 48000, "the search at the house too")
	noAuctionator()
	CLIENT[LESSER], CLIENT[GREATER] = nil, nil
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. ((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].m or ""))

io.write(string.format("shop tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
