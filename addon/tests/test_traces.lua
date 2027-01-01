-- Tests of what finds the addon's traces in the game's tables (Traces.lua)
-- and of its last steps and the errors nobody caught (Trail.lua), with
-- Lua 5.1:
--
--   cd addon/tests && lua5.1 test_traces.lua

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

-- Who wrote a field: what the tests say, the game itself otherwise.
local wrote = setmetatable({}, { __mode = "k" })
local function write(t, key, value, addon)
	t[key] = value
	wrote[t] = wrote[t] or {}
	wrote[t][key] = addon
end
function issecurevariable(t, key)
	if key == nil then t, key = _G, t end
	assert(type(t) == "table" and type(key) == "string", "issecurevariable takes a table and a name")
	local who = wrote[t] and wrote[t][key]
	return who == nil, who
end
ScriptErrorsFrame = { DisplayMessageInternal = function() end }

local ns = mock.loadAddon("../AzerothCapital")
mock.expectErrors("")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local R, L = ns.Traces, ns.Trail
local ME = ns.name

-- A frame of the game's, named or not: its functions are the client's,
-- not in its table.
local kids = setmetatable({}, { __mode = "k" })
local function frame(name, parent)
	local f = setmetatable({ [0] = newproxy() }, { __index = {
		GetName = function() return name end, IsForbidden = function() return false end, GetChildren = function(self) return unpack(kids[self] or {}) end,
	} })
	if parent then
		kids[parent] = kids[parent] or {}
		table.insert(kids[parent], f)
	end
	return f
end
local function said(list) return table.concat(R.Say(list), "\n") end

-- ------------------------------------------------------- what it finds
do
	local game = frame("SomeFrame")
	game.Panel = { deep = { value = 1 }, rows = { { a = 1 }, { a = 2 }, { a = 3 } } }
	local found = R.Walk({ SomeFrame = game })
	check(#found.mine == 0 and #found.frames == 0 and found.fields > 0, "the game's own: nothing: " .. said(found.mine))
	write(game.Panel, "bankType", 1, ME)
	write(game.Panel.deep, "value", 2, ME)
	write(game.Panel.deep, "other", 2, "Auctionator")
	for _, row in ipairs(game.Panel.rows) do row.b = 1 write(row, "a", 9, ME) end
	found = R.Walk({ SomeFrame = game })
	check(said(found.mine) == "SomeFrame.Panel.bankType\nSomeFrame.Panel.deep.value\nSomeFrame.Panel.rows[n].a x3", "each field it wrote, by its path: " .. said(found.mine))
	check(found.others.Auctionator == 1 and found.own == 0, "the others' are counted")
	-- The ten buttons of one window are one line; what weighs comes first.
	local said2 = R.Say({ { "MerchantItem5ItemButton.count" }, { "MerchantItem6ItemButton.count" }, { "ContainerFrame6.size" }, { "BankPanel.bankType" } })
	check(table.concat(said2, "|") == "BankPanel.bankType|ContainerFrame#.size|MerchantItem#ItemButton.count x2", "what weighs first, numbered windows together: " .. table.concat(said2, "|"))
	-- A table all its own is one line, and is not gone into.
	local own = {}
	write(own, "x", 1, ME)
	write(own, "y", { inside = 1 }, ME)
	game.Panel.extra = own
	found = R.Walk({ SomeFrame = game })
	check(said(found.mine):find("SomeFrame.Panel.extra (made by the addon)", 1, true) and not said(found.mine):find("extra.x", 1, true), "a table of its own: one line: " .. said(found.mine))
	-- What another addon put there is not entered.
	local theirs = { mine = 1 }
	write(theirs, "mine", 1, ME)
	write(game.Panel, "aux", theirs, "Auctionator")
	found = R.Walk({ SomeFrame = game })
	check(not said(found.mine):find("aux", 1, true), "not into what other addons made")
	-- Its own frames in the game's windows; not what they hold.
	local mine = frame("AzerothCapitalStrip", game)
	write(mine, "text", "x", ME)
	local plain = frame(nil, game)
	write(plain, "label", "x", ME)
	frame(nil, mine)
	found = R.Walk({ SomeFrame = game })
	check(said(found.frames):find("SomeFrame.AzerothCapitalStrip", 1, true), "its frame by name: " .. said(found.frames))
	check(said(found.frames):find("SomeFrame:n (made by the addon)", 1, true), "its frame without one")
	check(not said(found.mine):find("label", 1, true) and not said(found.mine):find("text", 1, true), "their fields are its own business")
	-- Going round in a circle ends; the game's big tables are not entered
	-- from a window.
	game.Panel.back, game.Panel.world, game.up = game, _G, UIParent
	found = R.Walk({ SomeFrame = game })
	check(found.tables < 60, "a circle ends: " .. found.tables)
	check(R.Walk({ SomeFrame = game }, nil, 3).cut and not found.cut, "it stops where told, and says so")
	-- A table that changes while it is read does not stop it.
	local n = 0
	for i = 1, 900 do game.Panel["k" .. i] = i end
	found = R.Walk({ SomeFrame = game }, function()
		n = n + 1
		for i = 1, 900 do game.Panel["k" .. i] = nil end
	end)
	check(n > 0 and found ~= nil, "a table that changes meanwhile")
	-- Nor hides what the addon wrote in it: other fields come and go, and
	-- the table is laid out anew, between one piece and the next.
	local big = {}
	for i = 1, 3000 do big["k" .. i] = i end
	for i = 1, 3000, 100 do write(big, "k" .. i, i, ME) end
	local turn = 0
	found = R.Walk({ Big = big }, function()
		turn = turn + 1
		for i = 1, 400 do big["new" .. turn .. "x" .. i] = i end
		for i = 2, 3000, 7 do big["k" .. i] = nil end
	end)
	check(turn > 3 and #found.mine == 30 and found.failed == 0, "none of its fields is missed meanwhile: " .. #found.mine .. " of 30, " .. found.failed .. " not read")
	-- One that cannot be read is said; what the client keeps secret is left.
	local real, secret = next, { x = 1 }
	local closed, nest = { a = 1 }, {}
	nest.closed, nest.secret, nest.open = closed, secret, { b = 1 }
	next = function(t, k) if t == closed then error("no") end return real(t, k) end
	issecretvalue = function(v) return v == secret end
	local hidden = frame("Other")
	kids[hidden] = { secret, frame("Seen") }
	found = R.Walk({ Nest = nest, Other = hidden })
	next, issecretvalue = real, nil
	check(found.failed == 1, "one that cannot be read is counted: " .. found.failed)
	check(found.tables == 5, "a secret one is not entered: " .. found.tables)
end

-- ---------------------------------------------- the whole game's tables
do
	write(_G, "AzerothCapitalThing", {}, ME)
	write(_G, "SLASH_AZEROTHCAPITAL9", "/ac", ME)
	write(_G, "SomeGameSwitch", 1, ME)
	local pauses = 0
	local found = R.Walk(nil, function() pauses = pauses + 1 end)
	check(said(found.mine):find("SomeGameSwitch", 1, true), "a global of the game's it wrote: " .. said(found.mine):sub(1, 400))
	check(not said(found.mine):find("AzerothCapitalThing", 1, true) and found.own >= 2, "its own names are only counted: " .. found.own)
	check(pauses > 10, "a piece at a time: " .. pauses)
	SomeGameSwitch = nil
	local secure = issecurevariable
	issecurevariable = nil
	check(R.Walk() == nil, "a client that does not say: nil")
	issecurevariable = secure
end

-- ------------------------------------------------------ after a visit
do
	MerchantFrame = frame("MerchantFrame")
	MerchantFrame.page, MerchantFrame.rows = 1, 10
	check(R.left.merchant == nil, "before a visit: nothing said")
	mock.fire("MERCHANT_SHOW")
	check(L.open.merchant and L.Visits().merchant == 1, "a visit is counted")
	mock.fire("MERCHANT_SHOW")
	check(L.Visits().merchant == 1, "told twice, once")
	write(MerchantFrame, "page", 2, ME)
	mock.fire("MERCHANT_CLOSED")
	check(R.left.merchant and R.left.merchant[1] == "MerchantFrame.page", "what it left there: " .. table.concat(R.left.merchant or {}, ", "))
	check(not L.open.merchant, "closed")
	local visits = L.Visits()
	visits.v = "0.0.1"
	check(L.Visits().merchant == nil and L.Visits().v == ns.version, "another version counts anew")
end

-- ------------------------------------------------------- the last steps
do
	L.Forget()
	check(#L.Last() == 0, "none yet")
	L.Add("one")
	mock.now = mock.now + 2
	L.Add("two")
	L.Add("two")
	local last = L.Last()
	check(#last == 2 and last[1]:find("one$") and last[2]:find("two x2$"), "in order, the same one counted: " .. table.concat(last, " | "))
	for i = 1, 200 do L.Add("step " .. i) end
	check(#L.Last(500) == L.MOST and L.Last(3)[3]:find("step 200$") and L.Last(3)[1]:find("step 198$"), "the newest are kept")
	L.Add("three")
	ns.RecordError("Interface\\AddOns\\AzerothCapital\\Guard.lua:12: boom")
	local e = ns.db.errors[#ns.db.errors]
	check(type(e.t) == "table" and e.t[#e.t]:find("three$"), "an error keeps the steps before it")
	L.Add("four")
	ns.RecordError("Interface\\AddOns\\AzerothCapital\\Guard.lua:12: boom")
	check(e.n == 2 and e.t[#e.t]:find("three$"), "of its first time")
end

-- ------------------------------------------------- errors nobody caught
do
	check(L.hears == true, "the game's list of errors is heard")
	ns.db.errors, ns.db.errorCount = {}, nil
	local others = L.others
	check(L.Uncaught("Interface/AddOns/Auctionator/x.lua:1: bad", "x.lua:1") == false and L.others == others + 1 and #ns.db.errors == 0, "another addon's: counted alone")
	check(L.Uncaught("Interface/AddOns/AzerothCapital/Vendor.lua:9: bad", "") == true and ns.db.errors[1].m:find("^uncaught: Vendor.lua:9: bad"), "the addon's: recorded: " .. tostring(ns.db.errors[1] and ns.db.errors[1].m))
	check(L.Uncaught("Blizzard_BankUI/BankFrame.lua:40: bad", "[Interface/AddOns/Blizzard_BankUI/BankFrame.lua]:40\n[Interface/AddOns/AzerothCapital/Errands.lua]:210: in function <x>") == true
		and ns.db.errors[2].m:find("(from Errands.lua:210)", 1, true), "the game's own, run from it: where from: " .. tostring(ns.db.errors[2] and ns.db.errors[2].m))
	ScriptErrorsFrame.DisplayMessageInternal(ScriptErrorsFrame, "Interface/AddOns/AzerothCapital/Raid.lua:3: bad", false, "", "")
	check(ns.db.errors[3] and ns.db.errors[3].m:find("Raid.lua:3", 1, true), "from the game's list itself")
end

mock.recorded = {}
io.write(string.format("traces tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
