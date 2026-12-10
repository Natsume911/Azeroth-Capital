-- Cases the engine (Rust) and the addon (Lua) must answer alike. The same
-- rules are written in both languages; each side's tests read this file:
-- crates/capital-engine/src/tests.rs and addon/tests/test_parity.lua.
-- A missing field is "unknown" (nil).
Parity = {
	-- Today's head line: the median and the band in whole gold (halves away
	-- from zero); without a band the mean, said to have no range; "nothing
	-- to do" for a plan with no line (`lines`, 1 when missing). today.rs
	-- `headline_in` with outcome.rs `whole_gold`, Terminal.lua `T.Headline`
	-- with `T.Gold`.
	headline = {
		{ p10 = 205000, p50 = 375000, p90 = 524999, it = "Oggi circa 38 g (tra 21 e 52)", en = "Today: about 38g (21 to 52)" },
		{ mean = 120000, it = "Oggi circa 12 g (senza fascia)", en = "Today: about 12g (no range)" },
		{ mean = 0, lines = 0, it = "Oggi: niente da fare", en = "Today: nothing to do" },
		{ p10 = -25000, p50 = 4999, p90 = 15000, it = "Oggi circa 0 g (tra -3 e 2)", en = "Today: about 0g (-3 to 2)" },
		{ p10 = 1500000, p50 = 2449999, p90 = 2450000, it = "Oggi circa 245 g (tra 150 e 245)", en = "Today: about 245g (150 to 245)" },
		{ p10 = -60000, p50 = -15000, p90 = -5000, it = "Oggi circa -2 g (tra -6 e -1)", en = "Today: about -2g (-6 to -1)" },
	},
	-- A sale price held to the item's usual one (USUAL_CEILING, 1.5):
	-- pricing.rs `held_to_usual`, Guard.lua `G.CeilToUsual`.
	ceiling = {
		{ ask = 1000, usual = 72, held = 108 },
		{ ask = 50, usual = 72, held = 50 },
		{ ask = 101, usual = 67, held = 101 },
		{ ask = 1000, usual = 67, held = 101 }, -- 100.5 rounds up
		{ ask = 2, usual = 1, held = 2 },
		{ ask = 999999, usual = 123457, held = 185186 },
	},
	-- A recipe bought at `price`: in how many crafts and days (selling a
	-- tenth of the product's sales) it pays for itself, and the verdict.
	-- recipe_offers.rs `payback`, RecipeItems.lua `R.Payback`.
	payback = {
		{ price = 20000, profit = 5000, sold = 10, crafts = 4, days = 4, level = "good" },
		{ price = 20000, profit = 5000, sold = 2, crafts = 4, days = 20, level = "slow" },
		{ price = 20000, profit = 5000, sold = 0.5, crafts = 4, days = 80, level = "bad" },
		{ price = 20000, profit = 5000, sold = 0.1, crafts = 4, days = 400, level = "slow" }, -- hardly sells
		{ price = 20000, profit = -100, sold = 10, level = "bad" },
		{ price = 20000, sold = 10, level = "unknown" },
		{ price = 20000, profit = 5000, sold = 10, cd = true, crafts = 4, level = "slow" },
		{ price = 7, profit = 3, sold = 30, crafts = 3, days = 1, level = "good" },
		{ price = 20000, profit = 100, crafts = 200, level = "slow" }, -- sales unknown
		{ price = 7000, profit = 1000, sold = 10, crafts = 7, days = 7, level = "good" },
		{ price = 30000, profit = 1000, sold = 10, crafts = 30, days = 30, level = "slow" },
		{ price = 31000, profit = 1000, sold = 10, crafts = 31, days = 31, level = "bad" },
		{ profit = 500, sold = 10, level = "good" }, -- the recipe's price unknown
	},
	-- The hours (UTC) a player lists at: his region's evening (and lunch,
	-- morning) until a week of his own days at the auction house is
	-- measured, then the most frequent starts of his sessions at least three
	-- hours apart. duration.rs `regional_session_hours` and
	-- `measured_session_hours`, Guard.lua `G.RegionalHours` and
	-- `G.MeasuredHours`. `days`: the hours in game of each day, one bit an
	-- hour; `hours` nil: not measured.
	hours = {
		{ region = "eu", n = 1, regional = { 20 } },
		{ region = "eu", n = 3, regional = { 7, 12, 20 } },
		{ region = "us", n = 1, regional = { 2 } },
		{ region = "us", n = 2, regional = { 2, 18 } },
		{ region = "tw", n = 3, regional = { 0, 5, 13 } },
		{ region = "xx", n = 2, regional = { 13, 21 } },
		{ n = 1, days = { 16252928, 16252928, 16252928, 16252928, 16252928, 16252928, 16257024 }, hours = { 19 } },
		{ n = 2, days = { 16252928, 16252928, 16252928, 16252928, 16252928, 16252928, 16257024 }, hours = { 12, 19 } },
		{ n = 1, days = { 16252928, 16252928, 16252928, 16252928, 16252928, 16252928 } },
		{ n = 1, days = { 12582915, 12582915, 12582915, 12582915, 12582915, 12582915, 12582915 }, hours = { 22 } },
		{ n = 3, days = { 768, 768, 768, 98304, 98304, 3145728, 3145728, 3145728, 3145728 }, hours = { 8, 15, 20 } },
		{ n = 2, days = { 768, 1536, 768, 1536, 768, 1536, 768 }, hours = { 8 } },
	},
	-- The length of an auction: per unit, margin × the chance the lot sells
	-- within three listings − deposit × the listings expected to expire,
	-- each listing posted at a session of the player, selling in its hours
	-- at the front at the sales of its hours of the day; the longest within
	-- 2 % of the margin. duration.rs `pick_duration`, Guard.lua
	-- `G.PickDuration`. `curve`: the class's ("class"), every hour at the
	-- front ("all"), none ("never"). p: chance the first listing of 2, 8, 24
	-- hours sells the lot; net: per unit at 2, 8, 24 hours (copper).
	duration = {
		{ margin = 1000, vendor = 100, neutral = false, qty = 40, ahead = 0, sold = 400, sessions = 1, hour = 21, correction = 1, curve = "class", best = 24, reason = "best", p = { 0.172913386, 0.638673538, 0.780000000 }, net = { 423.828255, 942.045231, 972.609120 } },
		{ margin = 1000, vendor = 2000, neutral = false, qty = 25, ahead = 0, sold = 400, sessions = 3, hour = 13, correction = 1, curve = "class", best = 8, reason = "best", p = { 0.331170047, 0.705678697, 0.830000000 }, net = { 593.577377, 809.657705, 750.511400 } },
		{ margin = 1000, vendor = 0, neutral = false, qty = 1, ahead = 0, sold = 400, sessions = 1, hour = 21, correction = 1, curve = "all", best = 24, reason = "tie_longer", p = { 1.000000000, 1.000000000, 1.000000000 }, net = { 1000.000000, 1000.000000, 1000.000000 } },
		{ margin = 1000, vendor = 100, neutral = false, qty = 40, ahead = 0, sold = 400, sessions = 1, hour = 21, correction = 1, curve = "never", best = 24, reason = "not_worth", p = { 0.000000000, 0.000000000, 0.000000000 }, net = { -15.000000, -60.000000, -180.000000 } },
		{ margin = 1000, vendor = 500, neutral = true, qty = 10, ahead = 0, sold = 100, sessions = 1, hour = 21, correction = 1, curve = "class", best = 8, reason = "best", p = { 0.172913386, 0.638673538, 0.780000000 }, net = { 174.594747, 683.297916, 570.780000 } },
		{ margin = 1000, vendor = 50, neutral = false, qty = 10, ahead = 30, sold = 200, sessions = 3, hour = 8, correction = 1, curve = "class", best = 24, reason = "best", p = { 0.000000000, 0.335742154, 0.720000000 }, net = { -7.500000, 751.500518, 966.637440 } },
		{ margin = 100, vendor = 400, neutral = false, qty = 20, ahead = 0, sold = 1000, sessions = 2, hour = 20, correction = 1, curve = "class", best = 2, reason = "best", p = { 0.600000000, 0.760000000, 0.886666667 }, net = { 81.120000, 73.703680, 69.222394 } },
		{ margin = 1000, vendor = 200, neutral = false, qty = 30, ahead = 0, sold = 300, sessions = 1, hour = 21, correction = 0.5, curve = "class", best = 24, reason = "best", p = { 0.000000000, 0.465265516, 0.720000000 }, net = { -30.000000, 808.154386, 932.405760 } },
		{ margin = 2500, vendor = 0, neutral = false, qty = 5, ahead = 0, sold = 0, sessions = 1, hour = 21, correction = 1, curve = "class", best = 24, reason = "not_worth", p = { 0.000000000, 0.000000000, 0.000000000 }, net = { 0.000000, 0.000000, 0.000000 } },
	},
}
