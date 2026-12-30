-- Azeroth Capital — what the player's other characters hold.
-- A material about to be bought may already lie in another character's
-- bank. The addon wrote down each character's bags, bank and mail while it
-- was played (Capture.lua): here they are read by item, for the characters
-- of the same auction house (they can mail each other), and said where
-- something is bought. The other way round, what a character still has to
-- buy when it leaves is kept (`toBuy`), and the character that holds it is
-- told at its login.
--
-- It only says it: nothing is sent, and the shopping list keeps the units
-- until they are in this character's bags, bank or mailbox.

local _, ns = ...

local X = {}
ns.Alts = X

X.DAYS = 30 -- a stock seen longer ago is not said
X.WANT_DAYS = 7 -- nor a shopping list this old
X.MOST = 40 -- lines of a shopping list kept

local function T(it, en) return ns.T(it, en) end
local PLACES = { "bank", "bags", "mail" }

local function characters()
	local all = ns.db and ns.db.characters
	return type(all) == "table" and all or {}
end

-- The realms whose characters can mail this one: its own and those
-- connected to it, as the client names them.
local function connected(realm)
	local list = type(GetAutoCompleteRealms) == "function" and GetAutoCompleteRealms() or nil
	for _, r in ipairs(type(list) == "table" and list or {}) do if r == realm then return true end end
	return false
end

-- Whether another character's goods can come to this one: the same region,
-- ruleset and side, and a realm of the same group when both are known.
function X.Near(c, me)
	me = me or ns.Char()
	if type(c) ~= "table" or not me or c == me or type(c.name) ~= "string" or c.name == "" then return false end
	for _, key in ipairs({ "region", "ruleset", "faction" }) do
		if c[key] and me[key] and c[key] ~= me[key] then return false end
	end
	return not (c.realm and me.realm) or c.realm == me.realm or connected(c.realm)
end

-- By item, who holds it: { [item] = { { name, n, bank, bags, mail }, … } },
-- the most first. The other characters' records change only while they are
-- played, so it is worked out once a session. Bound units and gear with a
-- suffix of its own are left out.
local kept = {}
local function stock()
	local me = ns.Char()
	-- (The house and the realm are known a moment after the login.)
	local house = me and table.concat({ tostring(me.region), tostring(me.ruleset), tostring(me.faction), tostring(me.realm) }, "|")
	if kept.value and kept.db == ns.db and kept.house == house then return kept.value end
	local out, now = {}, ns.Now()
	for _, c in pairs(characters()) do
		if X.Near(c, me) then
			local mine, seen = {}, type(c.seen) == "table" and c.seen or {}
			for _, place in ipairs(PLACES) do
				local at = tonumber(seen[place])
				for _, e in ipairs(at and at > now - X.DAYS * 86400 and type(c[place]) == "table" and c[place] or {}) do
					local item, n = type(e) == "table" and tonumber(e.i), type(e) == "table" and tonumber(e.n) or 0
					if item and n > 0 and not e.b and not e.v then
						local h = mine[item]
						if not h then
							h = { name = ns.Plain(c.name), n = 0, bank = 0, bags = 0, mail = 0 }
							mine[item] = h
							out[item] = out[item] or {}
							table.insert(out[item], h)
						end
						h.n, h[place] = h.n + n, h[place] + n
					end
				end
			end
		end
	end
	for _, list in pairs(out) do
		table.sort(list, function(a, b)
			if a.n ~= b.n then return a.n > b.n end
			return a.name < b.name
		end)
	end
	kept.db, kept.house, kept.value = ns.db, house, out
	return out
end

-- Read again (the tests; a character removed from the saved data).
function X.Reset() kept.value = nil end

-- Whether another character holds anything at all.
function X.Any() return ns.db ~= nil and next(stock()) ~= nil end

local NONE = {}
-- Who holds an item, the most first; second value: how many in all.
function X.Held(item)
	local list, n = ns.db and stock()[item] or NONE, 0
	for _, h in ipairs(list) do n = n + h.n end
	return list, n
end

-- «Bram ne ha 30 in banca, 10 nelle borse».
local function holds(h)
	local parts = {}
	for _, place in ipairs(PLACES) do
		if h[place] > 0 then
			local words = place == "bank" and T("%d in banca", "%d in the bank") or place == "bags" and T("%d nelle borse", "%d in the bags") or T("%d alla cassetta", "%d at the mailbox")
			parts[#parts + 1] = string.format(words, h[place])
		end
	end
	return string.format(T("%s ne ha %s", "%s has %s"), h.name, table.concat(parts, ", "))
end

-- Who holds it, in a line (two of them at most); nil when nobody does.
function X.Line(item)
	local list = X.Held(item)
	if not list[1] then return nil end
	return holds(list[1]) .. (list[2] and (" · " .. holds(list[2])) or "") .. (list[3] and " · …" or "")
end

-- What is said beside something to buy: the one who holds the most, and
-- what to do.
function X.Hint(item)
	local list = X.Held(item)
	if not list[1] then return nil end
	return string.format(T("%s: spediscili qui invece di comprarli", "%s: mail them here instead of buying"), holds(list[1]))
end

-- Whether a line of the shopping list is something needed (a material, a
-- recipe to learn), not goods bought to sell again: those a character
-- holds already are no reason not to buy.
function X.Needed(e)
	return type(e) == "table" and e.kind ~= "deal" and e.kind ~= "carry" and (tonumber(e.need) or 0) > 0
end

function X.BuyHint(e)
	return X.Needed(e) and tonumber(e.i) and X.Hint(tonumber(e.i)) or nil
end

-- For the step «buy the materials»: the first line another character holds
-- and how many more, «Runecloth: Bram ne ha 40 in banca · e altri 2».
function X.StepText(lines)
	local first, more = nil, 0
	for _, e in ipairs(lines or {}) do
		local list = X.Needed(e) and X.Held(tonumber(e.i)) or NONE
		if list[1] then
			if first then more = more + 1 else first = ns.Plain(tostring(e.name or ns.Items.Name(e.i) or ("#" .. tostring(e.i)))) .. ": " .. holds(list[1]) end
		end
	end
	if not first then return nil end
	return first .. (more > 0 and string.format(T(" · e altri %d", " · and %d more"), more) or "")
end

-- ------------------------------------------------ what each one looks for

-- What this character still has to buy, kept at the logout.
function X.Note()
	local c, A = ns.Char(), ns.NativeAuction
	if not (c and A and A.ToBuy) then return end
	local out, seen = { at = ns.Now() }, {}
	local function take(lines)
		for _, e in ipairs(lines or {}) do
			local item = X.Needed(e) and tonumber(e.i)
			if item and not seen[item] and #out < X.MOST then
				seen[item] = true
				out[#out + 1] = { i = item, n = tonumber(e.need), s = ns.Items and ns.Items.Name(item) or nil }
			end
		end
	end
	if A.recipe then
		local r = A.RecipeSet(A.recipe)
		take(r and r.lines)
	end
	take((A.ToBuy()))
	c.toBuy = out[1] and out or nil
end
ns.On("PLAYER_LOGOUT", function() ns.Safe(X.Note) end)

-- What the other characters have to buy that this one holds and does not
-- need itself: { { name, items = { { i, n, name }, … } }, … }.
function X.Wanted()
	local out, me, now = {}, ns.Char(), ns.Now()
	local count = C_Item and C_Item.GetItemCount
	if not (me and count) then return out end
	local mine = {}
	for _, e in ipairs(type(me.toBuy) == "table" and me.toBuy or {}) do if type(e) == "table" and e.i then mine[e.i] = true end end
	local bound = {}
	for _, place in ipairs({ "bags", "bank" }) do
		for _, e in ipairs(type(me[place]) == "table" and me[place] or {}) do
			if type(e) == "table" and e.b and tonumber(e.i) then bound[e.i] = (bound[e.i] or 0) + (tonumber(e.n) or 0) end
		end
	end
	-- By name: two characters after the same units are given them once, in
	-- the same order each time.
	local given, others = {}, {}
	for _, c in pairs(characters()) do
		if X.Near(c, me) and type(c.toBuy) == "table" and (tonumber(c.toBuy.at) or 0) > now - X.WANT_DAYS * 86400 then others[#others + 1] = c end
	end
	table.sort(others, function(a, b) return a.name < b.name end)
	for _, c in ipairs(others) do
		local list = c.toBuy
		local items = {}
		for _, e in ipairs(list) do
			local item, n = type(e) == "table" and tonumber(e.i), type(e) == "table" and tonumber(e.n) or 0
			if item and n > 0 and not mine[item] then
				local free = (count(item, true) or 0) - (bound[item] or 0)
				if free > 0 and ns.Native and ns.Native.Spare then free = ns.Native.Spare(item, free) end
				free = math.min(n, free - (given[item] or 0))
				if free > 0 then
					given[item] = (given[item] or 0) + free
					items[#items + 1] = { i = item, n = free, name = ns.Items and ns.Items.Name(item) or e.s or ("#" .. item) }
				end
			end
		end
		if items[1] then out[#out + 1] = { name = c.name, items = items } end
	end
	return out
end

-- «deve comprare, e tu ne hai: 12 × Runecloth, 5 × Mageweave» (three at
-- most), a part of the login's line on the other characters.
function X.WantedText(x)
	local parts = {}
	for k, e in ipairs(x.items) do
		if k > 3 then
			parts[k] = "…"
			break
		end
		parts[k] = string.format("%d × %s", e.n, ns.Plain(tostring(e.name)))
	end
	return string.format(T("deve comprare, e tu ne hai: %s", "has to buy, and you hold: %s"), table.concat(parts, ", "))
end
