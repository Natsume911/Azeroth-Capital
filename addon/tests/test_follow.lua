-- «Seguimi» (Follow.lua): what the player starts stays the one step until it
-- is finished. A profession from the materials to the next rank, through
-- the auction house, the mailbox, the merchant, the profession window and
-- the trainer; a recipe from «Compra i materiali» to its sale; what waits
-- and for what; the bar on screen, the buttons that start and stop it. Lua
-- 5.1:
--
--   cd addon/tests && lua5.1 test_follow.lua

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalDB.settings.autoMail, AzerothCapitalDB.settings.autoBank = false, false
local C, L, F, H, S, E, A, K, U = ns.CraftQueue, ns.Leveling, ns.Follow, ns.Home, ns.Session, ns.Errands, ns.NativeAuction, ns.NativeCraft, ns.Hud

-- Bags and bank apart: what the game counts.
local bags, bank = { [2447] = 3, [765] = 10, [3371] = 0 }, {}
C_Item.GetItemCount = function(id, withBank) return (bags[id] or 0) + (withBank and bank[id] or 0) end
local gold = 50000
GetMoney = function() return gold end
S.startMoney = gold

local PEACEBLOOM, SILVERLEAF, VIAL, ROOT = 2447, 765, 3371, 2449
local guid = UnitGUID("player")
local function path()
	return {
		name = "Alchemy", from = 60, to = 150, target = 300, crafts = 126, cost = 16200, recipes = 750, back = 1400, net = 15550, at = mock.now - 3600,
		steps = {
			{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118, made = 22, kept = 0, ah = 5, ve = 17,
				m = { { PEACEBLOOM, 22, 3, 19, 0, 1900, "auction", 0, "Peacebloom" }, { SILVERLEAF, 22, 10, 12, 0, 700, "auction", 0, "Silverleaf" }, { VIAL, 22, 0, 22, 0, 440, "vendor", 0, "Empty Vial" } }, t = {} },
			{ k = "r", rank = "journeyman", n = "Lavorante", a = 75, b = 150, lv = 10, fs = 50, how = "trainer", basis = "guides", places = { { "alliance", "Trainer A", "Elwynn Forest", "Goldshire" } }, t = {} },
			{ k = "c", id = 3170, n = "Elixir of Lion's Strength", a = 75, b = 110, y = 90, g = 130, x = 44, c = 5000, r = 250, v = 0, l = "trainer_estimated", ls = 85, li = 0, p = 2454, made = 44, kept = 0, ah = 0, ve = 44,
				m = { { PEACEBLOOM, 44, 0, 44, 0, 4400, "auction", 0, "Peacebloom" }, { ROOT, 88, 0, 88, 10, 600, "auction", 0, "Earthroot" }, { VIAL, 44, 0, 44, 0, 880, "vendor", 0, "Empty Vial" } }, t = {} },
		},
		buy = { { PEACEBLOOM, 63, 0, 6300, false, "Peacebloom" }, { SILVERLEAF, 12, 0, 700, false, "Silverleaf" }, { ROOT, 88, 0, 600, false, "Earthroot" }, { VIAL, 66, 0, 1320, true, "Empty Vial" } },
	}
end
AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), prices = { [PEACEBLOOM] = { u = 100, m = 100 }, [SILVERLEAF] = { u = 60, m = 60 }, [ROOT] = { u = 7, m = 7 }, [118] = { u = 900, m = 900 }, [2454] = { u = 1500, m = 1500 } }, deals = {}, chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = path() } } } }
local skill, cap = 62, 75
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = skill, maxSkillLevel = cap } end
local learned = { [2330] = true }
C_TradeSkillUI.GetRecipeInfo = function(id)
	local names = { [2330] = "Minor Healing Potion", [3170] = "Elixir of Lion's Strength" }
	if not names[id] then return nil end
	return { recipeID = id, name = names[id], learned = learned[id] == true, relativeDifficulty = 1, numSkillUps = 1 }
end
AzerothCapitalDB.schematics = {
	[2330] = { name = "Minor Healing Potion", prof = "Alchemy", out = 118, min = 1, max = 1, r = { { PEACEBLOOM, 1 }, { SILVERLEAF, 1 }, { VIAL, 1 } } },
	[3170] = { name = "Elixir of Lion's Strength", prof = "Alchemy", out = 2454, min = 1, max = 1, r = { { PEACEBLOOM, 1 }, { ROOT, 2 }, { VIAL, 1 } } },
}
ns.Char().recipes = { [2330] = { prof = "Alchemy" } }
local prof = { name = "Alchemy", rank = 62, max = 75 }
ns.Char().professions = { prof }
AzerothCapitalDB.places = {
	["npc:1"] = { k = "trainer", n = "Trainer A", id = 1, map = 1429, x = 40, y = 60, z = "Elwynn Forest", f = "Alliance", at = mock.now, t = "alchemy" },
	["auctioneer:1"] = { k = "auction", n = "Auctioneer", map = 1453, x = 60, y = 70, z = "Stormwind City", f = "Alliance", at = mock.now },
	["mailbox:1"] = { k = "mail", n = "Mailbox", map = 1453, x = 61, y = 71, z = "Stormwind City", f = "Alliance", at = mock.now },
	["npc:3"] = { k = "bank", n = "Banker", id = 3, map = 1453, x = 63, y = 73, z = "Stormwind City", f = "Alliance", at = mock.now },
	["npc:2"] = { k = "merchant", n = "Vial Seller", id = 2, map = 1453, x = 62, y = 72, z = "Stormwind City", f = "Alliance", at = mock.now },
}
AzerothCapitalDB.merchants = { [2] = { name = "Vial Seller", at = mock.now, faction = "Alliance", items = { { i = VIAL, p = 20, n = 1 } } } }
ns.RankGuide.where = { ["Trainer A"] = { id = 1, map = 1429, x = 40, y = 60, zone = "Elwynn Forest", area = "Goldshire" } }
-- What the plan would do with the same bags, so that something competes.
AzerothCapitalAppData.chars[guid].posts = { { i = 858, n = 5, u = 900, t = "Lesser Healing Potion" } }
bags[858] = 5

local function bump()
	mock.now = mock.now + 61
	mock.fire("BAG_UPDATE_DELAYED")
	mock.fire("PLAYER_MONEY")
end
local function hero()
	bump()
	return H.Hero()
end
local function at(h, title, kind, label, why)
	local b = h.button or {}
	check(h.source == "follow" and has(h.title, title) and b.kind == kind and (label == nil or has(b.label, label)),
		string.format("%s: %s | %s | %s %s", why, tostring(h.source), tostring(h.title), tostring(b.kind), tostring(b.label)))
end

-- ------------------------------------------------------ nothing followed
do
	check(F.Get() == nil and F.Task() == nil and F.BarText() == nil and F.State() == nil, "nothing followed: nothing said")
	local h = hero()
	check(h.source ~= "follow", "and Today is what it was: " .. tostring(h.title))
	check(not U.Wanted() and not U.Allowed(), "nor a bar on screen")
	check(F.CanPath("alchemy") and not F.CanPath("herbalism") and not F.CanPath("tailoring"), "a profession that crafts, the character's own, under 300")
	check(F.Path("tailoring") == nil and F.Get() == nil, "one the character has not: nothing")
end

-- -------------------------------------------------- a profession, to 300
do
	check(F.Path("alchemy") == true and F.Get() == "path" and F.IsPath("alchemy") and F.IsPath() and not F.IsPath("tailoring"), "«Portami a 300»")
	check(U.Wanted() and U.Allowed() and U.frame and U.frame:IsShown() and not U.On(), "the bar comes on screen with the option still off")
	local h = hero()
	at(h, "Compra all'asta 23 Peacebloom, 16 Silverleaf", "guide", "Portami", "away from everything: what to buy, and the way there")
	-- What it costs, and what for: on Today and on the bar.
	check(has(h.detail, "Circa ") and has(h.detail, ", per creare Minor Healing Potion") and has(select(2, U.Lines(h)), "Circa "), "the gold it takes and for what: " .. tostring(h.detail) .. " | " .. tostring(select(2, U.Lines(h))))
	check(F.BarText() == "Alchimia 62/300 · fino a 75: 13 creazioni" or has(F.BarText(), "Alchimia 62/300 · fino a 75: "), "the bar's line: " .. tostring(F.BarText()))
	check(math.abs(select(2, F.BarText()) - 62 / 300) < 1e-9, "its share of 300")
	check(has(h.detail, "Alchimia 62/300"), "Today says how far too: " .. tostring(h.detail))

	mock.fire("AUCTION_HOUSE_SHOW")
	h = hero()
	local B = ns.Basket
	at(h, "Compra all'asta 23 Peacebloom", "none", nil, "at the auction house, before the plan's goods to post: its list is beside the window, with its own button")
	check(B.Shown() and #B.st.lines == 2 and has(B.st.what[1], "Alchimia fino a "), "the list: what is followed, and up to where: " .. tostring(B.st and B.st.what[1]))
	B.Close()
	h = hero()
	at(h, "Compra all'asta 23 Peacebloom", "guide", "Apri la tua spesa", "the list closed: its button opens it again")
	check(type(A.recipe) == "table" and A.recipe.follow == "path", "the strip on what is followed")
	local lines, sets = A.Lines()
	local names = {}
	for i, e in ipairs(lines) do names[i] = e.i .. "x" .. e.need end
	check(table.concat(names, ",") == PEACEBLOOM .. "x23," .. SILVERLEAF .. "x16", "its materials alone: " .. table.concat(names, ","))
	check(sets and has(ns.Sets.What(sets), "Minor Healing Potion"), "and what they are for")

	-- Bought: on their way, at the mailbox.
	mock.fire("AUCTION_HOUSE_CLOSED")
	ns.Char().incoming = nil
	local have = ns.Planner.Have
	ns.Planner.Have = function() return function(id) return (bags[id] or 0) + (bank[id] or 0) + ((id == PEACEBLOOM and 23) or (id == SILVERLEAF and 16) or 0) end end
	h = hero()
	at(h, "Ritira i materiali dalla posta", "guide", "Portami", "bought: the mailbox next")
	ns.Planner.Have = have
	bags[PEACEBLOOM], bags[SILVERLEAF] = 26, 26
	h = hero()
	at(h, "Compra 26 Empty Vial da un mercante", "guide", "Portami", "then the vials, from a merchant")
	local vendor = L.MerchantLines()
	check(#vendor == 1 and vendor[1].i == VIAL and vendor[1].n == 26 and vendor[1].ready, "the merchant's list has them, ready to buy")

	bags[VIAL] = 26
	h = hero()
	check(h.source == "follow" and h.button.kind == "open" and h.button.prof and has(h.title, "Crea 20 Minor Healing Potion (fino a 75)"), "all in the bags: the profession to open: " .. tostring(h.title) .. " " .. tostring(h.button.kind))
	check(h.button.spell == 2330, "and the recipe picked as it opens")
	mock.fire("TRADE_SKILL_SHOW")
	h = hero()
	at(h, "Crea 20 Minor Healing Potion", "guide", "Crea 20", "at the window: craft, in one click")
	local got
	local craft = C.CraftSpell
	C.CraftSpell = function(spell, n) got = { spell, n } return true end
	check((S.Press() or true) and got and got[1] == 2330 and got[2] == 20, "which crafts the batch: " .. tostring(got and got[2]))
	C.CraftSpell = craft
	check(select(1, F.CraftHere()) == 2330, "the game's window opens on it too")

	-- The skill goes up: the rank next.
	mock.fire("TRADE_SKILL_CLOSE")
	skill, prof.rank = 75, 75
	bags[PEACEBLOOM], bags[SILVERLEAF], bags[VIAL], bags[118] = 0, 0, 0, 22
	h = hero()
	at(h, "Impara Lavorante dall'istruttore", "guide", "Portami", "at the cap: the trainer")
	check(has(h.where, "Trainer A"), "who and where: " .. tostring(h.where))

	-- Learned: the next recipe, then its shopping.
	cap, prof.max = 150, 150
	h = hero()
	check(h.source == "follow" and has(h.title, "Elixir of Lion's Strength"), "the recipe to learn: " .. tostring(h.title))
	learned[3170] = true
	ns.Char().recipes[3170] = { prof = "Alchemy" }
	h = hero()
	at(h, "Compra all'asta 96 Earthroot, 48 Peacebloom", "guide", "Portami", "then what the next stretch asks: no step skipped")

	-- The bags have room for a part of it: that, and the rest when it is made.
	mock.freeSlots = 2
	local had = bags[ROOT]
	bags[ROOT], bags[PEACEBLOOM] = 0, 0
	h = hero()
	at(h, "Compra all'asta 80 Earthroot, 40 Peacebloom", "guide", "Portami", "ten slots free: the materials of forty crafts of the forty-eight")
	check(has(F.State().note, "stanno i materiali di 40 creazioni su 48"), "and why: " .. tostring(F.State().note))
	-- (Bought, at the mailbox, then in the bags: no more is asked.)
	local was = ns.Planner.Have
	ns.Planner.Have = function() return function(id) return (bags[id] or 0) + (bank[id] or 0) + (id == ROOT and 80 or id == PEACEBLOOM and 40 or 0) end end
	check(#(hero() and F.State().lines) == 0 and F.State().fit == 40, "on their way: nothing more to buy")
	ns.Planner.Have = was
	bags[ROOT], bags[PEACEBLOOM], mock.freeSlots = 80, 40, 0.8
	hero()
	check(#F.State().lines == 0 and F.State().fit == 40, "in the bags: nothing more to buy: " .. #F.State().lines .. ", " .. tostring(F.State().fit))
	-- (Some of them made, and the room they leave: the others first.)
	bags[ROOT], bags[PEACEBLOOM], mock.freeSlots = 40, 20, 2
	hero()
	check(#F.State().lines == 0 and F.State().fit == 20, "half of them made: the other half before going back: " .. #F.State().lines .. ", " .. tostring(F.State().fit))
	bags[ROOT], bags[PEACEBLOOM], mock.freeSlots = had, 0, nil
end

-- ----------------------------------------------- the gold that is not there
do
	gold = 0
	bags[858], bags[118] = 0, 0
	AzerothCapitalAppData.chars[guid].posts = {}
	local h = hero()
	check(F.Task({}) == nil or has(h.title, "Vendi prima"), "no gold: no step it cannot do: " .. tostring(h.title))
	check(F.Waits() ~= nil and has(F.BarText(), F.Waits()), "the bar says what it waits for: " .. tostring(F.BarText()))
	gold = 50000
	h = hero()
	check(h.source == "follow", "the gold back: it goes on")
	-- A few coins: as many crafts as they pay, and no dead end.
	gold = 1500
	S.startMoney = gold
	h = hero()
	check(h.source == "follow" and has(h.title, "Compra all'asta"), "a little gold: a part of the stretch: " .. tostring(h.title))
	gold = 50000
	S.startMoney = gold
end

-- ------------------------------------------------ the bank, with no app
do
	bank[PEACEBLOOM], bank[ROOT] = 44, 88
	local data = AzerothCapitalAppData
	local h = hero()
	at(h, "Prendi i materiali dalla banca", "guide", nil, "what the bank holds, before buying anything")
	local need = {}
	for _, e in ipairs(E.BankNeeds()) do need[e.i] = e.n end
	check(need[PEACEBLOOM] == 43 and need[ROOT] == 86, "asked of the bank: " .. tostring(need[PEACEBLOOM]))
	AzerothCapitalAppData = data
	bank[PEACEBLOOM], bank[ROOT] = nil, nil
end

-- ------------------------------------------- a recipe, up to its sale
do
	bump()
	bags[PEACEBLOOM], bags[SILVERLEAF], bags[VIAL] = 5, 5, 0
	local before = F.Get()
	check(F.Craft({ spell = 2330, name = "Minor Healing Potion", crafts = 5, from = "box", opts = { vendor = { [VIAL] = 20 } } }) == true, "a recipe asked for")
	check(before == "path" and F.Get() == "craft" and F.IsPath("alchemy"), "it goes first; the profession waits, still followed")
	local h = hero()
	check(h.source == "follow", "its step: " .. tostring(h.title))
	check(F.BarText() ~= nil and has(F.BarText(), "0 di 5 × Minor Healing Potion"), "the bar counts the crafts: " .. tostring(F.BarText()))
	check(K.Want(2330) == 5 and F.Left(2330) == 5, "the game's box takes what is left")
	bags[VIAL] = 5
	h = hero()
	check(h.source == "follow" and h.button.kind == "open" and has(h.title, "Crea 5 Minor Healing Potion"), "all held: craft: " .. tostring(h.title))
	for i = 1, 5 do mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast" .. i, 2330) end
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "x", 2330)
	bags[PEACEBLOOM], bags[SILVERLEAF], bags[VIAL], bags[118] = 0, 0, 0, 5
	check(F.Left(2330) == 0, "each craft counted once, the player's alone")
	h = hero()
	local st = F.State()
	check(h.source == "follow" and (st.sell and has(h.title, "Minor Healing Potion") and h.kind == "sell" or st.done and has(h.title, "Fatto: ")), "made: sell them, or done where a merchant pays more: " .. tostring(h.title))
	if st.sell then
		mock.fire("AUCTION_HOUSE_SHOW")
		local put
		local real = A.PutToSell
		A.PutToSell = function(i) put = i return true end
		h = hero()
		check(h.button.label ~= nil and (S.Press() or true) and put == 118, "at the auction house: in the sell window with one click: " .. tostring(h.button.label))
		A.PutToSell = real
		mock.fire("AUCTION_HOUSE_CLOSED")
	end
	bags[118] = 0
	h = hero()
	check(h.source == "follow" and F.Get() == "path" and not has(h.title, "Fatto"), "posted: the profession goes on by itself: " .. tostring(h.title))
	check(h.source == "follow" and has(h.title, "Peacebloom"), "from where it was: " .. tostring(h.title))
end

-- -------------------------------- the same recipe twice, more than one
do
	check(F.Craft({ spell = 2330, crafts = 5, name = "Minor Healing Potion" }) and F.Craft({ spell = 2330, crafts = 8, name = "Minor Healing Potion" }) and F.Left(2330) == 8, "asked again: the new count")
	check(F.Craft({ spell = 3170, crafts = 2, name = "Elixir of Lion's Strength" }), "a second recipe")
	bump()
	check(has(F.BarText(), "2 ricette · 0 di 10 creazioni"), "both on one line: " .. tostring(F.BarText()))
	check(F.Drop(2330) and F.Left(2330) == nil and F.Get() == "craft", "one taken off")
	for i = 1, F.RECIPES - 1 do F.Craft({ spell = 100000 + i, crafts = 1, name = "R" .. i }) end
	check(F.Craft({ spell = 200000, crafts = 1, name = "one more" }) == nil, "no more than " .. F.RECIPES)
	check(F.Stop() and F.Get() == "path" and F.Stop() and F.Get() == nil and ns.Char().follow == nil, "stopped: the recipes, then the profession, and nothing left behind")
	check(not F.Stop(), "nothing to stop")
	check(not U.Wanted() and not U.frame:IsShown(), "and the bar leaves")
end

-- ------------------------------------- as far as it goes for now: it waits
do
	F.Path("alchemy")
	skill, cap, prof.rank, prof.max = 150, 150, 150, 150
	mock.player.level = 12
	local h = hero()
	check(F.Task({}) == nil and F.Get() == "path" and h.source ~= "follow", "a rank for a higher level: no step, still followed: " .. tostring(h.title))
	check(has(F.BarText(), "Alchimia 150/300 · il rango Esperto chiede il livello 20"), "the bar says why: " .. tostring(F.BarText()))
	-- Without the app, a trainer never read: go and see what they teach.
	local kept = AzerothCapitalAppData.chars[guid].leveling
	AzerothCapitalAppData.chars[guid].leveling = nil
	skill, cap, prof.rank, prof.max = 62, 75, 62, 75
	ns.Char().recipes = {}
	h = hero()
	local _, own = F.PathStep()
	check(h.source == "follow" and (own and (own.visit and has(h.title, "istruttore di Alchimia") or own.closed and h.button.kind == "open") or false), "no app, nothing read: the profession to open or the trainer to visit: " .. tostring(h.title) .. " " .. tostring(own and own.stop))
	AzerothCapitalAppData.chars[guid].leveling = kept
	ns.Char().recipes = { [2330] = { prof = "Alchemy" }, [3170] = { prof = "Alchemy" } }
	F.Stop()
end

-- -------------------------------------------------- the end of the path
do
	F.Path("alchemy")
	skill, cap, prof.rank, prof.max = 300, 300, 300, 300
	local h = hero()
	check(h.source == "follow" and has(h.title, "300") and h.button.label == "Prossima mossa", "at 300: said, with what comes next: " .. tostring(h.title))
	check((S.Press() or true) and F.Get() == nil and ns.Terminal.frame:IsShown() and ns.Terminal.tab == "today", "which closes it, on Today")
	ns.Terminal.frame:Hide()
	check(not F.CanPath("alchemy") and F.Path("alchemy") == nil, "nothing more to follow")
	skill, cap, prof.rank, prof.max = 62, 75, 62, 75
end

-- ----------------------------- the recipe held, the button that uses it
do
	gold, S.startMoney = 50000, 50000
	bags = { [2447] = 0, [765] = 0, [3371] = 0 }
	F.Path("alchemy")
	skill, cap, prof.rank, prof.max = 75, 150, 75, 150
	learned[3170], ns.Char().recipes = nil, { [2330] = { prof = "Alchemy" } }
	local scroll = 6211
	local step = AzerothCapitalAppData.chars[guid].leveling.alchemy.steps[3]
	step.l, step.li, step.ls = "auction", scroll, 50
	mock.itemInfo[scroll] = { "Recipe: Elixir of Lion's Strength", 1, 30, 0, 1, 100, 9, 6, 0 }
	mock.cachedItems[scroll] = true
	bags[scroll] = 1
	local h = hero()
	at(h, "Elixir of Lion's Strength", "open", "Usa la ricetta", "the recipe in the bags: one click uses it")
	check(h.button.item == scroll and h.button.prof == nil, "a button that uses the item, no profession: " .. tostring(h.button.item))
	local set = {}
	local armed = { SetAttribute = function(_, k, v) set[k] = v end }
	H.Arm(armed, h.button)
	check(set.type == "item" and set.item == "item:" .. scroll and set.spell == nil, "the secure button uses it by its number")
	H.Arm(armed, { kind = "open", prof = "Alchemy" })
	check(set.type == "spell" and set.spell == "Alchemy" and set.item == nil, "and opens a profession after that")
	mock.fire("MERCHANT_SHOW")
	h = hero()
	check(h.source ~= "follow" or h.button.kind ~= "open", "at a merchant's a click on it would sell it: no such button: " .. tostring(h.button and h.button.kind))
	mock.fire("MERCHANT_CLOSED")
	-- Not in the bags, and dearer than the gold there is: what was made is
	-- sold first, and with nothing to sell the bar says what is missing.
	bags[scroll], gold, S.startMoney = 0, 1000, 1000
	step.r = 40000
	bump()
	check(F.Task({}) == nil and F.Waits() ~= nil and has(F.BarText(), F.Waits()), "too dear, nothing to sell: it says what it waits for: " .. tostring(F.Waits()))
	local info = mock.itemInfo[118]
	mock.itemInfo[118] = { "Minor Healing Potion", 1, 5, 1, 5, 800, 0, 1, 0 }
	mock.cachedItems[118] = true
	bags[118] = 60
	h = hero()
	check(h.source == "follow" and has(h.title, "Vendi prima 60 Minor Healing Potion"), "the potions made pay for it: " .. tostring(h.title))
	check(has(h.title, "dal mercante"), "and what they fetch is said: " .. tostring(h.title))
	mock.itemInfo[118] = info
	step.l, step.li, step.ls, step.r = "trainer_estimated", 0, 85, 250
	bags[118], bags[scroll], gold, S.startMoney = 0, 0, 50000, 50000
	learned[3170] = true
	F.Stop()
	skill, cap, prof.rank, prof.max = 62, 75, 62, 75
end

-- ------------------------------------ the gold of a part of the stretch
do
	-- A material's unit held as something made of it counts as the crafts it
	-- stands for, and a last coin's worth is no round of shopping.
	local bolt, cloth, shirt = 2996, 2589, 4343
	local real = { FromMerchant = L.FromMerchant }
	local step = { k = "c", id = 1, n = "Shirt", a = 1, b = 30, y = 200, g = 240, x = 30, c = 1, r = 0, v = 0, l = "known", p = shirt,
		m = { { bolt, 60, 0, 0, 0, 0, "craft", 0, "Bolt" }, { cloth, 120, 0, 120, 0, 1, "auction", bolt, "Cloth" } } }
	local row = { kind = "c", step = step, from = 1, to = 30, crafts = 30, share = 1 }
	bags = { [bolt] = 24, [cloth] = 0 }
	bump()
	local lines = L.Shopping({ steps = { step }, buy = { { cloth, 120, 0, 12000, false, "Cloth" } } }, { row }, 0, true)
	check(#lines == 1 and lines[1].i == cloth and lines[1].n == 72 and lines[1].per == 4 and lines[1].held == 48, "24 bolts held stand for 48 cloth: " .. tostring(lines[1] and lines[1].n) .. " " .. tostring(lines[1] and lines[1].held))
	lines.crafts = 30
	local paid = L.WithinGold(lines, 5 * 4 * lines[1].max)
	check(paid.crafts == 17 and paid[1].n == 20, "12 crafts held and the gold of 5 more: 17: " .. tostring(paid.crafts) .. " " .. tostring(paid[1] and paid[1].n))
	L.FromMerchant = real.FromMerchant
	check(L.SellLineText({ i = 1, n = 22, name = "Boots", merchant = 5852, auction = nil }) == "22 Boots (circa 58s 52c dal mercante)", "a good only a merchant pays for: his price is said: " .. L.SellLineText({ i = 1, n = 22, name = "Boots", merchant = 5852 }))
	check(L.SellLineText({ i = 1, n = 2, name = "Bag", merchant = 700, auction = 1330 }) == "2 Bag (circa 13s 30c all'asta, 7s dal mercante)" and L.SellLineText({ i = 1, n = 2, name = "Bag", merchant = 1330, auction = 700 }) == "2 Bag (circa 13s 30c dal mercante, 7s all'asta)", "the better one first")
	bags = { [2447] = 0, [765] = 0, [3371] = 0 }
end

-- ---------------------------------------- the buttons, the bar, /ac follow
do
	bump()
	ns.Print = function(text) mock.said = text end
	F.Command("")
	check(F.IsPath("alchemy") and has(mock.said, "Alchimia"), "/ac follow: the first profession there is: " .. tostring(mock.said))
	F.Command("stop")
	check(F.Get() == nil, "/ac follow stop")
	F.Command("tailoring")
	check(F.Get() == nil and has(mock.said, "Nessuna professione"), "one it has not: said")
	F.Command("Alchemy")
	U.Refresh()
	check(U.frame.stop:IsShown() and has(U.frame.goal:GetText(), "Alchimia 62/300"), "the bar's line and its ×")
	U.frame.stop:Click()
	check(F.Get() == nil and not U.frame:IsShown(), "the × stops it")
	check(F.Label("alchemy") == "Portami a 300" and F.Toggle("alchemy") and F.Label("alchemy") == "Smetti di seguire" and #F.Tip("alchemy") == 2, "the same button starts and stops")
	-- A profession left out comes back when it is followed.
	F.Toggle("alchemy")
	L.SetOff("alchemy", true)
	check(F.Path("alchemy") and not L.Off("alchemy"), "one not being levelled: levelled again")
	-- Remembered from one session to the next; recipes nobody touched are not.
	F.Craft({ spell = 2330, crafts = 5, name = "Minor Healing Potion" })
	mock.now = mock.now + (F.DAYS + 1) * 86400
	mock.fire("PLAYER_LOGIN")
	check(F.Get() == "path" and F.Left(2330) == nil, "a week later: the profession still, the recipe let go")
	-- In a fight, no bar.
	InCombatLockdown = function() return true end
	mock.fire("PLAYER_REGEN_DISABLED")
	check(not U.frame:IsShown(), "in a fight it hides")
	InCombatLockdown = function() return false end
	mock.fire("PLAYER_REGEN_ENABLED")
	check(U.frame:IsShown(), "and comes back")
end

-- --------------------------- what a second reading of it all found (0.28)
do
	F.Stop() F.Stop()
	gold, S.startMoney = 50000, 50000
	ns.Char().recipes = { [2330] = { prof = "Alchemy" }, [3170] = { prof = "Alchemy" } }
	learned[3170] = true

	-- Potions of the player's own in the bags: only those made are to post.
	bags = { [2447] = 5, [765] = 5, [3371] = 5, [118] = 30 }
	F.Craft({ spell = 2330, crafts = 5, name = "Minor Healing Potion" })
	for i = 1, 5 do mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "own" .. i, 2330) end
	bags = { [2447] = 0, [765] = 0, [3371] = 0, [118] = 35 }
	local h = hero()
	check(h.kind == "sell" and F.State().sell and F.State().sell.n == 5, "30 of one's own and 5 made: 5 to post: " .. tostring(h.title))
	bags[118] = 30
	h = hero()
	check(has(h.title, "Fatto: 5 × Minor Healing Potion"), "those posted: done, and the player's own stay: " .. tostring(h.title))
	F.Stop()

	-- A recipe half made yesterday is not a recipe nobody touched.
	F.Craft({ spell = 2330, crafts = 100, name = "Minor Healing Potion" })
	mock.now = mock.now + (F.DAYS - 1) * 86400
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "late", 2330)
	mock.now = mock.now + 2 * 86400
	mock.fire("PLAYER_LOGIN")
	check(F.Left(2330) == 99, "counted from its last craft: " .. tostring(F.Left(2330)))
	F.Stop()
	-- (The login read the professions of the simulated game; days went by.)
	ns.Char().professions = { prof }
	AzerothCapitalAppData.generated = mock.now - 600
	AzerothCapitalAppData.chars[guid].leveling.alchemy.at = mock.now - 3600

	-- One recipe too many: said.
	local flash, told = ns.Flash, nil
	ns.Flash = function(text) told = text end
	for i = 1, F.RECIPES + 1 do F.Craft({ spell = 100000 + i, crafts = 1, name = "R" .. i }) end
	check(has(told, "Seguo già " .. F.RECIPES .. " ricette"), "the ninth: " .. tostring(told))
	ns.Flash = flash
	F.Stop()

	-- Crafting with the auction house open: the strip buys for those left.
	bags = { [2447] = 5, [765] = 5, [3371] = 5 }
	F.Craft({ spell = 2330, crafts = 10, name = "Minor Healing Potion", opts = { ceilings = { [PEACEBLOOM] = 110, [SILVERLEAF] = 66 }, vendor = { [VIAL] = 20 } } })
	mock.fire("AUCTION_HOUSE_SHOW")
	check(A.recipe and A.recipe.followed and A.recipe.crafts == 10, "the strip on the recipe: " .. tostring(A.recipe and A.recipe.crafts))
	bags = { [2447] = 0, [765] = 0, [3371] = 0 }
	for i = 1, 5 do mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "ah" .. i, 2330) end
	check(A.recipe and A.recipe.crafts == 5, "five made: five left to buy for, " .. tostring(A.recipe and A.recipe.crafts))
	mock.fire("AUCTION_HOUSE_CLOSED")
	F.Stop()

	-- What only a right click takes from the bank: said, with no button that
	-- would do nothing.
	local usable = C_Item.GetItemSpell
	C_Item.GetItemSpell = function(id) if id == PEACEBLOOM or id == SILVERLEAF then return "Combine", 1 end end
	bags = { [2447] = 0, [765] = 0, [3371] = 5 }
	bank = { [2447] = 5, [765] = 5 }
	F.Craft({ spell = 2330, crafts = 5, name = "Minor Healing Potion" })
	mock.fire("BANKFRAME_OPENED")
	h = hero()
	check(h.source == "follow" and has(h.title, "col clic destro") and has(h.title, "5 Peacebloom") and (h.button or {}).kind == "none", "by hand: " .. tostring(h.title) .. " " .. tostring((h.button or {}).kind))
	C_Item.GetItemSpell = function(id) if id == PEACEBLOOM then return "Combine", 1 end end
	h = hero()
	check(h.title == "Prendi i materiali dalla banca" and (h.button or {}).kind == "guide", "with something the errand takes: its button first: " .. tostring(h.title))
	mock.fire("BANKFRAME_CLOSED")
	C_Item.GetItemSpell = usable
	bank = {}
	F.Stop()

	-- Herbs held for more crafts than the gold pays vials for: those crafts.
	F.Path("alchemy")
	bags = { [2447] = 15, [765] = 15, [3371] = 0 }
	gold, S.startMoney = 200, 200
	h = hero()
	local st = F.State()
	local vials = 0
	for _, e in ipairs(st.vendor) do vials = vials + e.n end
	check(vials > 0 and vials < 15 and vials * 20 <= 200 and st.fit == vials, "2s for vials at 20c each: " .. tostring(vials) .. " of 15, " .. tostring(st.fit) .. " crafts")
	bags[3371], gold = vials, 0
	h = hero()
	check(h.source == "follow" and has(h.title, "Crea " .. vials .. " Minor Healing Potion"), "bought: craft those, no more vials the gold does not pay: " .. tostring(h.title))

	-- What the player keeps is never what to sell first.
	local prices = AzerothCapitalAppData.prices
	AzerothCapitalAppData.prices = { [PEACEBLOOM] = { 100, 100, 500 }, [SILVERLEAF] = { 60, 60, 500 }, [ROOT] = { 7, 7, 500 }, [118] = { 900, 900, 50 }, [2454] = { 1500, 1500, 50 } }
	ns.Touch()
	bags = { [2447] = 0, [765] = 0, [3371] = 0, [118] = 20 }
	h = hero()
	check(has(h.title, "Vendi prima 20 Minor Healing Potion"), "no gold, potions held: " .. tostring(h.title))
	local kept = A.Kept
	A.Kept = function(id) return id == 118 end
	h = hero()
	check(not has(h.title, "Minor Healing Potion"), "kept: not offered: " .. tostring(h.title))
	A.Kept = kept

	-- Any merchant buys what is sold to one: the way there.
	local info = mock.itemInfo[118]
	mock.itemInfo[118] = { "Minor Healing Potion", 1, 5, 1, 5, 800, 0, 1, 0 }
	mock.cachedItems[118] = true
	AzerothCapitalAppData.prices[118] = nil
	ns.Touch()
	h = hero()
	check(has(h.title, "dal mercante") and h.button.kind == "guide" and has(h.button.label, "Portami"), "sold to a merchant: which way: " .. tostring(h.title) .. " " .. tostring(h.button.kind))
	mock.itemInfo[118] = info
	AzerothCapitalAppData.prices[118] = { 900, 900, 50 }
	ns.Touch()

	-- A lesson the gold does not pay: what there is to sell before the trip.
	skill, cap, prof.rank, prof.max = 75, 75, 75, 75
	local steps = AzerothCapitalAppData.chars[guid].leveling.alchemy.steps
	steps[2].fee = 500
	bags[118] = 60
	h = hero()
	check(has(h.title, "Vendi prima 60 Minor Healing Potion"), "a rank for 5s, no gold: sell first: " .. tostring(h.title))
	bags[118] = 0
	h = hero()
	check(has(h.title, "Impara Lavorante dall'istruttore") and has(F.BarText(), "mancano 5s"), "nothing to sell: the step, and what is missing: " .. tostring(F.BarText()))
	gold, S.startMoney, steps[2].fee = 50000, 50000, nil
	AzerothCapitalAppData.prices = prices
	ns.Touch()
	skill, cap, prof.rank, prof.max = 62, 75, 62, 75

	-- A merchant's recipe, his window open: no way there any more.
	local task = { key = "learn", follow = true, place = "merchant", item = 6211, spot = { map = 1429, x = 40, y = 60 } }
	check(S.ButtonFor(task).kind == "go", "away from him: the way")
	mock.merchant = { { itemID = 6211, name = "Recipe: Elixir of Lion's Strength", price = 500, stackCount = 1, numAvailable = -1 } }
	mock.fire("MERCHANT_SHOW")
	check(S.ButtonFor(task).kind == "none", "at his: none")
	mock.merchant = {}
	check(S.ButtonFor(task).kind == "go", "at another's: still the way")
	mock.fire("MERCHANT_CLOSED")

	-- «Non la salgo» on the profession followed: no bar for it.
	check(F.IsPath("alchemy"), "still followed")
	L.SetOff("alchemy", true)
	check(F.Get() == nil and not U.Wanted(), "left out: no longer followed")
	-- /ac follow with something followed says the step; it changes nothing.
	ns.Char().professions = { { name = "Tailoring", rank = 40, max = 75 }, prof }
	F.Path("alchemy")
	bump()
	mock.said = nil
	F.Command("")
	check(F.IsPath("alchemy") and has(mock.said, "Peacebloom"), "/ac follow alone: the step: " .. tostring(mock.said))
	-- A profession the character left.
	ns.Char().professions = { { name = "Tailoring", rank = 40, max = 75 } }
	bump()
	check(F.Get() == nil and F.State() == nil and not U.Wanted(), "unlearned: nothing followed")
	F.Keep({ tailoring = true })
	check(ns.Char().follow == nil, "and forgotten once the game named them all")
	ns.Char().professions = { prof }
end

if #(ns.db.errors or {}) > 0 then
	for _, e in ipairs(ns.db.errors) do io.stderr:write("ERROR KEPT: " .. tostring(type(e) == "table" and (e.m or e.msg or e.text or e[1]) or e) .. "\n") end
	failures = failures + 1
end
io.write(string.format("follow: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
