-- The work the addon's gestures cost, held to a budget (bench_hot.lua: a
-- heavy player, five full bags, 500 recipes, 15 000 prices, a week of 6 000
-- items), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_budget.lua
--
-- Counted in Lua steps, not in time: the same on a busy computer as on an
-- idle one. A budget is about half as much again as the gesture costs now;
-- before 0.21 most cost three to ten times that (docs/PERFORMANCE.md). Over
-- it, something is worked out again that was kept: profile it before
-- raising the figure.

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end

-- Thousands of steps: with the app's data, without the app.
local BUDGET = {
	["tooltip, nothing moved"] = { 12, 15 },
	["tooltip, after the bags moved"] = { 170, 30 },
	["the day's list"] = { 460, 700 },
	["recipes that pay"] = { 320, 320 },
	["the bags moved: its frames"] = { 1300, 2250 }, -- (with the materials a recipe makes itself)
	["terminal opened"] = { 900, 1550 },
	["terminal: today"] = { 1400, 1550 },
	["terminal: market"] = { 20, 20 },
	["terminal: production"] = { 560, 480 }, -- (with what Today says to craft)
	["terminal: recipes"] = { 40, 40 },
	["terminal: sell"] = { 560, 560 },
	["terminal: favor"] = { 1250, 1350 },
	["terminal: quests"] = { 1750, 1900 },
	["auction house opened"] = { 30, 30 },
	["merchant opened"] = { 90, 30 },
	-- (The addon's own part is 3: the rest is the simulated game looking
	-- through every frame drawn so far, more with each new page.)
	["chat: a line of trade talk"] = { 22, 22 },
}

for column, mode in ipairs({ "app", "alone" }) do
	local p = assert(io.popen("lua5.1 bench_hot.lua " .. mode))
	local seen = {}
	for line in p:lines() do
		local name, steps = line:match("^  (.-)%s+[%d%.]+ ms .- ([%d%.]+) k steps")
		if name then seen[name] = tonumber(steps) end
	end
	p:close()
	for name, budget in pairs(BUDGET) do
		local k = seen[name]
		check(k and k <= budget[column], string.format("%s, %s: %s thousand steps, at most %d", mode == "app" and "with the app" or "without the app", name, tostring(k), budget[column]))
	end
end

io.write(string.format("budget tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
