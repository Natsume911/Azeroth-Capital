-- Cases the engine (Rust) and the addon (Lua) must answer alike. The same
-- rules are written in both languages; each side's tests read this file:
-- crates/capital-engine/src/tests.rs and addon/tests/test_parity.lua.
-- A missing field is "unknown" (nil).
Parity = {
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
}
