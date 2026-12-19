-- Azeroth Capital — the Merchant's Favor a sealed crate pays, as the game
-- pays it. A crate filled with a bundle of goods becomes a sealed crate,
-- handed in with the repeatable quest "A Sealed Crate"; how much Favor
-- that pays is chosen out of sight and no source the addon can check says
-- it. So the addon writes down what each hand-in paid, from the player's
-- own Favor before and after, with the crate that left the bags:
--
--   db.crateFavor = { { q = questID, c = sealed crate's item id (when one
--     left the bags), n = Favor paid, m = copper paid, at = time,
--     v = client build }, … } (the last C.MAX)
--
-- Nothing is guessed: a hand-in whose Favor cannot be read is not written.
-- The tooltip of a sealed crate says what the last ones paid. Reading
-- only: the quest is the player's click.

local _, ns = ...
local C = {}
ns.CrateFavor = C

C.CURRENCY = 3402 -- Merchant's Favor
-- "A Sealed Crate": its quests, one per kind of crate.
C.QUESTS = {}
for q = 91899, 91907 do C.QUESTS[q] = true end
-- The sealed crates: plain (white) and fine (green), four tiers each.
C.CRATES = { 248765, 248766, 248767, 248768, 248770, 248771, 248772, 248773 }
C.IS_CRATE = {}
for _, id in ipairs(C.CRATES) do C.IS_CRATE[id] = true end
-- Hand-ins kept.
C.MAX = 200
-- Seconds the Favor is given to arrive after the hand-in.
C.SETTLE = 2

local function favor()
	local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(C.CURRENCY)
	return info and tonumber(info.quantity) or nil
end

local function counts()
	local out = {}
	if not GetItemCount then return out end
	for _, id in ipairs(C.CRATES) do out[id] = GetItemCount(id) or 0 end
	return out
end

-- What the reward panel shows, before the click: the Favor and the crates
-- held then, for the quest it is.
local before
function C.Before(questID)
	if not C.QUESTS[questID] then
		before = nil
		return
	end
	before = { q = questID, n = favor(), crates = counts() }
end

-- After the hand-in, once the Favor has arrived: what it paid, and which
-- crate left the bags. Returns the entry written, or nil.
function C.After(questID, money)
	local b = before
	before = nil
	if not (b and b.q == questID and b.n and ns.db) then return nil end
	local now = favor()
	if not now or now < b.n then return nil end
	local entry = { q = questID, n = now - b.n, at = ns.Now(), v = ns.ClientBuild and ns.ClientBuild() or nil }
	if tonumber(money) and money > 0 then entry.m = money end
	local after = counts()
	for id, held in pairs(b.crates or {}) do
		if (after[id] or 0) < held then
			entry.c = id
			break
		end
	end
	local log = type(ns.db.crateFavor) == "table" and ns.db.crateFavor or {}
	log[#log + 1] = entry
	while #log > C.MAX do table.remove(log, 1) end
	ns.db.crateFavor = log
	return entry
end

-- What the hand-ins of a sealed crate paid: the Favor of the last one,
-- how many were written and whether they all paid the same.
function C.Paid(crateID)
	local log = ns.db and ns.db.crateFavor
	if type(log) ~= "table" then return nil end
	local last, n, same = nil, 0, true
	for i = #log, 1, -1 do
		local e = log[i]
		if type(e) == "table" and e.c == crateID and tonumber(e.n) then
			n = n + 1
			if last == nil then last = e.n elseif e.n ~= last then same = false end
		end
	end
	if n == 0 then return nil end
	return { favor = last, times = n, same = same }
end

-- The tooltip's line for a sealed crate: «Last hand-in: +10 Merchant's
-- Favor (3 times)»; nil for any other item or before any hand-in.
function C.TooltipLine(itemID)
	if not C.IS_CRATE[itemID] then return nil end
	local p = C.Paid(itemID)
	if not p then return nil end
	local s = string.format(ns.T("Ultima consegna: +%d Favore del Mercante", "Last hand-in: +%d Merchant's Favor"), p.favor)
	if p.times > 1 then
		if p.same then
			s = s .. string.format(ns.T(" (uguale nelle ultime %d)", " (the same the last %d times)"), p.times)
		else
			s = s .. string.format(ns.T(" (varia: %d consegne)", " (it varies: %d hand-ins)"), p.times)
		end
	end
	return s
end

ns.On("QUEST_COMPLETE", function()
	ns.Safe(function() C.Before(GetQuestID and GetQuestID() or nil) end)
end)
ns.On("QUEST_TURNED_IN", function(_, questID, _, money)
	if not C.QUESTS[questID] then return end
	if C_Timer and C_Timer.After then
		C_Timer.After(C.SETTLE, function() ns.Safe(C.After, questID, money) end)
	else
		ns.Safe(C.After, questID, money)
	end
end)
