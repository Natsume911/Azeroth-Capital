-- Azeroth Capital — what the game says of the items the app offers. The
-- app's lists name items to buy (bargains, gear to disenchant, goods from
-- a merchant, the shopping, what to carry to another house), and the app
-- knows items from catalogues written outside the game. The client is the
-- game: once a load of the app's data, and again when the auction house
-- opens, the addon asks it about each item of those lists and keeps its
-- answers, which the app reads back from the save:
--
--   how it binds and how many make a stack: Merchant.lua's ns.NoteItem,
--     kept in `items` (`b`, `st`) with the client build number (`v`);
--   for gear offered to disenchant, whether its tooltip says it cannot be
--     disenchanted: Disenchant.lua's D.Checked, kept in `noDisenchant`
--     with the client build.
--
-- A merchant's limited supply is already kept with each visit
-- (`merchants`, `a`). Where the game's word and a catalogue's differ, the
-- app takes the game's: an item bound when picked up is never resold nor
-- a bargain, gear that cannot be disenchanted is never offered to buy to
-- disenchant, the stack size sets how much one trip carries. A later
-- client reads them again. Reading only: nothing is bought, nothing is
-- sent.

local _, ns = ...
local F = {}
ns.Facts = F

-- The most items asked about at once.
F.MAX = 300

-- The items the app's lists offer to buy for this character, in the lists'
-- order: { { i = itemID, de = true for gear to disenchant }, … }, each
-- once (`de` when any of its lines is one), at most F.MAX.
function F.Offered()
	local out, seen = {}, {}
	local d = ns.AppData and ns.AppData()
	if not d then return out end
	local mine = ns.Lists and ns.Lists() or d
	local function add(list)
		if type(list) ~= "table" then return end
		for _, l in ipairs(list) do
			local id = type(l) == "table" and tonumber(l.i)
			if id and id > 0 and id == math.floor(id) then
				local at = seen[id]
				if at then
					if l.de then out[at].de = true end
				elseif #out < F.MAX then
					out[#out + 1] = { i = id, de = l.de and true or nil }
					seen[id] = #out
				end
			end
		end
	end
	add(mine.deals)
	add(mine.resales)
	add(mine.shopping)
	add(mine.carry)
	if mine ~= d then
		add(d.deals)
		add(d.shopping)
	end
	return out
end

-- Asks the client about each item the app offers (F.Offered): once a load
-- of the app's data and character, unless `again`. Returns how many were
-- asked about. `pause`, when given, is called every few items: the work
-- is spread over frames (ns.Later), as at login and at the auction house,
-- whose window the game builds in the frame it opens.
local asked
F.EVERY = 8
function F.Meet(again, pause)
	local d = ns.AppData and ns.AppData()
	if not (d and ns.db) then return 0 end
	local key = tostring(d.generated) .. "|" .. tostring(UnitGUID and UnitGUID("player"))
	if asked == key and not again then return 0 end
	asked = key
	local D = ns.Disenchant
	local list = F.Offered()
	for n, o in ipairs(list) do
		if ns.NoteItem then ns.NoteItem(o.i) end
		if o.de and D and D.Checked then D.Checked(o.i) end
		if pause and n % F.EVERY == 0 then pause() end
	end
	return #list
end

-- The pass, put off to the next frames a few items at a time.
function F.Later(again)
	if ns.Later then
		ns.Later("facts", function(pause) F.Meet(again, pause) end)
	else
		ns.Safe(F.Meet, again)
	end
end

ns.On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.After then
		C_Timer.After(10, function() ns.Safe(F.Later) end)
	end
end)
-- At the auction house, where the purchases are made, the items are
-- likelier loaded: the gear to disenchant is asked about again.
ns.On("AUCTION_HOUSE_SHOW", function() F.Later(true) end)
