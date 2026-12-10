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

local G = ns.Guard
local curves = { class = G.CLASS, all = { { 1, 1, 1, 1, 1 }, { 1, 1, 1, 1, 1 }, { 1, 1, 1, 1, 1 } }, never = { { 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0 } } }
for i, c in ipairs(Parity.duration) do
	local a = G.PickDuration({ margin = c.margin, vendor = c.vendor, rates = c.neutral and G.RATES.neutral or G.RATES.faction, qty = c.qty, ahead = c.ahead,
		sold = c.sold, curve = curves[c.curve], sessions = G.SessionHours(c.sessions), hour = c.hour, correction = c.correction })
	check(a.best == c.best and a.reason == c.reason, string.format("duration %d: %s h (%s), not %s h (%s)", i, tostring(a.best), tostring(a.reason), c.best, c.reason))
	for k = 1, 3 do
		check(math.abs(a.per[k].p_first - c.p[k]) < 1e-6, string.format("duration %d: p %d = %.9f, not %.9f", i, k, a.per[k].p_first, c.p[k]))
		check(math.abs(a.per[k].net - c.net[k]) < 1e-3, string.format("duration %d: net %d = %.6f, not %.6f", i, k, a.per[k].net, c.net[k]))
	end
end
check(#Parity.duration >= 8, "duration cases")

for i, c in ipairs(Parity.headline) do
	for _, lang in ipairs({ "it", "en" }) do
		local got = ns.Terminal.Headline(c, lang)
		check(got == c[lang], string.format("headline %d (%s): %q, not %q", i, lang, got, c[lang]))
	end
end
check(#Parity.headline >= 4, "headline cases")

io.write(string.format("parity tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
