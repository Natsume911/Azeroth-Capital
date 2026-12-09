-- The rules written in both the addon (Lua) and the engine (Rust) answer the
-- shared cases of fixtures/parity.lua alike (the engine's side:
-- crates/capital-engine/src/tests.rs).
package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")

local passed, failures = 0, 0
local function check(ok, what)
	if ok then
		passed = passed + 1
	else
		failures = failures + 1
		io.write("FAIL: " .. what .. "\n")
	end
end

dofile("../../fixtures/parity.lua")

for i, c in ipairs(Parity.ceiling) do
	local held = ns.Guard.CeilToUsual(c.ask, c.usual)
	check(held == c.held, string.format("ceiling %d: %d, not %d", i, held, c.held))
end
check(#Parity.ceiling >= 5, "ceiling cases")

local function near(a, b)
	if a == nil or b == nil then return a == b end
	return math.abs(a - b) < 1e-9
end
for i, c in ipairs(Parity.payback) do
	local crafts, days, level = ns.RecipeItems.Payback(c.price, c.profit, c.sold, c.cd)
	check(crafts == c.crafts, string.format("payback %d: crafts %s, not %s", i, tostring(crafts), tostring(c.crafts)))
	check(near(days, c.days), string.format("payback %d: days %s, not %s", i, tostring(days), tostring(c.days)))
	check(level == c.level, string.format("payback %d: %s, not %s", i, tostring(level), tostring(c.level)))
end
check(#Parity.payback >= 10, "payback cases")

io.write(string.format("parity tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
