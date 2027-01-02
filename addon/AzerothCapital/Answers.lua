-- Azeroth Capital — what the real game answers.
--
-- Part of what the addon relies on is seen only in the game itself: that a
-- purchase goes through on a confirmation of its own, that one press learns
-- several recipes, how a letter of yours names its sender. When one of them
-- happens it is counted here, under a key of this file, as worked or not:
-- numbers and words written here, never a name, an item or an amount of
-- gold. The full check (/ac check, Checkup.lua) tells them, so that one text
-- says what no test outside the game can.
-- Nothing is tried for this: only what the player does is looked at. Kept
-- for the addon's version and the game's build they were seen with.

local _, ns = ...
local A = { WORDS = 8 }
ns.Answers = A

local function num(v) return tonumber(v) or 0 end

-- What is counted, in the check's order: its key, and what it is.
A.KEYS = {
	{ "confirm", "a purchase confirmed by itself", },
	{ "learn", "several recipes learned with one press", },
	{ "rank", "a rank learned with one press", },
	{ "recipe", "a recipe opened from the addon", },
	{ "next", "the next recipe picked by itself", },
	{ "sell", "the next thing put in the sell window by itself", },
	{ "gear", "gear searched under its own key", },
	{ "merchant", "several stacks sold to a merchant with one press", },
	{ "junk", "the game's own button for the junk", },
	{ "letter", "goods put in a letter to an own character", },
	{ "pin", "a pin put on the map by itself", },
}
-- What is told in words: its key, and what it is.
A.SEEN = {
	{ "sender", "a letter of an own character is signed with", },
	{ "windows", "the profession window opened at the auction house", },
}

local known = {}
for _, k in ipairs(A.KEYS) do known[k[1]] = true end
for _, k in ipairs(A.SEEN) do known[k[1]] = true end

local function store()
	local db = ns.db
	if not db then return nil end
	local v = tostring(ns.version) .. " " .. tostring(ns.ClientBuild and ns.ClientBuild() or "")
	if type(db.answers) ~= "table" or db.answers.v ~= v then db.answers = { v = v } end
	return db.answers
end

-- One of A.KEYS worked, or did not; `why`: a word of ours, never the
-- game's text.
function A.Note(key, ok, why)
	local s = known[key] and store()
	if not s then return false end
	local e = type(s[key]) == "table" and s[key] or {}
	if ok then e.y = num(e.y) + 1 else e.n, e.x = num(e.n) + 1, why and tostring(why):sub(1, 40) or nil end
	s[key] = e
	return true
end

-- A word seen for one of A.SEEN.
function A.Saw(key, word)
	local s = known[key] and store()
	if not s then return false end
	local e = type(s[key]) == "table" and s[key] or {}
	local n = 0
	for _ in pairs(e) do n = n + 1 end
	if e[word] or n < A.WORDS then e[word] = true end
	s[key] = e
	return true
end

-- ------------------------------------------------------------ what is seen

-- How a sender's text names one of the account's own characters; nil when
-- it is none of theirs. (A first name alone may be anybody's: a hint.)
function A.Signed(sender)
	if type(sender) ~= "string" or ns.Secret(sender) or sender == "" then return nil end
	local text = sender:lower()
	for _, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		if type(c) == "table" and type(c.name) == "string" and c.name ~= "" then
			local first = c.name:lower()
			local both = type(c.surname) == "string" and c.surname ~= "" and first .. " " .. c.surname:lower() or nil
			if both and text == both then return "name and surname" end
			if both and text:sub(1, #both + 1) == both .. "-" then return "name, surname and realm" end
			if text == first then return both and "the first name alone" or "the name" end
			if text:sub(1, #first + 1) == first .. "-" then return "the name and the realm" end
		end
	end
	return nil
end

ns.On("MAIL_INBOX_UPDATE", function()
	for i = 1, GetInboxNumItems and num((GetInboxNumItems())) or 0 do
		local _, _, sender = GetInboxHeaderInfo(i)
		local how = A.Signed(sender)
		if how then A.Saw("sender", how) end
	end
end)

-- The game keeps the two windows open together only on an interface wide
-- enough: 1,666 units by its own code.
-- (Its own window opens, and the other closes, before an addon hears of it.)
local closed
ns.On("AUCTION_HOUSE_CLOSED", function() closed = ns.Clock() end)
ns.On("TRADE_SKILL_SHOW", function()
	if not (ns.Items and C_Timer and C_Timer.After) then return end
	local went = closed ~= nil and math.abs(ns.Clock() - closed) < 0.1
	if not (went or ns.Items.AuctionOpen()) then return end
	C_Timer.After(1, function()
		ns.Safe(A.Saw, "windows", string.format("%s, at %d units", not went and ns.Items.AuctionOpen() and "both stay" or "the auction house closes",
			UIParent and UIParent.GetWidth and math.floor(num(UIParent:GetWidth())) or 0))
	end)
end)

-- The stacks of junk in the bags (grey, with a merchant's price).
local function junk()
	local n = 0
	for _, bag in ipairs(ns.BagIDs and ns.BagIDs() or {}) do
		for slot = 1, num(C_Container.GetContainerNumSlots(bag)) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.hasNoValue and ns.Guard and ns.Guard.Poor(info.itemID) then n = n + 1 end
		end
	end
	return n
end

ns.On("PLAYER_LOGIN", function()
	local M = C_MerchantFrame
	if not (type(M) == "table" and type(M.SellAllJunkItems) == "function" and type(hooksecurefunc) == "function" and C_Timer and C_Timer.After) then return end
	ns.HookGame(M, "SellAllJunkItems", function()
		local before = junk()
		if before == 0 then return end
		C_Timer.After(3, function() ns.Safe(function() A.Note("junk", junk() < before, "still in the bags") end) end)
	end)
end)

-- ------------------------------------------------------------- what is told

-- What the client, the trainers' windows and the recipes read say, without
-- waiting for anything to happen.
local function told(out)
	local function add(fmt, ...) out[#out + 1] = { text = string.format(fmt, ...) } end
	local bank = ReagentsFromBankAllowed
	if type(bank) == "function" then
		local ok, yes = pcall(bank)
		add("crafting takes what lies in the bank: %s", not ok and "not told" or yes and "yes" or "no")
	else
		add("crafting takes what lies in the bank: this client does not say")
	end
	local M = C_MerchantFrame
	if type(M) == "table" and type(M.IsSellAllJunkEnabled) == "function" then
		local ok, yes = pcall(M.IsSellAllJunkEnabled)
		add("the game's button for the junk: %s", ok and yes and "there" or "not there")
	end
	local ranks = {}
	for slug, t in pairs(ns.db and type(ns.db.trainers) == "table" and ns.db.trainers or {}) do
		for _, l in pairs(type(t) == "table" and type(t.lines) == "table" and t.lines or {}) do
			if type(l) == "table" and l.rk then ranks[#ranks + 1] = string.format("%s over %s from skill %s, level %s", tostring(slug), tostring(l.rk), tostring(l.s), tostring(l.lv)) end
		end
	end
	table.sort(ranks)
	for i, text in ipairs(ranks) do if i <= 12 then add("rank at a trainer: %s", text) end end
	-- (Two recipes of one name: Planner.lua P.MarkCopies.)
	local c = ns.Char and ns.Char() or {}
	for _, p in ipairs(type(c.professions) == "table" and c.professions or {}) do
		local slug = ns.ProfessionSlug(p.name)
		local list = slug and ns.Planner and ns.Planner.Recipes(slug) or {}
		local n = 0
		for _, r in ipairs(list) do if r.copy then n = n + 1 end end
		if #list > 0 then add("%s: %d recipes listed by the game, %d with the name of another", slug, #list, n) end
	end
end

-- The check's lines: { { text, bad (it was tried and never worked) } … }.
function A.Say()
	local out, never = {}, {}
	local s = store() or {}
	for _, k in ipairs(A.KEYS) do
		local e = type(s[k[1]]) == "table" and s[k[1]] or nil
		if e then
			out[#out + 1] = { text = string.format("%s: %d times, %d not%s", k[2], num(e.y), num(e.n), e.x and " (" .. e.x .. ")" or ""), bad = num(e.y) == 0 and num(e.n) > 0 or nil }
		else
			never[#never + 1] = k[2]
		end
	end
	for _, k in ipairs(A.SEEN) do
		local words = {}
		for word in pairs(type(s[k[1]]) == "table" and s[k[1]] or {}) do words[#words + 1] = tostring(word) end
		table.sort(words)
		if #words > 0 then out[#out + 1] = { text = k[2] .. ": " .. table.concat(words, "; ") } else never[#never + 1] = k[2] end
	end
	told(out)
	if #never > 0 then out[#out + 1] = { text = "not seen yet with this version: " .. table.concat(never, "; ") } end
	return out
end
