-- Tests of the plan's complete sets (Sets.lua) and of what each place that
-- suggests a purchase says, against the simulated client with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_sets.lua
--
-- The world: sets_world.lua (two crafts sharing Firebloom, a merchant's
-- vial, a bargain, the last scan of the house). The guard over every
-- source at once is test_never_half_recipe.lua.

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.basket = false -- the strip, without the list beside the window (test_basket.lua)
AzerothCapitalDB.settings.autoScan = false
local S, Q, A, N = ns.Sets, ns.Queue, ns.NativeAuction, ns.Native

local function lineOf(r, item)
	for _, e in ipairs(r.lines) do if e.i == item then return e end end
	return nil
end
local function batch(r, spell)
	for _, b in ipairs(r.batches) do if b.spell == spell then return b end end
	return nil
end
local function needs(list)
	local out = {}
	for _, e in ipairs(list) do out[e.i] = (out[e.i] or 0) + e.need end
	return out
end

-- ------------------------------------------------------ enough gold for all
W.state(mock, ns, {})
do
	local r = S.Compute()
	check(r.spendable == W.PLAN_GOLD - W.KEPT and r.reserve == W.KEPT, "the gold to spend is the gold less the plan's reserve (a quarter of the 100g it was made with): " .. r.spendable)
	check(batch(r, W.ELIXIR).fit == 20 and batch(r, W.BRUTE).fit == 10, "both crafts fit whole")
	local n = needs(r.lines)
	check(n[W.FIREBLOOM] == 80 and n[W.FIRE_OIL] == 60 and n[W.GROMSBLOOD] == 20 and n[W.VIAL] == 30, "a plan of two crafts sharing a reagent: one Firebloom line for both (60 + 20)")
	local fb = lineOf(r, W.FIREBLOOM)
	check(#fb.uses == 2 and fb.uses[1].batch.spell == W.ELIXIR and fb.uses[1].n == 60 and fb.uses[2].n == 20, "the shared line says how many each craft takes")
	check(r.spent == 20 * 1070 + 10 * 920, "the sets cost what the scan's cheapest units within the ceilings ask, the vials at the merchant's price: " .. r.spent)
	check(#r.why == 0, "nothing held back")
	-- The order: the first craft's reagents, then the second's.
	local order = {}
	for _, e in ipairs(r.lines) do order[#order + 1] = e.i end
	check(order[1] == W.FIREBLOOM and order[2] == W.VIAL and order[3] == W.FIRE_OIL and order[4] == W.GROMSBLOOD, "lines grouped by craft, in the plan's order: " .. table.concat(order, ","))
end

-- ---------------------------------------------------- the chips, by craft
local ah = mock.installBlizzardFrames()
ah:Show()
mock.fire("AUCTION_HOUSE_SHOW")
do
	local bar = A.bar
	local texts = {}
	for i = 1, 4 do texts[i] = bar.chips[i] and bar.chips[i]:IsShown() and bar.chips[i].text:GetText() end
	-- Each chip has a dot of what it is for (the word in its tooltip);
	-- what does not fit goes behind "+N".
	check(texts[1] == "|cff66db80•|r Firebloom ×80 max 1s 10c" and texts[2] == "|cff66db80•|r Fire Oil ×60 max 3s"
		and not texts[3] and A.ChipText(A.shown[3]) == "Gromsblood ×20 max 4s · |cff66db80per guadagnare|r" and bar.more:IsShown() and bar.more.text:GetText() == "+2",
		"the chips follow the crafts (Firebloom and Fire Oil, then Gromsblood), not the app's order: " .. table.concat({ tostring(texts[1]), tostring(texts[2]), tostring(A.shown[3] and A.ChipText(A.shown[3])) }, " | "))
	local last = A.shown[#A.shown]
	check(#A.shown == 4 and A.ChipText(last) == "Flying Tiger Goggles ×2 max 10s · |cff6fb8ffoccasione|r", "the bargain after the sets, within the gold they leave: " .. tostring(last and A.ChipText(last)))
	check(not bar.why:IsShown(), "nothing held back: no line")
	-- The chip's tooltip names the craft and the rest of the set.
	GameTooltip = mock.newTooltip()
	GameTooltip.SetOwner = function() end
	rawget(bar.chips[2], "OnEnter")(bar.chips[2])
	local tip = table.concat(GameTooltip.lines, "\n")
	check(has(tip, "Compra 60 · per 20 Elixir of Greater Firepower (servono anche 60 Firebloom e 20 Crystal Vial dal mercante)") and has(tip, "A non più di 3s l'uno."),
		"the chip's tooltip: what it is for and what else the set needs: " .. tip)
	-- The buy page: the set's quantity, and under the price the craft.
	bar.chips[1]:Click()
	local d = ah.CommoditiesBuyFrame.BuyDisplay
	check(ah.selected == W.FIREBLOOM and d.QuantityInput.value == 80, "a click: the buy page gets the sets' 80: " .. tostring(d.QuantityInput.value))
	local ceiling = A.Added(d).ceiling
	check(ceiling and has(ceiling:GetText(), "Prezzo massimo 1s 10c · 80 per 20 Elixir of Greater Firepower e un'altra ricetta · |cff66db80per guadagnare|r") and has(ceiling:GetText(), "servono anche 20 Crystal Vial dal mercante e 60 Fire Oil"),
		"the line under the price names the craft and the rest of the set: " .. tostring(ceiling and ceiling:GetText()))
end

-- ------------------------------------------- the texts, on one craft alone
W.state(mock, ns, { only = true })
do
	local v = N.Verdict(W.FIREBLOOM)
	check(v and v.text == "Compra 60, max 1s 10c" and v.context == "Per 20 Elixir of Greater Firepower" and v.fig == "gain" and v.figure > 0, "the tooltip's head: how many, the most to pay, what the crafts it is for earn, what for: " .. tostring(v and v.text))
	check(S.BuyText(S.LineFor(S.Current(), W.FIREBLOOM)) == "Compra 60 · per 20 Elixir of Greater Firepower (servono anche 20 Crystal Vial dal mercante e 60 Fire Oil)", "the whole sentence, for Shift and the terminal")
	v = N.Verdict(W.VIAL)
	check(v and v.text == "Compra 20 da un mercante" and v.context == "Per 20 Elixir of Greater Firepower", "the merchant's reagent says it too: " .. tostring(v and v.text))
	ns.SetLanguage("en")
	v = N.Verdict(W.FIREBLOOM)
	check(v and v.text == "Buy 60, max 1s 10c" and v.context == "For 20 Elixir of Greater Firepower", "in English: " .. tostring(v and v.text))
	ns.SetLanguage("it")
	local t = mock.newTooltip()
	mock.tooltipHooks[1](t, { id = W.FIREBLOOM })
	check(#t.lines == 3 and t.lines[1]:find("Compra 60, max 1s 10c | +", 1, true) == 1 and t.lines[2] == "Per 20 Elixir of Greater Firepower" and t.lines[3] == "|cff666666Maiusc: dettagli|r",
		"without Shift: the head, what for, the hint: " .. table.concat(t.lines, " / "))
	-- Shift: every craft and every reagent, the gold behind it.
	IsShiftKeyDown = function() return true end
	t = mock.newTooltip()
	mock.tooltipHooks[1](t, { id = W.FIREBLOOM })
	local text = table.concat(t.lines, "\n")
	check(has(t.lines[1], "Compra 60, max 1s 10c") and has(text, "Compra 60 · per 20 Elixir of Greater Firepower (servono anche 20 Crystal Vial dal mercante e 60 Fire Oil)") and has(text, "Da comprare | 60")
		and has(text, "Oro 100g: 25g restano da parte (riserva), puoi spenderne 75g"), "with Shift, the whole sentence, the ceiling and the gold: " .. text)
	IsShiftKeyDown = function() return false end
end

-- -------------------------------- gold that pays one complete set, not two
W.state(mock, ns, { money = W.KEPT + 1500 })
do
	local r = S.Compute()
	check(r.spendable == 1500, "15s to spend once the reserve is kept")
	check(batch(r, W.ELIXIR).fit == 1 and batch(r, W.BRUTE).fit == 0, "one craft of the first fits (10s 70c), the second's 9s 20c no longer does")
	local n = needs(r.lines)
	check(n[W.FIREBLOOM] == 3 and n[W.FIRE_OIL] == 3 and n[W.VIAL] == 1 and n[W.GROMSBLOOD] == nil, "only one complete set is offered: 3 Firebloom, 3 Fire Oil, 1 vial")
	check(r.why[1] == "Elixir of Brute Force: l'oro non basta per tutti i materiali di una creazione", "the batch that fits nothing says why: " .. tostring(r.why[1]))
	A.RefreshChips()
	check(A.bar.chips[1].text:GetText() == "|cff66db80•|r Firebloom ×3 max 1s 10c" and A.bar.chips[2].text:GetText() == "|cff66db80•|r Fire Oil ×3 max 3s" and not (A.bar.chips[3] and A.bar.chips[3]:IsShown()),
		"the chips: one set, nothing of the other craft, no bargain beyond the gold")
	check(A.bar.why:IsShown() and A.bar.why:GetText() == "Elixir of Brute Force: l'oro non basta per tutti i materiali di una creazione", "the strip says why in one line: " .. tostring(A.bar.why:GetText()))
	local v = N.Verdict(W.GROMSBLOOD)
	check(v and v.kind == "wait" and v.text == "Non comprarlo ora" and v.context == "L'oro non basta per tutti i materiali di una creazione di Elixir of Brute Force", "the held-back reagent's tooltip says not to buy it now: " .. tostring(v and v.text))
	check(S.ReagentText(S.Current(), W.GROMSBLOOD) == "Non comprarlo ora: l'oro non basta per tutti i materiali di una creazione di Elixir of Brute Force", "the whole sentence, as before")
end

-- ---------------------------------------------- gold for no complete set
W.state(mock, ns, { money = W.KEPT + 500 })
do
	local r = S.Compute()
	check(#r.lines == 0 and #r.loose == 0 and r.spent == 0, "nothing offered")
	check(S.WhyLine(r) == "Elixir of Greater Firepower: l'oro non basta per tutti i materiali di una creazione (+1)", "one line, and how many more: " .. tostring(S.WhyLine(r)))
	A.RefreshChips()
	check(A.bar:IsShown() and not A.bar.chips[1]:IsShown() and has(A.bar.why:GetText(), "l'oro non basta"), "the strip stays, with the reason and no chip")
	mock.printed, mock.onScreen = {}, {}
	AzerothCapital_Next()
	check(has(table.concat(mock.onScreen, " "), "Elixir of Greater Firepower: l'oro non basta per tutti i materiali di una creazione"), "the key says why instead of searching, in the middle of the screen: " .. table.concat(mock.onScreen, " "))
	check(#mock.printed == 0, "and not in the chat: " .. table.concat(mock.printed, " "))
end

-- ---------------------------------- a reagent of the set absent from the scan
W.state(mock, ns, { gone = { W.FIRE_OIL } })
do
	local r = S.Compute()
	check(batch(r, W.ELIXIR).fit == 0 and batch(r, W.ELIXIR).limit == "scan" and batch(r, W.BRUTE).fit == 10, "the batch whose Fire Oil is not on sale is held back whole; the other is not")
	local n = needs(r.lines)
	check(n[W.FIREBLOOM] == 20 and n[W.FIRE_OIL] == nil and n[W.VIAL] == 10, "only the second craft's Firebloom and vials: not the first's 60 Firebloom")
	check(r.why[1] == "Elixir of Greater Firepower: nessuno vende Fire Oil sotto il prezzo massimo — non comprare il resto", "and why: " .. tostring(r.why[1]))
	local v = N.Verdict(W.FIRE_OIL)
	check(v and v.text == "Non comprarlo ora" and v.context == "Per Elixir of Greater Firepower nessuno vende Fire Oil sotto il prezzo massimo", "the missing reagent's tooltip: " .. tostring(v and v.text))
	-- The game's own search, newer than the scan, finds Fire Oil after all.
	mock.commodityResults[W.FIRE_OIL] = { { unitPrice = 280, quantity = 100, numOwnerItems = 0 } }
	r = S.Compute()
	check(batch(r, W.ELIXIR).fit == 20 and needs(r.lines)[W.FIRE_OIL] == 60, "a search the client holds is newer than the scan: the set is complete again")
	-- And the other way round: the search finds too little under the ceiling.
	mock.commodityResults[W.FIRE_OIL] = { { unitPrice = 280, quantity = 7, numOwnerItems = 0 }, { unitPrice = 900, quantity = 500, numOwnerItems = 0 } }
	r = S.Compute()
	check(batch(r, W.ELIXIR).fit == 2 and needs(r.lines)[W.FIRE_OIL] == 6 and needs(r.lines)[W.FIREBLOOM] == 6 + 20, "7 Fire Oil under the ceiling make 2 whole crafts: 6 of each, not 60 Firebloom")
	-- What another character of the player's sells is none to buy.
	table.insert(mock.commodityResults[W.FIRE_OIL], 1, { unitPrice = 270, quantity = 90, numOwnerItems = 0, totalNumberOfOwners = 1, owners = {}, containsOwnerItem = false, containsAccountItem = true })
	r = S.Compute()
	check(batch(r, W.ELIXIR).fit == 2 and needs(r.lines)[W.FIRE_OIL] == 6, "90 more of the player's other character: still 7 to buy: " .. tostring(needs(r.lines)[W.FIRE_OIL]))
end

-- ------------------------------- what is on sale: known now, by scan, or not
W.state(mock, ns, {})
do
	local r = S.Compute()
	check(lineOf(r, W.FIREBLOOM).avail == "scan" and lineOf(r, W.VIAL).avail == "merchant", "a recent scan estimates what is on sale; a merchant's reagent is sure")
	check(not has(S.BuyText(lineOf(r, W.FIREBLOOM)), "cercalo per primo"), "nothing to say when the scan is recent")
	-- No recent scan and no search: nothing says how many there are.
	ns.db.scan.at = mock.now - 30 * 3600
	r = S.Compute()
	check(batch(r, W.ELIXIR).fit == 20 and lineOf(r, W.FIRE_OIL).avail == "unknown", "unknown: still offered at the ceiling, but known as unknown")
	check(has(S.BuyText(lineOf(r, W.FIRE_OIL)), "cercalo per primo: nessuna scansione recente"), "and its line says to search it first: " .. S.BuyText(lineOf(r, W.FIRE_OIL)))
	-- The game's search finds Firebloom: it is known now, Fire Oil is not,
	-- and Fire Oil comes first in the craft's purchases.
	mock.commodityResults[W.FIREBLOOM] = { { unitPrice = 100, quantity = 500, numOwnerItems = 0 } }
	r = S.Compute()
	local order = {}
	for _, e in ipairs(r.lines) do order[#order + 1] = e.i end
	check(lineOf(r, W.FIREBLOOM).avail == "now" and order[1] == W.FIRE_OIL and order[2] == W.FIREBLOOM,
		"the reagent nothing says is on sale comes before the one the search found: " .. table.concat(order, ","))
	-- Its search finds too few under the ceiling: the set shrinks before any Firebloom is bought.
	mock.commodityResults[W.FIRE_OIL] = { { unitPrice = 280, quantity = 7, numOwnerItems = 0 } }
	r = S.Compute()
	check(batch(r, W.ELIXIR).fit == 2 and lineOf(r, W.FIRE_OIL).avail == "now" and needs(r.lines)[W.FIREBLOOM] == 6 + 20, "searched first, it sets how many whole crafts there are")
	mock.commodityResults = {}
end

-- ----------------------------------------------- reagents held in the bags
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 60, [W.GROMSBLOOD] = 10 } })
do
	local r = S.Compute()
	local n = needs(r.lines)
	check(n[W.FIREBLOOM] == 20 and n[W.GROMSBLOOD] == 10 and n[W.FIRE_OIL] == 60, "the 60 Firebloom held cover the first craft; the second still needs 20, and 10 more Gromsblood")
	-- 60 Fire Oil and 20 vials for the first; 20 Firebloom, 10 Gromsblood
	-- and 10 vials for the second.
	check(r.spent == 60 * 250 + 20 * 20 + 20 * 100 + 10 * 350 + 10 * 20, "and the sets cost less for it: " .. r.spent)
end
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 80 } })
do
	local v = N.Verdict(W.FIREBLOOM)
	check(v and v.text == "Tienilo" and v.context == "Hai 80 · per 20 Elixir of Greater Firepower: mancano 20 Crystal Vial dal mercante e 60 Fire Oil", "a held reagent: keep it, what it is for and what is missing: " .. tostring(v and v.context))
	ns.SetLanguage("en")
	v = N.Verdict(W.FIREBLOOM)
	check(v and v.text == "Keep it" and v.context == "You have 80 · for 20 Elixir of Greater Firepower: still missing 20 Crystal Vial from a merchant and 60 Fire Oil", "in English: " .. tostring(v and v.context))
	ns.SetLanguage("it")
end
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 80, [W.FIRE_OIL] = 60, [W.VIAL] = 30, [W.GROMSBLOOD] = 20 } })
do
	local v = N.Verdict(W.FIRE_OIL)
	check(v and v.text == "Tienilo" and v.context == "Hai 60 · per 20 Elixir of Greater Firepower: hai tutti i materiali", "everything held: the set is complete: " .. tostring(v and v.context))
	check(#S.Compute().lines == 0, "and nothing to buy")
end

-- ------------------------------------- what was bought counts, wherever it is
W.state(mock, ns, {})
do
	mock.now = mock.now + 10
	Q.Record(W.FIREBLOOM, 30, 3000)
	local r = S.Compute()
	check(needs(r.lines)[W.FIREBLOOM] == 50, "30 bought at auction (on their way by mail) count as held: 50 left")
	-- The mailbox seen after the purchase holds them: counted once.
	local c = ns.Char()
	c.mail, c.seen.mail = { { i = W.FIREBLOOM, n = 30 } }, mock.now + 1
	mock.now = mock.now + 5
	r = S.Compute()
	check(needs(r.lines)[W.FIREBLOOM] == 50, "once the mailbox was seen with them, they count once: " .. tostring(needs(r.lines)[W.FIREBLOOM]))
end

-- ------------------------------------------------- a plan made for another
W.state(mock, ns, { who = "Player-1-OTHER" })
do
	local r = S.Compute()
	check(#r.lines == 0 and r.why[1] == "Il piano è di un altro personaggio: sincronizza nell'app", "a plan made with another character's gold buys nothing here: " .. tostring(r.why[1]))
end

-- ------------------------------------------------------ the other places
W.state(mock, ns, { money = W.KEPT + 1500 })
do
	-- The Buy list over the auction house's search: the same set, a
	-- craft's reagents together.
	local list, held = Q.BuyList()
	local entries = {}
	for _, e in ipairs(list) do entries[#entries + 1] = string.format("%d:%d", e.i, e.need) end
	check(table.concat(entries, ",") == "4625:3,6371:3", "the Buy list: the one complete set: " .. table.concat(entries, ","))
	local why = ns.Sets.WhyLine(held) or ""
	check(has(why, "Elixir of Brute Force: l'oro non basta per tutti i materiali di una creazione"), "and the line over it says why the other waits: " .. why)
	-- The guide's card and the key away from the auction house.
	local buy, sets
	for _, t in ipairs(ns.Session.Tasks()) do
		if t.key == "buy" then buy = t elseif t.key == "sets" then sets = t end
	end
	check(buy and buy.count == 2 and buy.detail == "Circa " .. ns.Coins(1100) .. ", per creare 1 Elixir of Greater Firepower", "the card's buy step: 2 materials, what they cost and what for: " .. tostring(buy and buy.title) .. " · " .. tostring(buy and buy.detail))
	check(buy.tip == "Elixir of Brute Force: l'oro non basta per tutti i materiali di una creazione", "why the rest waits, for the hover: " .. tostring(buy.tip))
	-- The one action, its hover and the bar on screen say it too.
	local next2 = ns.Session.Next
	ns.Session.Next = function() return { title = buy.title, detail = buy.detail, task = buy, button = { kind = "key", label = "x" } } end
	ns.Touch()
	local hero = ns.Home.Hero()
	local _, line = ns.Hud.Lines(hero)
	check(has(hero.detail, "per creare 1 Elixir") and has(table.concat(hero.tip or {}, "|"), "Elixir of Brute Force: l'oro non basta") and has(line, "Circa " .. ns.Coins(1100)),
		"Today, its hover, the bar: " .. tostring(hero.detail) .. " / " .. table.concat(hero.tip or {}, "|") .. " / " .. tostring(line))
	ns.Session.Next = next2
	-- With more recipes to serve, how many others.
	local function batch(fit, name) return { batch = { fit = fit, name = name } } end
	local lines = { { cost = 250, uses = { batch(2, "A"), batch(3, "B") } } }
	check(ns.Session.SpendWords(lines) == "Circa " .. ns.Coins(300) .. ", per creare 2 A e un'altra ricetta", "one more: " .. tostring(ns.Session.SpendWords(lines)))
	lines[2] = { cost = 50, uses = { batch(1, "C"), batch(0, "D") } }
	check(ns.Session.SpendWords(lines) == "Circa " .. ns.Coins(300) .. ", per creare 2 A e altre 2 ricette", "two more, none that cannot be made: " .. tostring(ns.Session.SpendWords(lines)))
	-- The terminal: the cycle and the Production rows.
	local c = ns.Terminal.Cycle()
	check(c.buy == 2 and c.merchant == 1 and c.cost == 3 * 100 + 3 * 250, "the terminal's cycle counts the complete set only: " .. c.buy .. " " .. c.cost)
	-- The merchant: only the vial of the set that fits.
	mock.merchant[#mock.merchant + 1] = { itemID = W.VIAL, price = W.VIAL_PRICE, stackCount = 1, numAvailable = -1 }
	local list = ns.Errands.VendorList()
	check(#list == 1 and list[1].i == W.VIAL and list[1].need == 1, "the merchant sells the set's one vial, not the plan's 30")
	table.remove(mock.merchant)
	-- /ac shop prints the sets and the reason.
	mock.printed = {}
	local printed = {}
	local oldPrint = print
	print = function(s) printed[#printed + 1] = s end
	ns.Command("shop")
	print = oldPrint
	local out = table.concat(printed, "\n")
	check(has(out, "Firebloom × 3") and has(out, "Compra 3 · per 1 Elixir of Greater Firepower") and has(out, "Elixir of Brute Force: l'oro non basta"), "/ac shop: " .. out)
end

-- The rows of the app's plan: how much is left to buy for it, said once.
W.state(mock, ns, { money = 10000000 })
do
	ns.Touch()
	local row, batch
	for _, o in ipairs(ns.Home.Ranking("all", 50)) do if o.kind == "craft" and has(o.what, "Elixir of Greater Firepower") then row = o end end
	for _, b in ipairs(S.Current().batches) do if row and b.spell == row.spell then batch = b end end
	check(batch and batch.fit == batch.left and has(row.why, "materiali da comprare: " .. ns.Coins(math.ceil(batch.cost / 100) * 100)) and not has(row.where, "casa d'aste"),
		"the row says how much: " .. tostring(row and row.where) .. " · " .. tostring(row and row.why))
end

-- ------------------------- what the units held cost, and what they net today
W.state(mock, ns, { bags = { [W.FIREBLOOM] = 100 } })
do
	AzerothCapitalAppData.paid = { [W.FIREBLOOM] = { c = 1400, n = 100 } }
	local G = ns.Guard
	local ask, vendor = G.Ask, G.VendorPrice
	-- 13s 69c asked: 13s 1c once the house's 5 % is taken (68c: the cut
	-- rounded down, as the one valuation takes it, Guard.lua G.Outlet).
	G.Ask = function(id) if id == W.FIREBLOOM then return 1369 end return ask(id) end
	local p = ns.Paid(W.FIREBLOOM)
	check(p and p.units == 100 and p.unit == 1400, "the app's price paid for the units held")
	check(ns.PaidLine(W.FIREBLOOM) == "Pagate 14s l'una · pareggio 14s 74c · oggi ne ricavi 13s 1c: -99s in tutto", "the line: " .. tostring(ns.PaidLine(W.FIREBLOOM)))
	ns.SetLanguage("en")
	check(ns.PaidLine(W.FIREBLOOM) == "Paid 14s each · break-even 14s 74c · today they net 13s 1c: -99s in all", "in English: " .. tostring(ns.PaidLine(W.FIREBLOOM)))
	ns.SetLanguage("it")
	-- The tooltip: the verdict first, the price paid second.
	local t = mock.newTooltip()
	mock.tooltipHooks[1](t, { id = W.FIREBLOOM })
	check(t.lines[1] == "Tienilo | 100× 1s = 1g" and t.lines[2]:find("Hai 100 · per 20 Elixir of Greater Firepower", 1, true) == 1 and #t.lines == 3, "the tooltip: the verdict, what it is for: " .. table.concat(t.lines, " / "))
	local shift = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	t = mock.newTooltip()
	mock.tooltipHooks[1](t, { id = W.FIREBLOOM })
	IsShiftKeyDown = shift
	check(t.lines[3] == "Pagate 14s l'una · pareggio 14s 74c · oggi ne ricavi 13s 1c: -99s in tutto", "the price paid, first under Shift: " .. table.concat(t.lines, " / "))
	-- Bought since the export, by the addon (20 more, on their way by
	-- mail): the newest units first (FIFO sells the oldest first), the
	-- app's lots for the rest.
	mock.now = mock.now + 10
	Q.Record(W.FIREBLOOM, 20, 20000)
	p = ns.Paid(W.FIREBLOOM)
	check(p.units == 120 and p.unit == math.floor((20 * 1000 + 100 * 1400) / 120 + 0.5), "20 bought at 10s since, the app's 100 at 14s: " .. p.unit)
	check(ns.PaidLine(W.FIREBLOOM) == "Pagate 13s 33c l'una · pareggio 14s 4c · oggi ne ricavi 13s 1c: -38s 40c in tutto", "and the line follows: " .. tostring(ns.PaidLine(W.FIREBLOOM)))
	-- More held than any purchase explains: the line says how many it is for.
	ns.db.purchases.log = {}
	C_Item.GetItemCount = function(id) if id == W.FIREBLOOM then return 150 end return 0 end
	check(ns.PaidLine(W.FIREBLOOM) == "Pagate 14s l'una (100 di 150) · pareggio 14s 74c · oggi ne ricavi 13s 1c: -99s in tutto", "part of them: " .. tostring(ns.PaidLine(W.FIREBLOOM)))
	-- A gain says so; no price today, the price paid alone.
	G.Ask = function(id) if id == W.FIREBLOOM then return 2000 end return ask(id) end
	check(ns.PaidLine(W.FIREBLOOM) == "Pagate 14s l'una (100 di 150) · pareggio 14s 74c · oggi ne ricavi 19s: +5g in tutto", "a gain: " .. tostring(ns.PaidLine(W.FIREBLOOM)))
	G.Ask, G.VendorPrice = function() return nil end, function() return nil end
	check(ns.PaidLine(W.FIREBLOOM) == "Pagate 14s l'una (100 di 150) · pareggio 14s 74c", "nothing to sell at today: the price paid alone: " .. tostring(ns.PaidLine(W.FIREBLOOM)))
	G.Ask, G.VendorPrice = ask, vendor
	-- Never bought: nothing said.
	AzerothCapitalAppData.paid = {}
	check(ns.Paid(W.FIREBLOOM) == nil and ns.PaidLine(W.FIREBLOOM) == nil, "no price paid known: no line")
	t = mock.newTooltip()
	mock.tooltipHooks[1](t, { id = W.FIREBLOOM })
	check(not (t.lines[2] or ""):find("Pagate", 1, true), "and none in the tooltip")
end

-- The break-even of what the player crafted: what its reagents cost when it
-- was made, carried on from one craft to the next (ore, bars, the piece),
-- and kept however the market moves since.
do
	local G, Q = ns.Guard, ns.Queue
	local ORE, BAR, PIECE, HERB, VIAL, ELIXIR = 990501, 990502, 990503, 990504, 990505, 990506
	ns.db.schematics[990601] = { name = "Smelt Demo Bar", prof = "Mining", out = BAR, min = 1, max = 1, r = { { ORE, 2 } } }
	ns.db.schematics[990602] = { name = "Demo Piece", prof = "Blacksmithing", out = PIECE, min = 1, max = 1, r = { { BAR, 3 } } }
	ns.db.schematics[990603] = { name = "Demo Elixir", prof = "Alchemy", out = ELIXIR, min = 1, max = 1, r = { { HERB, 1 } } }
	ns.db.purchases.log = {}
	ns.db.produced = {}
	AzerothCapitalAppData.paid = {}
	local counts = {}
	C_Item.GetItemCount = function(id) return counts[id] or 0 end
	-- 6 ore bought at 2s each; three bars smelted, then one piece.
	mock.now = mock.now + 60
	Q.Record(ORE, 6, 1200)
	counts[ORE] = 6
	for _ = 1, 3 do ns.CraftQueue.Produced(990601) counts[ORE] = counts[ORE] - 2 counts[BAR] = (counts[BAR] or 0) + 1 end
	local bar = ns.Paid(BAR)
	check(bar and bar.units == 3 and bar.unit == 400 and bar.made == 3, "a bar cost its two ores: 4s: " .. tostring(bar and bar.unit))
	mock.now = mock.now + 300
	ns.CraftQueue.Produced(990602)
	counts[BAR], counts[PIECE] = 0, 1
	local piece = ns.Paid(PIECE)
	check(piece and piece.unit == 1200, "the piece cost its three bars, which cost their ore: 12s: " .. tostring(piece and piece.unit))
	local even = ns.BreakEven(PIECE)
	check(even == math.ceil(1200 / 0.95), "its break-even at auction: what it cost plus the house's 5 %: " .. tostring(even))
	check(ns.PaidLine(PIECE):find("Costate 12s l'una in materiali · pareggio 12s 64c", 1, true) == 1, "the tooltip's line: " .. tostring(ns.PaidLine(PIECE)))
	-- Ore at 9s now: what the piece cost stays what it cost.
	Q.Record(ORE, 1, 900)
	check(ns.BreakEven(PIECE) == even, "the market rose since: the break-even stays")
	-- Gathered herbs (no price paid, no merchant): the elixir has no cost to say.
	counts[HERB], counts[ELIXIR] = 0, 1
	ns.CraftQueue.Produced(990603)
	check(ns.Paid(ELIXIR) == nil and ns.PaidLine(ELIXIR) == nil, "made of gathered herbs: no cost known, nothing said")
	-- The seller's guard, without the app's floor: under the break-even it
	-- warns; above it, the hover says where the break-even is.
	local a = G.Evaluate(PIECE, 1100, 1, {})
	local warned = false
	for _, l in ipairs(a and a.lines or {}) do if l.text:find("Sotto il tuo minimo", 1, true) then warned = true end end
	check(a and a.floor == even and a.level == "warn" and warned, "posted under what it cost: the guard warns, a loss below it: " .. tostring(a and a.lines[1] and a.lines[1].text))
	a = G.Evaluate(PIECE, 2000, 1, {})
	local said = false
	for _, l in ipairs(a and a.lines or {}) do if l.text:find("Pareggio: 12s 64c", 1, true) then said = true end end
	check(said, "above it: the break-even said on hover")
	ns.db.produced = {}
	ns.db.purchases.log = {}
end

-- ------------------------------------------- essences, in either form
do
	local LESSER, GREATER, ENCHANT = 16202, 16203, 90001
	mock.itemInfo[LESSER] = { "Lesser Eternal Essence", 2, 55, 0, 10, 0, 7, 12, 0 }
	mock.itemInfo[GREATER] = { "Greater Eternal Essence", 2, 60, 0, 10, 0, 7, 12, 0 }
	mock.cachedItems[LESSER], mock.cachedItems[GREATER] = true, true
	local names = { [LESSER] = "Lesser Eternal Essence", [GREATER] = "Greater Eternal Essence" }
	local nameByID = C_Item.GetItemNameByID
	C_Item.GetItemNameByID = function(id) return names[id] or nameByID(id) end
	-- Three crafts of an enchant of two Lesser each: the app's line asks for
	-- six at 1g 60s at most. The scan: Lesser at 1g 50s, Greater at 3g 60s.
	local function world(bags, greater)
		W.state(mock, ns, {})
		local d = AzerothCapitalAppData
		d.crafts = { { spell = ENCHANT, n = 3, profit = 30000, name = "Enchant Demo", r = { { i = LESSER, n = 2 } } } }
		d.shopping = { { i = LESSER, n = 6, cost = 90000, max = 16000, vendor = false, u = { { s = ENCHANT, n = 6 } }, name = "Lesser Eternal Essence" } }
		d.deals = {}
		d.prices[LESSER], d.prices[GREATER] = { 15000, 15000, 30 }, { 36000, 36000, 10 }
		ns.db.scan.items[LESSER] = { 15000, 40, 1, 15000, { 15000, 40 } }
		ns.db.scan.items[GREATER] = greater and { greater, 10, 1, greater, { greater, 10 } } or nil
		C_Item.GetItemCount = function(id) return (bags or {})[id] or 0 end
	end
	world(nil, 36000)
	local r = S.Compute()
	local e = lineOf(r, GREATER)
	check(e and e.need == 2 and e.cost == 72000 and e.max == 48000 and not lineOf(r, LESSER), "two Greater split make the six Lesser, at three times a Lesser's ceiling: " .. tostring(e and e.need))
	-- (Craft by craft: a Greater for the first two Lesser, one held over;
	-- a Greater for the second craft's other one, two held over for the
	-- third: three Lesser bought, as they are 4g 50s.)
	check(e and e.cv and e.cv.i == LESSER and e.cv.way == "split" and e.cv.wanted == 3 and e.cv.direct == 45000 and batch(r, ENCHANT).fit == 3, "the line says what it is for: " .. tostring(e and e.cv and e.cv.wanted) .. " " .. tostring(e and e.cv and e.cv.direct))
	check(S.BuyText(e) == "Compra 2 Greater Eternal Essence da dividere (clic destro): 6 Lesser Eternal Essence a 1g 20s l'una invece di 1g 50s · per 3 Enchant Demo (il resto ce l'hai)", "the sentence: " .. S.BuyText(e))
	local v = N.Verdict(GREATER)
	check(v and v.text == "Compra 2, max 4g 80s" and has(v.context, "da dividere (clic destro)"), "the tooltip's head on the Greater: " .. tostring(v and v.context))
	ns.SetLanguage("en")
	check(S.BuyText(e) == "Buy 2 Greater Eternal Essence to split (right-click): 6 Lesser Eternal Essence at 1g 20s each instead of 1g 50s · for 3 Enchant Demo (you have the rest)", "in English: " .. S.BuyText(e))
	ns.SetLanguage("it")
	-- Auctionator searches the Greater, with its quantity and most to pay.
	local terms = ns.Auctionator.Terms(S.All(r))
	check(#terms == 1 and terms[1].searchString == "Greater Eternal Essence" and terms[1].quantity == 2 and terms[1].maxPrice == 48000, "Auctionator's term: the form to buy")
	-- Five crafts: the third Greater too (its Lesser left over is held for the next craft).
	AzerothCapitalAppData.crafts[1].n = 5
	r = S.Compute()
	e = lineOf(r, GREATER)
	check(e and e.need == 4 and e.cost == 4 * 36000 and e.cv.wanted == 6 and batch(r, ENCHANT).fit == 5, "ten Lesser: four Greater, two left over: " .. tostring(e and e.need) .. " " .. tostring(e and e.cost) .. " " .. tostring(e and e.cv.wanted) .. " " .. tostring(batch(r, ENCHANT).fit))
	-- The two Greater bought wait in the bags: they make the six Lesser, nothing more to buy.
	world({ [GREATER] = 2 }, 36000)
	r = S.Compute()
	check(#r.lines == 0 and batch(r, ENCHANT).fit == 3, "the Greater held cover the Lesser: nothing bought twice")
	check(N.Verdict(LESSER) == nil or N.Verdict(LESSER).kind ~= "buy", "and the Lesser is not offered")
	-- The Greater at 5g: over three Lesser's ceiling, the Lesser as they are.
	world(nil, 50000)
	r = S.Compute()
	e = lineOf(r, LESSER)
	check(e and e.need == 6 and e.cost == 90000 and not e.cv and not lineOf(r, GREATER), "the Greater too dear: six Lesser")
	-- The Greater not on sale at the scan: as before.
	world(nil, nil)
	r = S.Compute()
	check(lineOf(r, LESSER) and lineOf(r, LESSER).need == 6 and not lineOf(r, GREATER), "no Greater on sale: six Lesser")
	-- At the auction house: the chip, its buy page and the line under the price.
	world(nil, 36000)
	mock.commodities[LESSER], mock.commodities[GREATER] = true, true
	A.RefreshChips()
	local chip = A.bar.chips[1]
	check(chip:IsShown() and has(chip.text:GetText(), "Greater Eternal Essence ×2 max 4g 80s"), "the chip: the Greater: " .. tostring(chip.text:GetText()))
	chip:Click()
	local d = ah.CommoditiesBuyFrame.BuyDisplay
	check(ah.selected == GREATER and d.QuantityInput.value == 2, "its buy page: two Greater: " .. tostring(d.QuantityInput.value))
	local ceiling = A.Added(d).ceiling
	check(ceiling and has(ceiling:GetText(), "Prezzo massimo 4g 80s · 2 per 3 Enchant Demo") and has(ceiling:GetText(), "Compra 2 Greater Eternal Essence da dividere (clic destro): 6 Lesser Eternal Essence a 1g 20s l'una"),
		"under the price, what to do with them: " .. tostring(ceiling and ceiling:GetText()))
	-- The recipe's own set (the profession window's «Buy the materials»).
	world(nil, 36000)
	local one = S.ForRecipe(ENCHANT, 3)
	check(one and one.fit == 3 and #one.lines == 1 and one.lines[1].i == GREATER and one.lines[1].need == 2 and one.lines[1].cv, "one recipe's set: the Greater too")
	-- Two crafts: one takes a Greater as it is (two of them), the other three
	-- Lesser, a Greater split. One line of three Greater: the sentence says
	-- the three, and that one of them is to split.
	world(nil, 36000)
	local d = AzerothCapitalAppData
	d.crafts = { { spell = ENCHANT, n = 2, profit = 30000, name = "Enchant Big", r = { { i = GREATER, n = 1 } } },
		{ spell = ENCHANT + 1, n = 1, profit = 30000, name = "Enchant Small", r = { { i = LESSER, n = 3 } } } }
	d.shopping = { { i = GREATER, n = 2, cost = 72000, max = 40000, vendor = false, u = { { s = ENCHANT, n = 2 } }, name = "Greater Eternal Essence" },
		{ i = LESSER, n = 3, cost = 45000, max = 16000, vendor = false, u = { { s = ENCHANT + 1, n = 3 } }, name = "Lesser Eternal Essence" } }
	r = S.Compute()
	e = lineOf(r, GREATER)
	check(e and e.need == 3 and e.cv and e.cv.n == 1 and #r.lines == 1, "one line: two Greater as they are, one to split: " .. tostring(e and e.need))
	check(S.BuyText(e) == "Compra 3 · per 2 Enchant Big e un'altra ricetta · Compra 1 Greater Eternal Essence da dividere (clic destro): 3 Lesser Eternal Essence a 1g 20s l'una invece di 1g 50s (il resto ce l'hai)",
		"the sentence says the three to buy, then the one to split: " .. tostring(e and S.BuyText(e)))
	-- A Greater held covers the first craft's three Lesser; the two left
	-- over are held for the next craft, whose two Lesser nothing is missing of.
	world({ [GREATER] = 1 }, 36000)
	d = AzerothCapitalAppData
	d.crafts = { { spell = ENCHANT, n = 1, profit = 30000, name = "Enchant A", r = { { i = LESSER, n = 1 } } },
		{ spell = ENCHANT + 1, n = 1, profit = 30000, name = "Enchant B", r = { { i = LESSER, n = 2 } } } }
	d.shopping = {}
	r = S.Compute()
	check(#r.lines == 0 and batch(r, ENCHANT).fit == 1 and batch(r, ENCHANT + 1).fit == 1, "one Greater held: both crafts, nothing to buy")
	check(batch(r, ENCHANT + 1).reagents[1].missing == 0 and S.Rest(batch(r, ENCHANT + 1), nil, 9, true) == nil,
		"and nothing said missing for the second: " .. tostring(batch(r, ENCHANT + 1).reagents[1].missing))
	-- One craft of one Lesser: a Greater split counts for less (two Lesser
	-- left over), but its 3g 60s are more gold at once than the 2g 25s there
	-- are to spend: the Lesser as it is, 1g 50s, and the craft fits.
	for _, money in ipairs({ 1000000, 30000 }) do
		world(nil, 36000)
		d = AzerothCapitalAppData
		mock.player.money, d.plan.gold = money, money
		mock.fire("AUCTION_HOUSE_SHOW") -- (the purse as this visit opens)
		d.crafts = { { spell = ENCHANT, n = 1, profit = 30000, name = "Enchant One", r = { { i = LESSER, n = 1 } } } }
		d.shopping = { { i = LESSER, n = 1, cost = 15000, max = 16000, vendor = false, u = { { s = ENCHANT, n = 1 } }, name = "Lesser Eternal Essence" } }
		r = S.Compute()
		if money == 1000000 then
			check(batch(r, ENCHANT).fit == 1 and lineOf(r, GREATER) and lineOf(r, GREATER).need == 1, "gold enough: the Greater, split")
		else
			check(r.spendable == 22500 and batch(r, ENCHANT).fit == 1 and lineOf(r, LESSER) and lineOf(r, LESSER).cost == 15000 and not lineOf(r, GREATER),
				"2g 25s to spend: the Lesser as it is, and the craft fits: " .. tostring(batch(r, ENCHANT).limit))
		end
	end
	C_Item.GetItemNameByID = nameByID
	W.state(mock, ns, {})
end

ah:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")
check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. ((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].m or ""))
check(#mock.violations == 0, "nothing bought: the game's buttons do it")

io.write(string.format("sets tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
