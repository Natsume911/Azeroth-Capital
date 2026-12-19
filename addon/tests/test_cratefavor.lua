-- Tests of the Merchant's Favor a sealed crate pays (CrateFavor.lua): the
-- Favor before the reward panel and after the hand-in, the crate that left
-- the bags, what is not written, the tooltip's line. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_cratefavor.lua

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

-- The player's Favor and sealed crates, as the client would say them
-- (every figure synthetic).
local favor = 40
C_CurrencyInfo = { GetCurrencyInfo = function(id) if id == 3402 then return { name = "Merchant's Favor", quantity = favor } end end }
local held = { [248767] = 2, [248771] = 1 }
GetItemCount = function(id) return held[id] or 0 end
local quest = 91901
GetQuestID = function() return quest end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
-- In English (the mock's client is Italian; Italian at the end).
local T = ns.T
ns.T = function(_, en) return en end
local C = ns.CrateFavor
check(C ~= nil, "the module loads")

-- A hand-in: the reward panel, then the click; the Favor arrives, a crate
-- leaves the bags. The mock's timer runs at once.
mock.fire("QUEST_COMPLETE")
favor, held[248767] = 50, 1
mock.fire("QUEST_TURNED_IN", 91901, 0, 750)
local log = ns.db.crateFavor
check(type(log) == "table" and #log == 1, "one hand-in written")
local e = log and log[1] or {}
check(e.q == 91901 and e.n == 10 and e.c == 248767 and e.m == 750 and e.v == "1.60.1.71309" and tonumber(e.at), "the hand-in: quest, Favor, crate, copper, build, time")

-- The tooltip of that crate, and of another.
check(C.TooltipLine(248767) == "Last hand-in: +10 Merchant's Favor", "the crate's line: " .. tostring(C.TooltipLine(248767)))
check(C.TooltipLine(248771) == nil, "a crate never handed in says nothing")
check(C.TooltipLine(2589) == nil, "any other item says nothing")

-- Twice more the same: said the same; then another amount: said it varies.
for _ = 1, 2 do
	held[248767] = 2
	mock.fire("QUEST_COMPLETE")
	favor, held[248767] = favor + 10, 1
	mock.fire("QUEST_TURNED_IN", 91901, 0, 750)
end
check(#ns.db.crateFavor == 3, "three hand-ins")
check(C.TooltipLine(248767) == "Last hand-in: +10 Merchant's Favor (the same the last 3 times)", tostring(C.TooltipLine(248767)))
held[248767] = 1
mock.fire("QUEST_COMPLETE")
favor, held[248767] = favor + 12, 0
mock.fire("QUEST_TURNED_IN", 91901, 0, 0)
check(ns.db.crateFavor[4].m == nil, "no copper: none written")
check(C.TooltipLine(248767) == "Last hand-in: +12 Merchant's Favor (it varies: 4 hand-ins)", tostring(C.TooltipLine(248767)))

-- Not written: another quest, a hand-in without the reward panel seen, a
-- Favor that cannot be read or went down.
quest = 12345
mock.fire("QUEST_COMPLETE")
favor = favor + 5
mock.fire("QUEST_TURNED_IN", 12345, 0, 0)
check(#ns.db.crateFavor == 4, "another quest: nothing")
mock.fire("QUEST_TURNED_IN", 91901, 0, 0)
check(#ns.db.crateFavor == 4, "no reward panel seen: nothing")
quest = 91902
mock.fire("QUEST_COMPLETE")
favor = favor - 3
mock.fire("QUEST_TURNED_IN", 91902, 0, 0)
check(#ns.db.crateFavor == 4, "Favor went down (spent meanwhile): nothing")
mock.fire("QUEST_COMPLETE")
C_CurrencyInfo = nil
mock.fire("QUEST_TURNED_IN", 91902, 0, 0)
check(#ns.db.crateFavor == 4, "Favor unreadable: nothing")

-- In Italian.
C_CurrencyInfo = { GetCurrencyInfo = function(id) if id == 3402 then return { name = "Favore del Mercante", quantity = favor } end end }
ns.T = T
check(C.TooltipLine(248767) == "Ultima consegna: +12 Favore del Mercante (varia: 4 consegne)", tostring(C.TooltipLine(248767)))

-- The log keeps the last C.MAX.
ns.db.crateFavor = {}
quest = 91903
for i = 1, C.MAX + 5 do
	mock.fire("QUEST_COMPLETE")
	favor = favor + 1
	mock.fire("QUEST_TURNED_IN", 91903, 0, 0)
end
check(#ns.db.crateFavor == C.MAX, "at most " .. C.MAX .. " kept: " .. #ns.db.crateFavor)

io.write(string.format("crate favor tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
