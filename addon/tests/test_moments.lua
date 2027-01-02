-- The two losses said where they happen (Moments.lua): a thing worth far
-- more at the auction house sold to a merchant by mistake, while he still
-- gives it back; what sells and lies forgotten in the bank, taken with one
-- click. Nothing else is said, and nothing of small value. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_moments.lua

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
local P, E = ns.Moments, ns.Errands
AzerothCapitalDB.settings.autoScan = false

-- A herb that sells a lot, one nobody asks for much.
local LOTUS, WEED = 13468, 2447
for id, e in pairs({ [LOTUS] = { "Black Lotus", 250 }, [WEED] = { "Peacebloom", 10 } }) do
	mock.itemInfo[id] = { e[1], 1, 55, 0, 20, e[2], 7, 9, 0 }
	mock.cachedItems[id] = true
end
AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), prices = { [LOTUS] = { 60000, 60000, 200 }, [WEED] = { 30, 30, 900 } }, deals = {}, chars = {} }
mock.player.money = 1000000
-- (No profession: none of its materials is kept.)
ns.Char().professions = {}
ns.Touch()

local function link(id) return "|cffffffff|Hitem:" .. id .. "::::::::1:::::::|h[" .. mock.itemInfo[id][1] .. "]|h|r" end

-- ---------------------------------------------------- sold to a merchant
do
	local back = {}
	GetNumBuybackItems = function() return #back end
	GetBuybackItemLink = function(k) return back[k] and link(back[k].i) end
	GetBuybackItemInfo = function(k) local b = back[k] return mock.itemInfo[b.i][1], 1, b.price, b.n, 0, true, b.bound or false end
	local function sells(id, n, price, bound)
		back[#back + 1] = { i = id, n = n, price = price, bound = bound }
		mock.onScreen = {}
		mock.sounds = 0
		mock.fire("MERCHANT_UPDATE")
		mock.now = mock.now + 61
		return mock.onScreen[1]
	end
	back[1] = { i = LOTUS, n = 1, price = 250 }
	mock.onScreen = {}
	mock.fire("MERCHANT_SHOW")
	mock.fire("MERCHANT_UPDATE")
	check(#mock.onScreen == 0, "what he had already bought before is not said again")
	local said = sells(LOTUS, 2, 500)
	check(has(said, "Black Lotus") and has(said, "riprendilo"), "two sold by mistake: said at once, with how to take them back: " .. tostring(said))
	check(mock.sounds == 1, "with the alert's sound, once")
	check(sells(WEED, 20, 200) == nil, "a few silver less: not worth a word")
	check(sells(LOTUS, 3, 750, true) == nil, "bound: it could not be sold elsewhere")
	AzerothCapitalDB.settings.guard = false
	check(sells(LOTUS, 4, 1000) == nil, "the checks on selling off: silent")
	AzerothCapitalDB.settings.guard = nil
	mock.fire("MERCHANT_CLOSED")
end

-- -------------------------------------------------- forgotten in the bank
do
	local slots, info, bankIDs = C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo, ns.BankIDs
	local held = { { LOTUS, 5 }, { WEED, 20 } }
	ns.BankIDs = function() return { -1 } end
	C_Container.GetContainerNumSlots = function(bag) return bag == -1 and #held or slots(bag) end
	C_Container.GetContainerItemInfo = function(bag, slot)
		if bag ~= -1 then return info(bag, slot) end
		local h = held[slot]
		return h and { itemID = h[1], stackCount = h[2], isBound = h[3] or false, hyperlink = link(h[1]), quality = 1 } or nil
	end
	local rows, sum = P.Idle()
	check(rows[1] and rows[1].i == LOTUS and rows[1].n == 5 and sum > 200000, "what sells in the bank: " .. tostring(rows[1] and rows[1].n) .. " for " .. tostring(sum))
	held[1][3] = true
	check(#(P.Idle()) <= 1 and (P.Idle()[1] or {}).i ~= LOTUS, "bound: never")
	held[1][3] = nil
	-- (A piece this character gets more for disenchanted stays there.)
	local rather = ns.Disenchant.Rather
	ns.Disenchant.Rather = function(id) return id == LOTUS, 50000 end
	check((P.Idle()[1] or {}).i ~= LOTUS, "better disenchanted: not taken out to sell")
	ns.Disenchant.Rather = rather
	local want
	local take = E.TakeToSell
	E.TakeToSell = function(w) want = w return true end
	mock.fire("BANKFRAME_OPENED")
	check(P.bankFrame and P.bankFrame:IsShown() and has(P.bankFrame.button:GetText(), "Prendi per vendere"), "its panel, one button")
	P.bankFrame.button:Click()
	check(want and want[LOTUS] == 5, "one click takes them: " .. tostring(want and want[LOTUS]))
	E.TakeToSell = take
	mock.fire("BANKFRAME_CLOSED")
	check(not P.bankFrame:IsShown(), "closed with the bank")
	-- The player closes it: it does not come back for the same things.
	mock.fire("BANKFRAME_OPENED")
	P.bankFrame.close:Click()
	mock.fire("BANKFRAME_CLOSED")
	mock.fire("BANKFRAME_OPENED")
	check(not P.bankFrame:IsShown(), "closed once by the player: not again for the same goods")
	mock.fire("BANKFRAME_CLOSED")
	held[1][2] = 15
	ns.Touch()
	mock.fire("BANKFRAME_OPENED")
	check(P.bankFrame:IsShown(), "a good deal more there now: it comes back")
	mock.fire("BANKFRAME_CLOSED")
	AzerothCapitalDB.settings.autoBank = false
	ns.Char().idleSeen = nil
	mock.fire("BANKFRAME_OPENED")
	check(not P.bankFrame:IsShown(), "the bank's errand off: nothing")
	mock.fire("BANKFRAME_CLOSED")
	C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo, ns.BankIDs = slots, info, bankIDs
end

if #(ns.db.errors or {}) > 0 then
	for _, e in ipairs(ns.db.errors) do io.stderr:write("ERROR KEPT: " .. tostring(type(e) == "table" and (e.m or e.msg or e.text or e[1]) or e) .. "\n") end
	failures = failures + 1
end
io.write(string.format("moments: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
