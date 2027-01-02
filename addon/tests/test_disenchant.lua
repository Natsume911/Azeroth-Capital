-- Disenchanting, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_disenchant.lua
--
-- The rules looked up (green armor and weapons, blue, epic, white), the
-- expected value of a disenchant, the tooltip's line with its verdict
-- (disenchant it, a merchant, the auction house; the skill it needs when
-- the character's is too low), the line of a listing at the auction house,
-- the player's own disenchants recorded from the cast, the locked item and
-- the loot window (their average shown from 20), the essences' conversion
-- and the record turned off on a client that lacks what it reads.

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end
local function joined(lines) return table.concat(lines or {}, " / ") end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local D, N = ns.Disenchant, ns.Native

-- ---------------------------------------------------------------- items
local HELM, SWORD, CLOTH_CAP, SHIRT, WHITE_SWORD = 990101, 990102, 990103, 990104, 990105
local SOUL, LESSER_MYSTIC, GREATER_MYSTIC, SMALL_GLOWING = 11083, 11134, 11135, 11138
-- name, quality, ilvl, min level, stack, what a merchant pays, class, subclass, bind, slot
mock.itemInfo[HELM] = { "Demo Scaled Helm", 2, 33, 28, 1, 8600, 4, 3, 2, "INVTYPE_HEAD" }
mock.itemInfo[SWORD] = { "Demo Sword", 2, 33, 28, 1, 8600, 2, 7, 2, "INVTYPE_WEAPON" }
mock.itemInfo[CLOTH_CAP] = { "Demo Blue Cap", 3, 23, 18, 1, 900, 4, 1, 2, "INVTYPE_HEAD" }
mock.itemInfo[SHIRT] = { "Demo Green Shirt", 2, 30, 25, 1, 100, 4, 0, 2, "INVTYPE_BODY" }
mock.itemInfo[WHITE_SWORD] = { "Demo White Sword", 1, 33, 28, 1, 900, 2, 7, 2, "INVTYPE_WEAPON" }
mock.itemInfo[SOUL] = { "Soul Dust", 1, 30, 0, 20, 0, 7, 12, 0 }
mock.itemInfo[LESSER_MYSTIC] = { "Lesser Mystic Essence", 2, 35, 0, 10, 0, 7, 12, 0 }
mock.itemInfo[GREATER_MYSTIC] = { "Greater Mystic Essence", 2, 40, 0, 10, 0, 7, 12, 0 }
mock.itemInfo[SMALL_GLOWING] = { "Small Glowing Shard", 2, 35, 0, 20, 0, 7, 12, 0 }
for _, id in ipairs({ HELM, SWORD, CLOTH_CAP, SHIRT, WHITE_SWORD, SOUL, LESSER_MYSTIC, GREATER_MYSTIC, SMALL_GLOWING }) do mock.cachedItems[id] = true end
local names = { [SOUL] = "Soul Dust", [LESSER_MYSTIC] = "Lesser Mystic Essence", [SMALL_GLOWING] = "Small Glowing Shard" }
C_Item.GetItemNameByID = function(id) return names[id] end

-- The character's professions: none that disenchants, until it learns.
local enchanting
GetProfessions = function() return 1, nil, nil, nil, nil end
GetProfessionInfo = function()
	if enchanting then return "Incantamento", 1, enchanting, 150, 0, 0, 333 end
	return "Alchimia", 1, 165, 225, 0, 0, 171
end

-- Today's prices at this house: Soul Dust nets 20s, a Lesser Mystic
-- Essence 1g 5s, the shard 2g (after the 5 % cut); the helm 90s.
local function prices(helm)
	AzerothCapitalAppData = {
		generated = mock.now - 600, market = ns.Scan.Market(), deals = {}, chars = {},
		prices = { [SOUL] = { 2105, 2105, 900 }, [LESSER_MYSTIC] = { 11052, 11052, 300 }, [SMALL_GLOWING] = { 21052, 21052, 50 },
			[GREATER_MYSTIC] = { 30000, 30000, 100 }, [HELM] = { helm, helm, 100 }, [SWORD] = { helm, helm, 100 } },
	}
end
prices(9000)

local function tooltip(id, link)
	local t = mock.newTooltip(link or mock.link(id))
	mock.tooltipHooks[1](t, { id = id })
	return t
end
local function lineWith(t, part)
	for _, l in ipairs(t.lines) do if has(l, part) then return l end end
	return nil
end
-- The tooltip with Shift held: the options side by side, the details.
local function shiftTip(id, link)
	local before = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	local t = tooltip(id, link)
	IsShiftKeyDown = before
	return t
end
local HINT = "|cff666666Maiusc: dettagli|r"

-- ------------------------------------------------------------ the rules
do
	local armor = D.Yields(2, "armor", 23)
	check(armor and #armor == 3 and armor[1][1] == 10940 and armor[1][2] == 0.75 and armor[1][3] == 4 and armor[1][4] == 6, "green armor of 21-25: 4 to 6 Strange Dust three times in four")
	check(armor[2][1] == 10998 and armor[2][2] == 0.15 and armor[3][1] == 10978 and armor[3][2] == 0.10, "then the Lesser Astral Essence and the shard")
	local weapon = D.Yields(2, "weapon", 23)
	check(weapon[1][2] == 0.15 and weapon[2][2] == 0.75, "a green weapon swaps the dust's and the essence's chances")
	check(D.Yields(2, "armor", 20)[2][1] == 10939 and D.Yields(2, "armor", 21)[2][1] == 10998, "the bands' edges: 20 and 21")
	check(D.Yields(3, "armor", 33)[1][1] == SMALL_GLOWING and #D.Yields(3, "weapon", 63) == 2, "a blue item gives a shard (a Nexus Crystal, rarely, from 56)")
	check(D.Yields(4, "armor", 58)[1][1] == 20725 and D.Yields(4, "weapon", 78)[2][3] == 2 and D.Yields(4, "armor", 78)[1][4] == 2, "an epic gives Nexus Crystals")
	check(D.Yields(1, "armor", 33) == nil and D.Yields(0, "weapon", 33) == nil and D.Yields(5, "weapon", 70) == nil, "white, grey and legendary items give nothing")
	check(D.Skill(15) == 1 and D.Skill(21) == 25 and D.Skill(33) == 75 and D.Skill(60) == 200 and D.Skill(61) == 225, "the skill it needs rises with the item level")
	for _, r in ipairs(D.RULES) do
		local total = 0
		for _, y in ipairs(r[4]) do total = total + y[2] end
		check(math.abs(total - 1) < 1e-9, "every band's chances add up to one: " .. tostring(r[1]) .. " " .. tostring(r[3]))
	end
	local f = D.Facts(HELM)
	check(f and f.quality == 2 and f.gear == "armor" and f.level == 33 and f.skill == 75 and f.band == "2:armor:35", "a green helm: its facts from the client")
	check(D.Facts(SHIRT) == nil and D.Facts(WHITE_SWORD) == nil and D.Facts(SOUL) == nil, "a shirt, a white sword, a material: nothing")
end

-- ---------------------------------------------------- the expected value
do
	-- 0.75 × 3.5 × 20s + 0.20 × 1.5 × 1g 5s + 0.05 × 1 × 2g = 52s 50c + 31s 50c + 10s = 94s.
	local v = D.Value({ ask = 9000, sold = 10, cut = 500, lost = 272, vendor = 8600, r = {
		{ p = 0.75, min = 2, max = 5, ask = 2105 }, { p = 0.20, min = 1, max = 2, ask = 11052 }, { p = 0.05, min = 1, max = 1, ask = 21052 } } })
	check(v.de == 9400 and v.units[1] == 2000 and v.units[2] == 10500 and v.units[3] == 20000, "the expected value of a disenchant: " .. tostring(v.de))
	check(v.auction == 8278 and v.merchant == 8600 and v.best == "disenchant", "against 45s 27c at auction and 86s from a merchant: disenchant it")
	local unknown = D.Value({ ask = 9000, cut = 500, vendor = 8600, r = { { p = 1, min = 1, max = 1 } } })
	check(unknown.de == nil and unknown.best == "unknown", "a result without a price: unknown, never guessed")
	check(D.Value({ ask = 1000, cut = 500, r = { { p = 1, min = 1, max = 1, ask = 1000 } } }).best == "tie", "the same either way: a tie")
	local profit, roi = D.Purchase(9400, 11800)
	check(profit == -2400 and math.abs(roi + 2400 / 11800) < 1e-12, "bought at 1g 18s, it loses 24s")
	check(D.Purchase(nil, 11800) == nil, "and nothing when the value is unknown")
end

-- --------------------------------------------- the tooltip and verdicts
do
	-- No Enchanting: one verdict, the better of a merchant and the auction
	-- house (the same valuation); no disenchant figure but under Shift.
	local t = tooltip(HELM)
	check(t.lines[1] == "Vendilo al mercante | 86s" and #t.lines == 2 and t.lines[2] == HINT, "no Enchanting: the better of a merchant and the auction house, its figure on the right: " .. joined(t.lines))
	check(not lineWith(t, "isincant") and not lineWith(t, "Vendi a") and not lineWith(t, "asta ~"), "no disenchant figure, no second verdict, the options wait for Shift: " .. joined(t.lines))
	check(lineWith(shiftTip(HELM), "Mercante 86s · asta ~45s 27c netti") ~= nil, "under Shift, the options side by side: " .. joined(shiftTip(HELM).lines))
	local shiftKey = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	local st = tooltip(HELM)
	IsShiftKeyDown = shiftKey
	check(lineWith(st, "Un incantatore ne ricaverebbe ~94s") ~= nil and lineWith(st, "Richiede Incantamento 75 (non ce l'hai)") ~= nil, "under Shift, what an enchanter would get: " .. joined(st.lines))
	ns.SetLanguage("en")
	IsShiftKeyDown = function() return true end
	st = tooltip(HELM)
	IsShiftKeyDown = shiftKey
	check(st.lines[1] == "Sell it to a merchant | 86s" and lineWith(st, "Merchant 86s · auction ~45s 27c net") ~= nil and lineWith(st, "An enchanter would get ~94s from it") ~= nil, "in English too: " .. joined(st.lines))
	ns.SetLanguage("it")
	-- An enchanter of 60: still too low.
	enchanting = 60
	check(tooltip(HELM).lines[1] == "Vendilo al mercante | 86s", "a skill of 60 is not 75")
	enchanting = 120
	t = tooltip(HELM)
	check(t.lines[1] == "Disincantalo | ~94s" and t.colors[1].left[2] == 0.86 and t.colors[1].right[1] == 0.85, "an enchanter: disenchant it (green: it earns), what one gives on the right, in gold: " .. joined(t.lines))
	check(lineWith(shiftTip(HELM), "Disincanto ~") == "Disincanto ~94s (stima) · mercante 86s · asta ~45s 27c netti", "the options, the better first, under Shift: " .. joined(shiftTip(HELM).lines))
	check(not lineWith(t, "Al mercante") and not lineWith(t, "Vendi a"), "and the first line does not say to sell it: " .. joined(t.lines))
	-- This line first (no title line above it: the price, the sales a day
	-- and where the prices come from wait for Shift), then the hint.
	check(#t.lines == 2 and t.lines[2] == HINT and not lineWith(t, "Prezzo") and not lineWith(t, "Dati: ") and not lineWith(t, "Se ne vendono"), "one line for the disenchant by default: " .. joined(t.lines))
	local before = #t.lines
	-- The details only under Shift: each result, its chance and value.
	local shift = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	t = tooltip(HELM)
	IsShiftKeyDown = shift
	check(lineWith(t, "75%  2-5 × Soul Dust") and has(lineWith(t, "75%  2-5 × Soul Dust"), "20s l'uno") and lineWith(t, "5%  1 × Small Glowing Shard"), "under Shift: each result with its chance, quantity and value: " .. joined(t.lines))
	check(lineWith(t, "Richiede Incantamento 75 (tu 120)") and lineWith(t, "Stima dalle regole del gioco."), "the skill against the character's, and what the estimate is")
	check(#t.lines > before, "more lines under Shift than without")
	-- At auction it nets more: put it up for auction.
	prices(14866)
	t = tooltip(HELM)
	check(t.lines[1] == "Vendilo all'asta | ~1g 1s" and lineWith(shiftTip(HELM), "isincanto ~") == "Asta ~1g 1s netti · disincanto ~94s (stima) · mercante 86s", "the auction nets 1g 1s: sell it at auction: " .. joined(t.lines))
	-- A merchant pays more than both.
	mock.itemInfo[HELM][6] = 12000
	t = tooltip(HELM)
	check(t.lines[1] == "Vendilo al mercante | 1g 20s" and lineWith(shiftTip(HELM), "isincanto ~") == "Mercante 1g 20s · disincanto ~94s (stima) · asta ~85s 10c netti", "a merchant pays 1g 20s: sell it to a merchant: " .. joined(t.lines))
	mock.itemInfo[HELM][6] = 8600
	prices(9000)
	-- The game's other words.
	ns.SetLanguage("en")
	check(tooltip(HELM).lines[1] == "Disenchant it | ~94s" and tooltip(HELM).lines[2] == "|cff666666Shift: details|r" and lineWith(shiftTip(HELM), "Disenchant ~") == "Disenchant ~94s (estimate) · merchant 86s · auction ~45s 27c net", "in English: " .. joined(tooltip(HELM).lines))
	ns.SetLanguage("it")
	-- A suffix of its own: another suffix's price is no reference.
	local monkey = "|cff1eff00|Hitem:" .. HELM .. "::::::::38::::1:12743|h[Demo Scaled Helm of the Monkey]|h|r"
	check(tooltip(HELM, monkey).lines[1] == "Prezzo all'asta sconosciuto: apri la casa d'aste" and tooltip(HELM, monkey).colors[1].left[2] == 0.76
		and lineWith(shiftTip(HELM, monkey), "Disincanto ~") == "Disincanto ~94s (stima) · mercante 86s · asta: nessun prezzo", "a helm of the Monkey: no auction price, no verdict, in amber: " .. joined(tooltip(HELM, monkey).lines))
	-- Known to sell none here: the disenchant and the merchant compete.
	AzerothCapitalAppData.prices[HELM] = { 9000, 9000, 0 }
	check(tooltip(HELM).lines[1] == "Disincantalo | ~94s" and lineWith(shiftTip(HELM), "isincanto ~") == "Disincanto ~94s (stima) · mercante 86s · asta: non si vende", "the house sells none: " .. joined(tooltip(HELM).lines))
	prices(9000)
	-- A blue cap: a Small Glimmering Shard, no price for it.
	check(tooltip(CLOTH_CAP).lines[1] == "Prezzo all'asta sconosciuto: apri la casa d'aste" and lineWith(shiftTip(CLOTH_CAP), "isincanto") == "Mercante 9s · disincanto: manca un prezzo · asta: nessun prezzo", "a missing price is said: " .. joined(tooltip(CLOTH_CAP).lines))
	-- White, a shirt, a material: no such line.
	for _, id in ipairs({ WHITE_SWORD, SHIRT, SOUL }) do
		check(not lineWith(tooltip(id), "isincant"), "nothing for item " .. id .. ": " .. joined(tooltip(id).lines))
	end
	-- The game's word that the item cannot be disenchanted, when written.
	ITEM_DISENCHANT_NOT_DISENCHANTABLE = "Cannot be disenchanted"
	local tt = mock.newTooltip(mock.link(HELM))
	mock.tooltipHooks[1](tt, { id = HELM, lines = { { leftText = "Demo Scaled Helm" }, { leftText = "Cannot be disenchanted" } } })
	check(not lineWith(tt, "Disincanto ~"), "flagged by the game: nothing")
	check(ns.Disenchant.Never(HELM), "and learned: never offered to buy to disenchant")
	AzerothCapitalDB.noDisenchant = nil
	ITEM_DISENCHANT_NOT_DISENCHANTABLE = nil
	-- The verdict alone (the first line of the tooltip).
	local v = ns.Verdict(HELM, mock.link(HELM))
	check(v == nil or (v.kind ~= "vendor" and v.kind ~= "sell"), "the verdict does not say to sell what is worth more disenchanted: " .. tostring(v and v.text))
end

-- ------------------------------------------------- a listing at the house
do
	local ah = mock.installBlizzardFrames()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	check(N.by["auction:disenchant"].state == "attached", "the listing's tooltip hook attaches: " .. tostring(N.by["auction:disenchant"].why))
	AuctionHouseUtil.SetAuctionHouseTooltip({}, { itemKey = { itemID = HELM }, buyoutAmount = 11800, quantity = 1, owners = { "Seller" } })
	local lines = GameTooltip.lines
	check(lines[#lines] == "Comprarlo per disincantare: perde 24s (-20%)", "bought at 1g 18s it loses 24s, a fifth of the price: " .. joined(lines))
	AuctionHouseUtil.SetAuctionHouseTooltip({}, { itemKey = { itemID = HELM }, buyoutAmount = 8000, quantity = 1 })
	lines = GameTooltip.lines
	check(lines[#lines] == "Comprarlo per disincantare: rende +14s (+18%)", "at 80s it earns 14s: " .. joined(lines))
	-- A browse result: its lowest price. A sword of the same level gives
	-- mostly essence: 1g 42s 13c expected.
	AuctionHouseUtil.SetAuctionHouseTooltip({}, { itemKey = { itemID = SWORD }, minPrice = 15000 })
	lines = GameTooltip.lines
	check(lines[#lines] == "Comprarlo per disincantare: perde 7s 87c (-5%)", "a browse result at 1g 50s: " .. joined(lines))
	enchanting = nil
	AuctionHouseUtil.SetAuctionHouseTooltip({}, { itemKey = { itemID = HELM }, buyoutAmount = 8000, quantity = 1 })
	lines = GameTooltip.lines
	check(lines[#lines] == "Comprarlo per disincantare: rende +14s (+18%) · serve Incantamento 75", "without the skill, it says so: " .. joined(lines))
	enchanting = 120
	AuctionHouseUtil.SetAuctionHouseTooltip({}, { itemKey = { itemID = WHITE_SWORD }, buyoutAmount = 500 })
	check(not has(GameTooltip.lines[#GameTooltip.lines], "disincantare"), "nothing for a white item")
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- ------------------------------------------------- the essences
do
	-- Three lesser net 3 × 1g 5s = 3g 15s; one greater 2g 85s: split it.
	local t = tooltip(GREATER_MYSTIC)
	check(t.lines[1] == "Convertila prima di vendere | +30s" and t.lines[2] == "3 Inferiori valgono più di 1 Superiore", "on the greater: three lesser fetch 30s more: " .. joined(t.lines))
	check(not lineWith(tooltip(LESSER_MYSTIC), "Superiore"), "and nothing on the lesser")
	-- One greater at 4g (3g 80c net): join them.
	AzerothCapitalAppData.prices[GREATER_MYSTIC] = { 40000, 40000, 100 }
	t = tooltip(LESSER_MYSTIC)
	check(t.lines[1] == "Convertile prima di vendere | +65s" and t.lines[2] == "1 Superiore vale più di 3 Inferiori", "on the lesser: one greater fetches 65s more: " .. joined(t.lines))
	check(not lineWith(tooltip(GREATER_MYSTIC), "Inferiori"), "and nothing on the greater")
	-- Worth the same: no line.
	AzerothCapitalAppData.prices[GREATER_MYSTIC] = { 33157, 33157, 100 }
	check(not lineWith(tooltip(LESSER_MYSTIC), "Superiore") and not lineWith(tooltip(GREATER_MYSTIC), "Inferiori"), "worth the same: nothing either way")
	check(D.Conversion(100, 250) == "split" and select(2, D.Conversion(100, 330)) == 30 and D.Conversion(nil, 300) == nil, "the rule")
	AzerothCapitalAppData.prices[GREATER_MYSTIC] = { 30000, 30000, 100 }
end

-- ------------------------- an essence valued at the better of its forms
do
	local before = enchanting
	enchanting = 150
	-- The Greater at 3g (2g 85s net): a third of it is less than a Lesser's 1g 5s.
	local a = D.Advice(HELM)
	check(a.value.units[2] == 10500 and a.value.de == 9400, "a Lesser worth more as it is: as today: " .. tostring(a.value.units[2]))
	check(D.UnitHere(LESSER_MYSTIC) == 10500 and D.UnitHere(GREATER_MYSTIC) == 31500, "a Greater split fetches three Lesser: 3g 15s")
	-- The Greater at 4g (3g 80c net): each Lesser counts a third of it, 1g 26s 66c.
	-- 0.75 × 3.5 × 20s + 0.20 × 1.5 × 1g 26s 66c + 0.05 × 2g = 1g 50s 50c.
	AzerothCapitalAppData.prices[GREATER_MYSTIC] = { 40000, 40000, 100 }
	a = D.Advice(HELM)
	check(a.value.units[2] == 12666 and a.value.de == 10050, "the Lesser at a third of the Greater: " .. tostring(a.value.units[2]) .. " " .. tostring(a.value.de))
	check(D.UnitHere(LESSER_MYSTIC) == 12666 and D.UnitHere(GREATER_MYSTIC) == 38000, "what one held is worth too")
	check(D.CraftOffer(HELM) == nil or D.CraftOffer(HELM).unit == 10050, "a craft's disenchant outlet counts the same")
	-- The player's own disenchants: their essences at the same value.
	local saved = AzerothCapitalDB.disenchants
	AzerothCapitalDB.disenchants = { bands = { ["2:armor:35"] = { n = 20, r = { [SOUL] = 70, [LESSER_MYSTIC] = 6 } } }, log = {} }
	check(select(1, D.Observed(D.Facts(HELM), 500)) == 7000 + 3800, "70 dust at 20s, 6 Lesser at 1g 26s 66c in 20")
	AzerothCapitalDB.disenchants = saved
	-- No price for the Greater: the Lesser as it is, never guessed.
	AzerothCapitalAppData.prices[GREATER_MYSTIC] = nil
	a = D.Advice(HELM)
	check(a.value.units[2] == 10500 and D.UnitHere(GREATER_MYSTIC) == nil, "the other one's price missing: as today")
	AzerothCapitalAppData.prices[GREATER_MYSTIC] = { 30000, 30000, 100 }
	enchanting = before
	-- The purchase by way of the other essence, in words.
	local b = { way = "split", n = 2, cost = 72000, wanted = 6, direct = 90000 }
	check(D.BuyText(b, "Greater Eternal Essence", "Lesser Eternal Essence") == "Compra 2 Greater Eternal Essence da dividere (clic destro): 6 Lesser Eternal Essence a 1g 20s l'una invece di 1g 50s", D.BuyText(b, "Greater Eternal Essence", "Lesser Eternal Essence"))
	ns.SetLanguage("en")
	check(D.BuyText(b, "Greater Eternal Essence", "Lesser Eternal Essence") == "Buy 2 Greater Eternal Essence to split (right-click): 6 Lesser Eternal Essence at 1g 20s each instead of 1g 50s", "in English")
	local j = { way = "join", n = 9, cost = 96000, wanted = 3 }
	check(D.BuyText(j, "Lesser Eternal Essence", "Greater Eternal Essence") == "Buy 9 Lesser Eternal Essence to combine (right-click): 3 Greater Eternal Essence at 3g 20s each", "combined, fewer on sale as they are")
	ns.SetLanguage("it")
end

-- ------------------------------------------ not sold for less than its dust
--
-- A piece the tooltip says to disenchant is on no list of things to sell:
-- not the merchant's one press, not the posts, not the bank's goods.
do
	local before, T = enchanting, ns.Terminal
	local bags = mock.containers[0]
	prices(9000)
	local function at(rank, bank)
		enchanting = rank
		mock.containers[0] = { { itemID = HELM, stackCount = 1, hyperlink = mock.link(HELM) } }
		mock.fire("BAG_UPDATE", 0)
		mock.fire("BAG_UPDATE_DELAYED")
		ns.Moved()
		local out, yours = T.LocalStock()
		local sold, mine
		for _, l in ipairs(out) do if l.i == HELM then sold = l end end
		for _, l in ipairs(yours) do if l.i == HELM then mine = l end end
		return sold, mine, T.Junk()
	end
	local sold, mine, junk = at(nil)
	check(sold and sold.action == "vendor" and not mine and junk and junk.want[HELM] == 1, "no enchanter: a merchant gives more than the auction house: " .. tostring(sold and sold.action))
	check(ns.Errands.Frees({ [HELM] = 1 }) ~= nil, "and it is sold there")
	sold, mine, junk = at(50)
	check(sold and junk and not mine, "too little Enchanting for it: sold as well")
	sold, mine, junk = at(150)
	check(sold == nil and junk == nil and mine and mine.unit == 9400 and mine.value == 9400, "an enchanter: kept, at what it gives: " .. tostring(mine and mine.unit))
	check(has(joined(tooltip(HELM).lines), "Disincantalo"), "as its tooltip says: " .. joined(tooltip(HELM).lines))
	for _, p in ipairs(ns.Queue.OwnPosts()) do check(p.i ~= HELM, "and not among the posts") end
	-- At 2g the auction house is better: that is where it goes, for an
	-- enchanter too.
	prices(20000)
	sold, mine = at(150)
	check(sold and sold.action == "sell" and not mine, "worth more as it is: sold")
	prices(9000)
	mock.containers[0], enchanting = bags, before
	mock.fire("BAG_UPDATE", 0)
	mock.fire("BAG_UPDATE_DELAYED")
	ns.Moved()
end

-- ----------------------------------------- the player's own disenchants
local function disenchant(loot, opts)
	opts = opts or {}
	mock.containers[2] = { { itemID = HELM, stackCount = 1, locked = true } }
	mock.fire("ITEM_LOCK_CHANGED", 2, 1)
	mock.fire("UNIT_SPELLCAST_START", "player", "Cast-3-1", opts.spell or 13262)
	if opts.interrupted then
		mock.fire("UNIT_SPELLCAST_INTERRUPTED", "player", "Cast-3-1", opts.spell or 13262)
	else
		mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-1", opts.spell or 13262)
	end
	mock.containers[2] = nil
	mock.loot = loot
	mock.fire("LOOT_READY", false)
	mock.fire("LOOT_OPENED", false)
	mock.fire("LOOT_CLOSED")
	mock.loot = {}
end
local SOURCE = "Item-5555-0-4000000012345678"
do
	check(N.by.disenchant.state == "attached", "the record attaches at login")
	check(AzerothCapitalDB.disenchants == nil, "nothing saved before the first disenchant")
	disenchant({ { link = mock.link(SOUL), quantity = 3, source = SOURCE } })
	local s = AzerothCapitalDB.disenchants
	local band = s and s.bands["2:armor:35"]
	check(band and band.n == 1 and band.r[SOUL] == 3, "a disenchant recorded: the band and what came out")
	check(#s.log == 1 and s.log[1].i == HELM and s.log[1].q == 2 and s.log[1].l == 33 and s.log[1].r[SOUL] == 3, "and in the log: the item, its quality, its level")
	-- Cancelled, someone else's loot, another spell: nothing.
	disenchant({ { link = mock.link(SOUL), quantity = 2, source = SOURCE } }, { interrupted = true })
	disenchant({ { link = mock.link(SOUL), quantity = 2, source = "Creature-0-1-0-1-1-1" } })
	disenchant({ { link = mock.link(SOUL), quantity = 2, source = SOURCE } }, { spell = 2330 })
	-- A cast the client keeps secret (in an encounter) is not read.
	issecretvalue = function(v) return v == "secret" end
	mock.containers[2] = { { itemID = HELM, stackCount = 1, locked = true } }
	mock.fire("UNIT_SPELLCAST_START", "secret", "Cast-3-1", 13262)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "secret", "Cast-3-1", 13262)
	mock.containers[2] = nil
	mock.loot = { { link = mock.link(SOUL), quantity = 2, source = SOURCE } }
	mock.fire("LOOT_OPENED", false)
	mock.fire("LOOT_CLOSED")
	mock.loot = {}
	issecretvalue = nil
	check(band.n == 1 and band.r[SOUL] == 3, "an interrupted cast, a creature's loot, another spell, a secret cast: nothing recorded")
	-- They count from the first, beside the rules' 60: 45 Soul Dust and 4
	-- essences in 19 are 69s 47c each, (60 × 94s + 19 × 69s 47c) / 79.
	for _ = 1, 14 do disenchant({ { link = mock.link(SOUL), quantity = 3, source = SOURCE } }) end
	for _ = 1, 4 do disenchant({ { link = mock.link(LESSER_MYSTIC), quantity = 1, source = SOURCE } }) end
	check(band.n == 19, "nineteen disenchants: " .. tostring(band.n))
	check(lineWith(shiftTip(HELM), "Disincanto ~") == "Disincanto ~88s 10c (stima; contati i tuoi: 19) · mercante 86s · asta ~45s 27c netti", "nineteen of them are in the figure: " .. joined(shiftTip(HELM).lines))
	local shift = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	check(lineWith(tooltip(HELM), "I tuoi disincanti di questa fascia: 19 (le regole contano come 60)"), "and the count under Shift: " .. joined(tooltip(HELM).lines))
	IsShiftKeyDown = shift
	-- The twentieth: 45 Soul Dust, 4 essences and a shard in 20 disenchants,
	-- 76s each at today's prices: one more of 80.
	disenchant({ { link = mock.link(SMALL_GLOWING), quantity = 1, source = SOURCE } })
	check(lineWith(shiftTip(HELM), "Disincanto ~") == "Disincanto ~89s 50c (stima; contati i tuoi: 20) · mercante 86s · asta ~45s 27c netti", "the twentieth changes nothing but its share: " .. joined(shiftTip(HELM).lines))
	-- The log is capped; the bands keep counting.
	for _ = 1, 105 do D.Record(HELM, D.Facts(HELM), { [SOUL] = 3 }) end
	-- With so much dust disenchanting it gives less than a merchant pays.
	check(has(joined(tooltip(HELM).lines), "Vendilo al mercante"), "the verdict follows the player's own results: " .. joined(tooltip(HELM).lines))
	-- Four swords that gave dust only, where three in four give an essence:
	-- the rules are wrong there, the lower value counts and it says so.
	local swords = { n = 4, r = { [SOUL] = 14 } }
	local kept = s.bands["2:weapon:35"]
	s.bands["2:weapon:35"] = swords
	local a = D.Advice(SWORD, mock.link(SWORD))
	check(a and a.dropped and a.value.de == 7000 and has(joined(D.Details(a)[#D.Details(a) - 1] or {}), "non tornano con le regole: conta il valore più basso"), "contradicted rules: " .. tostring(a and a.value.de))
	swords.n, swords.r[SOUL] = 24, 84
	a = D.Advice(SWORD, mock.link(SWORD))
	check(a and a.dropped and a.value.de == 7000 and has(select(2, D.Line(a)), "disincanto ~70s (la media dei tuoi 24)"), "from twenty only the player's own count: " .. tostring(a and select(2, D.Line(a))))
	s.bands["2:weapon:35"] = kept
	check(#s.log == D.LOG and band.n == 125, "the log keeps the last " .. D.LOG .. ", the band counts all: " .. #s.log .. " " .. band.n)
	-- A different item of another band: its own count.
	mock.containers[2] = { { itemID = SWORD, stackCount = 1, locked = true } }
	D.locked = nil
	mock.fire("UNIT_SPELLCAST_START", "player", "Cast-3-2", 13262)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-2", 13262)
	mock.containers[2] = nil
	mock.loot = { { link = mock.link(LESSER_MYSTIC), quantity = 2, source = SOURCE } }
	mock.fire("LOOT_OPENED", false)
	mock.loot = {}
	check(s.bands["2:weapon:35"] and s.bands["2:weapon:35"].n == 1 and s.bands["2:weapon:35"].r[LESSER_MYSTIC] == 2, "a sword, found locked in the bags: the weapons' band")
	-- The record is saved data only.
	check(type(s.bands) == "table" and s.log[#s.log].i == SWORD, "saved in AzerothCapitalDB")
end

-- ------------------------------------- a client without what it reads
do
	local slotInfo = GetLootSlotInfo
	GetLootSlotInfo = nil
	N.Set("disenchant", "waiting")
	check(D.Attach() == false and N.by.disenchant.state == "off" and has(N.by.disenchant.why, "GetLootSlotInfo"), "no GetLootSlotInfo: the record is off, and why")
	ns.Selftest(true)
	local row
	for _, r in ipairs(AzerothCapitalDB.selftest.r) do if r.n == "Nel gioco: Disincanto: i tuoi risultati" then row = r end end
	check(row and row.ok == false and has(row.x, "spento: manca GetLootSlotInfo"), "/ac selftest says so: " .. tostring(row and row.x))
	local n = AzerothCapitalDB.disenchants.bands["2:armor:35"].n
	disenchant({ { link = mock.link(SOUL), quantity = 3, source = SOURCE } })
	check(AzerothCapitalDB.disenchants.bands["2:armor:35"].n == n, "and nothing is recorded")
	AzerothCapitalDB.disenchants = nil -- (none of his own from here)
	check(tooltip(HELM).lines[1] == "Disincantalo | ~94s", "the tooltip line stays")
	GetLootSlotInfo = slotInfo
	N.Set("disenchant", "waiting")
	check(D.Attach() == true, "back on with it")
	check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. joined((function() local t = {} for _, e in ipairs(AzerothCapitalDB.errors or {}) do t[#t + 1] = e.m end return t end)()))
end

-- ------------------------------------------------ a bound copy, a worn one
do
	-- At auction it nets the most (1g 1s): the usual word is to post it.
	prices(14866)
	local t = tooltip(HELM)
	check(t.lines[1] == "Vendilo all'asta | ~1g 1s", "an unbound copy: sell it at auction")
	-- The same helm, soulbound in the bags (the tooltip's binding line):
	-- no auction for it, so disenchanting is the word.
	Enum.TooltipDataLineType = Enum.TooltipDataLineType or { ItemBinding = 20 }
	local bound = { id = HELM, lines = { { type = Enum.TooltipDataLineType.ItemBinding, bonding = 3, leftText = "Soulbound" } } }
	t = mock.newTooltip(mock.link(HELM))
	mock.tooltipHooks[1](t, bound)
	local shiftKey = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	local st = mock.newTooltip(mock.link(HELM))
	mock.tooltipHooks[1](st, bound)
	IsShiftKeyDown = shiftKey
	local line = lineWith(st, "isincanto ~")
	check(t.lines[1] == "Disincantalo | ~94s" and line and has(line, "asta: è vincolato") and not has(joined(st.lines), "Vendilo all'asta"), "a bound copy: never the auction house: " .. joined(st.lines))
	check(not has(t.lines[1], "Vendi a"), "and the first line does not say to sell it at auction: " .. tostring(t.lines[1]))
	-- The binding line read from older tooltip data (its fields in args).
	local old = { id = HELM, lines = { { type = Enum.TooltipDataLineType.ItemBinding, args = { { field = "bonding", intVal = 3 } } } } }
	check(ns.ItemState(old) == "bound", "the binding read from args too")
	check(ns.ItemState({ id = HELM, lines = { { leftText = ITEM_SOULBOUND or "Soulbound" } } }) == (ITEM_SOULBOUND and "bound" or nil), "or from the client's own word for it")
	check(ns.ItemState({ id = HELM, lines = { { type = Enum.TooltipDataLineType.ItemBinding, bonding = 7 } } }) == nil, "bind on equip, not yet bound: still tradable")
	-- Worn: nothing to sell or disenchant.
	local location = C_Item.GetItemLocation
	C_Item.GetItemLocation = function(guid) return { IsEquipmentSlot = function() return guid == "Item-worn" end } end
	t = mock.newTooltip(mock.link(HELM))
	mock.tooltipHooks[1](t, { id = HELM, guid = "Item-worn" })
	check(has(t.lines[1], "Lo indossi") and not lineWith(t, "isincanto ~"), "a worn piece: «Lo indossi», no disenchant line: " .. joined(t.lines))
	t = mock.newTooltip(mock.link(HELM))
	mock.tooltipHooks[1](t, { id = HELM, guid = "Item-in-bags" })
	check(t.lines[1] == "Vendilo all'asta | ~1g 1s", "a copy in the bags still gets its advice: " .. joined(t.lines))
	C_Item.GetItemLocation = location
	prices(9000)
end

-- ------------------------------------------- gear crafted to disenchant
do
	prices(9000)
	local saved = AzerothCapitalDB.disenchants
	AzerothCapitalDB.disenchants = nil
	local LEATHER, PATTERN, UPGRADE = 2318, 990201, 990202
	mock.itemInfo[LEATHER] = { "Light Leather", 1, 10, 0, 20, 10, 7, 6, 0 }
	mock.cachedItems[LEATHER] = true
	AzerothCapitalAppData.prices[LEATHER] = { 300, 300, 2000 }
	AzerothCapitalDB.schematics[PATTERN] = { name = "Demo Helm Pattern", prof = "Leatherworking", out = HELM, min = 1, max = 1, r = { { LEATHER, 4 } } }
	local C, K, P = ns.CraftQueue, ns.NativeCraft, ns.Planner
	local function listed() if P and P.Listed then P.Listed() end end
	listed()
	enchanting = nil
	local v = C.Value(PATTERN)
	check(v and v.outlet ~= "disenchant" and v.disenchant == nil, "no Enchanting: the helm is sold, as ever")
	enchanting = 150
	-- 94s a helm disenchanted; the Soul Dust's sales allow 8 a day (22 of
	-- its 90 a day, 2.625 an item).
	local offer = D.CraftOffer(HELM)
	check(offer and offer.unit == 9400 and offer.cap == 8 and offer.observed == nil and offer.skill == 75, "an enchanter: 94s a helm disenchanted, 8 a day: " .. tostring(offer and offer.unit) .. " " .. tostring(offer and offer.cap))
	v = C.Value(PATTERN)
	check(v.outlet == "disenchant" and v.disenchant == 9400 and v.revenue == 9400 and v.cost == 1200 and v.profit == 8200, "it gives more disenchanted than sold: its one outlet: " .. tostring(v.outlet) .. " " .. tostring(v.profit))
	check(v.auction and v.auction < 9400 and v.merchant == 8600, "the auction and the merchant still said, not counted")
	local many = C.Value(PATTERN, nil, 9)
	check(many.outlet ~= "disenchant" and many.disenchant == nil, "nine at once, more than the results' sales allow a day: sold")
	check(C.Value(PATTERN, nil, 8).outlet == "disenchant", "eight: disenchanted")
	-- The path to 300 values its crafts as the app's path does: sold, never
	-- disenchanted; the memo it borrows keeps the third outlet for the rest.
	local shared = {}
	check(C.Value(PATTERN, ns.Leveling.PathMemo(shared)).outlet ~= "disenchant" and C.Value(PATTERN, shared).outlet == "disenchant",
		"the path sells, the profession window still disenchants with the same prices")
	check(has(K.ProfitText(v), "+82s") and has(K.ProfitText(v), "(disincanto ~94s)"), "the recipe's label: " .. tostring(K.ProfitText(v)))
	check(has(K.Facts(v), "ricavo 94s (da disincantare)"), "its pane: " .. tostring(K.Facts(v)))
	-- Too little Enchanting, a material of another recipe, a tool, worn: sold.
	enchanting = 50
	check(C.Value(PATTERN).outlet ~= "disenchant", "Enchanting 50, under the 75 it needs: sold")
	enchanting = 150
	AzerothCapitalDB.schematics[UPGRADE] = { name = "Demo Helm Upgrade", prof = "Leatherworking", out = SWORD, min = 1, max = 1, r = { { HELM, 1 }, { LEATHER, 2 } } }
	listed()
	check(D.CraftOffer(HELM) == nil and C.Value(PATTERN).outlet ~= "disenchant", "a recipe uses the helm as a material: never disenchanted")
	AzerothCapitalDB.schematics[UPGRADE] = nil
	listed()
	C.TOOLS[HELM] = { en = "Demo Tool" }
	check(D.CraftOffer(HELM) == nil, "a profession tool: never disenchanted")
	C.TOOLS[HELM] = nil
	local equipped = IsEquippedItem
	IsEquippedItem = function(id) return id == HELM end
	check(D.CraftOffer(HELM) == nil, "the character wears one: never disenchanted")
	IsEquippedItem = equipped
	-- A result nobody is known to buy: no outlet (no line on a missing figure).
	AzerothCapitalAppData.prices[SMALL_GLOWING] = { 21052, 21052, -1 }
	check(D.CraftOffer(HELM) == nil, "a result's sales unknown: no outlet")
	prices(9000)
	AzerothCapitalAppData.prices[LEATHER] = { 300, 300, 2000 }
	-- The player's own disenchants of its band beside the rules' 60: 70 Soul
	-- Dust and 6 Lesser Mystic in 20 = 3.5 × 20s + 0.3 × 1g 5s = 1g 1s 50c.
	AzerothCapitalDB.disenchants = { bands = { ["2:armor:35"] = { n = 20, r = { [SOUL] = 70, [LESSER_MYSTIC] = 6 } } }, log = {} }
	offer = D.CraftOffer(HELM)
	check(offer and offer.unit == 9588 and offer.observed == 20, "the player's own twenty are in it: " .. tostring(offer and offer.unit))
	v = C.Value(PATTERN)
	check(v.disenchant == 9588 and v.offer and v.offer.observed == 20, "and the recipe's value carries it")
	AzerothCapitalDB.disenchants.bands["2:armor:35"] = { n = 1, r = { [SOUL] = 2 } }
	check(D.CraftOffer(HELM).unit == 9311 and D.CraftOffer(HELM).observed == 1, "and the first already: " .. tostring(D.CraftOffer(HELM).unit))
	-- The product's worth for its tooltip carries the same outlet.
	AzerothCapitalDB.disenchants = nil
	local w = C.ProductWorth(HELM)
	check(w and w.outlet == "disenchant" and w.disenchant == 9400 and w.offer and w.offer.cap == 8, "the product's worth: disenchanted, the same figure")
	AzerothCapitalDB.schematics[PATTERN] = nil
	AzerothCapitalDB.disenchants = saved
	listed()
	enchanting = nil
end

io.write(string.format("disenchant tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
