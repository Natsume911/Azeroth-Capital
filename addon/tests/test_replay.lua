-- The replay suite: real-shaped saves played through the addon, with
-- Lua 5.1:
--
--   cd addon/tests && lua5.1 test_replay.lua
--
-- Each save (the fixtures' saves, then every .lua file in
-- fixtures/replay/: the owner's own saves, anonymised, dropped there) is
-- loaded as the game loads it, in a game of its own, alone and beside the
-- app's data; then everything that decides what to buy, post, craft and
-- sell runs on it. Nothing may raise or record an error, and what comes
-- out keeps the rules: the purchases within the gold less the reserve and
-- their ceilings, no post outside its band nor for more than the bags
-- hold, no price written under what a merchant pays after the cut. The
-- engine plays the same saves (capital-engine invariants.rs).

package.path = "./?.lua;" .. package.path

local LUA = (arg and arg[-1]) or "lua5.1"
local FIXTURES = "../../fixtures/"
local SAVES = { "AzerothCapital.sample.lua", "addon_harness_output.lua", "vendor_harness_output.lua" }

-- ------------------------------------------------------- one save, alone

local function replay(path)
	local mock = dofile("wow_mock.lua")
	local W = dofile("sets_world.lua")
	local problems = {}
	local function problem(msg) problems[#problems + 1] = msg end
	local ns = mock.loadAddon("../AzerothCapital")
	-- The game reads the saved variables after the files, before
	-- ADDON_LOADED.
	local chunk = assert(loadfile(path))
	setfenv(chunk, setmetatable({}, { __index = _G, __newindex = function(_, k, v) rawset(_G, k, v) end }))
	chunk()
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
	AzerothCapitalDB.settings.autoScan = false
	local S, Q, G, D, V, C, A = ns.Sets, ns.Queue, ns.Guard, ns.Disenchant, ns.Vendor, ns.CraftQueue, ns.Auctionator

	local function try(name, f, ...)
		local ok, a, b = pcall(f, ...)
		if not ok then problem(name .. " raised: " .. tostring(a)) return nil end
		return a, b
	end

	-- The items the save speaks of: the bags of every character, the scan's.
	local items, seen = {}, {}
	local function add(id)
		id = tonumber(id)
		if id and not seen[id] then seen[id], items[#items + 1] = true, id end
	end
	for _, c in pairs(AzerothCapitalDB.characters or {}) do
		for _, where in ipairs({ "bags", "bank" }) do
			for _, e in ipairs(type(c) == "table" and type(c[where]) == "table" and c[where] or {}) do add(type(e) == "table" and e.i) end
		end
	end
	for id in pairs(type(AzerothCapitalDB.scan) == "table" and type(AzerothCapitalDB.scan.items) == "table" and AzerothCapitalDB.scan.items or {}) do add(id) end

	local function decide(label)
		local sets = try(label .. ": the sets", S.Compute)
		if sets then
			if sets.spent > sets.spendable or sets.left < 0 then problem(string.format("%s: the sets spend %d of %d", label, sets.spent, sets.spendable)) end
			for _, e in ipairs(sets.lines) do
				if e.need <= 0 or (not e.vendor and not e.cv and e.cost > e.need * e.max) then problem(string.format("%s: line %d buys %d for %d at most %s", label, e.i, e.need, e.cost, tostring(e.max))) end
			end
		end
		local buy = try(label .. ": the buy list", Q.BuyList)
		for _, e in ipairs(buy or {}) do
			if not (e.need > 0 and tonumber(e.max) and e.max > 0) then problem(string.format("%s: buy line %d: %s at %s", label, e.i, tostring(e.need), tostring(e.max))) end
		end
		local posts = try(label .. ": the post list", Q.PostList)
		for _, p in ipairs(posts or {}) do
			if not (p.need > 0 and p.min <= p.normal and p.normal <= p.max) then problem(string.format("%s: post %d: %d at %s/%s/%s", label, p.i, p.need, tostring(p.min), tostring(p.normal), tostring(p.max))) end
			local held = C_Item.GetItemCount(p.i) or 0
			if held > 0 and p.need > held then problem(string.format("%s: posts %d of %d held", label, p.need, held)) end
		end
		local cut = G.Cut()
		for _, id in ipairs(items) do
			local s = try(label .. ": the price written for " .. id, G.SellPrice, id, 1)
			local vendor = G.VendorPrice(id)
			if s and vendor and math.floor(s.price * (1 - cut)) <= vendor then problem(string.format("%s: writes %d for %d, a merchant pays %d", label, s.price, id, vendor)) end
		end
		try(label .. ": the gear to disenchant", D.Deals, 20)
		try(label .. ": the merchant's resale plan", V.Replan)
		for spell in pairs(AzerothCapitalDB.schematics or {}) do try(label .. ": recipe " .. tostring(spell), C.Value, spell) end
		try(label .. ": Auctionator's lists", A.Lists, { ConvertToSearchString = function(_, t) return t.searchString end })
		for _, cmd in ipairs({ "perf", "errors" }) do try(label .. ": /ac " .. cmd, SlashCmdList.AZEROTHCAPITAL, cmd) end
	end

	AzerothCapitalAppData = nil
	decide("alone")
	-- Beside an app's data (the world of the sets' tests) and the bags it
	-- assumes.
	W.state(mock, ns, {})
	-- And a band to post at for what the bags hold (a merchant's price
	-- for some of it above the band: the floor holds).
	local posts = {}
	for _, bag in pairs(mock.containers) do
		for _, e in pairs(bag) do
			if type(e) == "table" and e.itemID then posts[#posts + 1] = { i = e.itemID, n = 5, min = 60, normal = 90, max = 140, name = "#" .. e.itemID } end
		end
	end
	AzerothCapitalAppData.posts = posts
	decide("with the app's data")
	local errors = AzerothCapitalDB.errors or {}
	if #errors > 0 then problem("errors recorded: " .. tostring(errors[1].m)) end
	if #ns.MissingFiles() > 0 then problem("files missing") end
	return problems
end

if arg and arg[1] then
	local problems = replay(arg[1])
	for _, p in ipairs(problems) do io.write("FAIL: ", p, "\n") end
	io.write(string.format("replayed %s: %d problems\n", arg[1], #problems))
	os.exit(#problems == 0 and 0 or 1)
end

-- ------------------------------------------ every save, each in a game of its own

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end

local paths = {}
for _, f in ipairs(SAVES) do paths[#paths + 1] = FIXTURES .. f end
local dropped = {}
local ls = io.popen("ls " .. FIXTURES .. "replay/*.lua 2>/dev/null")
if ls then
	for line in ls:lines() do dropped[#dropped + 1] = line end
	ls:close()
end
table.sort(dropped)
for _, p in ipairs(dropped) do paths[#paths + 1] = p end

for _, path in ipairs(paths) do
	local p = io.popen(LUA .. " test_replay.lua " .. string.format("%q", path) .. " 2>&1")
	local out = p:read("*a")
	p:close()
	local ok = out:find("replayed .-: 0 problems") ~= nil
	check(ok, path .. ":\n" .. out)
end

io.write(string.format("replay tests: %d passed, %d failed (%d saves, %d dropped in fixtures/replay)\n", passed, failures, #paths, #dropped))
if failures > 0 then os.exit(1) end
