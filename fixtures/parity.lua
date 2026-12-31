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
	-- What the next two raid nights take of a consumable used `per` a night
	-- (the median: a half when the two middle nights differ), kept from
	-- sale: raid_night.rs `nights_need`, Raid.lua `R.NightsNeed`.
	raid_nights = {
		{ per = 3, need = 6 },
		{ per = 1.5, need = 3 },
		{ per = 0.5, need = 1 },
		{ per = 0, need = 0 },
	},
	-- Never following a dump down: the price held (`hold`, missing: the
	-- market's) while the first real price is `first`, the usual one `usual`
	-- and `expired` auctions of the item ran out. dip.rs `hold_price`,
	-- Guard.lua `G.HoldPrice`.
	dip = {
		{ first = 60000, usual = 120000, expired = 0, hold = 108000 },
		{ first = 60000, usual = 120000, expired = 1, hold = 108000 },
		{ first = 60000, usual = 120000, expired = 2 },
		{ first = 95999, usual = 120000, expired = 0, hold = 108000 },
		{ first = 96000, usual = 120000, expired = 0 },
		{ first = 130000, usual = 120000, expired = 0 },
		{ first = 3, usual = 5, expired = 0, hold = 5 }, -- 4.5 rounds up
		{ first = 4, usual = 5, expired = 0 },
		{ first = 1, usual = 1, expired = 0 },
		{ first = 70, usual = 123, expired = 0, hold = 111 },
		{ first = 0, usual = 100, expired = 0 },
		{ first = 100, usual = 0, expired = 0 },
	},
	-- The least price that sells without a loss: what a unit `cost`, once the
	-- house's `cut` is taken. dip.rs `break_even`, Market.lua `ns.EvenPrice`.
	break_even = {
		{ cost = 950, cut = 0.05, even = 1000 },
		{ cost = 951, cut = 0.05, even = 1002 },
		{ cost = 1, cut = 0.05, even = 2 },
		{ cost = 850, cut = 0.15, even = 1000 },
		{ cost = 123457, cut = 0.15, even = 145244 },
	},
	-- The whole rule: the price held and what holds it (`by`: "dip", someone
	-- sells low; "cost", today's price is under what the units cost, their
	-- break-even `even`, and the item usually sells for more), the higher of
	-- the two; missing: the market's. dip.rs `hold`, Guard.lua `G.HoldRule`:
	-- the price written, the auctions to leave as they are.
	hold = {
		{ first = 60000, usual = 120000, expired = 0, hold = 108000, by = "dip" },
		{ first = 60000, usual = 120000, even = 80000, expired = 0, hold = 108000, by = "dip" },
		{ first = 60000, usual = 120000, even = 108000, expired = 0, hold = 108000, by = "dip" },
		{ first = 60000, usual = 120000, even = 110000, expired = 1, hold = 110000, by = "cost" },
		{ first = 100000, usual = 120000, even = 110000, expired = 0, hold = 110000, by = "cost" }, -- no dump, under its cost
		{ first = 100000, usual = 120000, even = 100000, expired = 0, hold = 100000, by = "cost" },
		{ first = 100000, usual = 120000, even = 120000, expired = 0, hold = 120000, by = "cost" },
		{ first = 100000, usual = 120000, even = 120001, expired = 0 }, -- it will not come back
		{ first = 60000, usual = 120000, even = 130000, expired = 0, hold = 108000, by = "dip" },
		{ first = 100000, usual = 120000, even = 90000, expired = 0 }, -- it pays its cost
		{ first = 100000, usual = 120000, expired = 0 },
		{ first = 100000, usual = 120000, even = 110000, expired = 2 }, -- two expired: the market's
		{ first = 120000, usual = 120000, even = 120000, expired = 0 },
	},
	-- The first real price of a book, the bait skipped: `levels` the cheapest
	-- prices and their units, `total` every unit on sale, `sold` the sales a
	-- day when known. What a dump is told from and a new auction is priced
	-- by. pricing.rs `first_price`, Guard.lua `G.Book`'s `first`.
	first_price = {
		{ levels = { { 1000, 50 }, { 1010, 50 } }, total = 100, first = 1000 },
		{ levels = { { 500, 1 }, { 1000, 50 } }, total = 100, first = 1000 }, -- one unit far under
		{ levels = { { 500, 10 }, { 1000, 90 } }, total = 100, first = 500 }, -- ten units are a price
		{ levels = { { 500, 10 }, { 1000, 90 } }, total = 100, sold = 600, first = 1000 }, -- but not where fifty sell in two hours
		{ levels = { { 500, 10 }, { 1000, 90 } }, total = 100, sold = 100, first = 500 },
		{ levels = { { 500, 60 }, { 1000, 40 } }, total = 100, sold = 100000, first = 500 }, -- half of what is on sale is always one
		{ levels = { { 910, 1 }, { 1000, 50 } }, total = 51, first = 910 }, -- a tenth under: no bait
		{ levels = { { 899, 1 }, { 1000, 50 } }, total = 51, first = 1000 },
		{ levels = { { 5000000, 1 }, }, total = 1, first = 5000000 }, -- (the wall of one unit: the market value, the same)
		{ levels = { { 1, 1 }, { 5000, 5 } }, total = 6, first = 5000 },
		{ levels = { { 200, 200 }, { 1000, 25 } }, total = 225, sold = 20, first = 200 }, -- two hundred of one unit
	},
	-- Whether the usual price is a level a fall can be told from: the days
	-- before today, none at a third of it or less (a market reset that
	-- ended). dip.rs `settled`, Guard.lua `G.Settled`.
	dip_level = {
		{ days = { 100, 110, 95 }, usual = 100, level = true },
		{ days = { 29, 29, 1811, 1811, 1811, 1811 }, usual = 1811, level = false },
		{ days = { 34, 100, 100 }, usual = 100, level = true },
		{ days = { 33, 100, 100 }, usual = 100, level = false },
		{ days = { 0, 100, 100 }, usual = 100, level = true }, -- sold out that day
		{ days = {}, usual = 100, level = true },
		{ days = { 100 }, usual = 0, level = false },
	},
	-- How many auctions of an item ran out one after the other: `spans`, each
	-- { hours before now it was posted, hours before now its time was up }
	-- of those that expired; `sold`, hours since its last sale. dip.rs
	-- `tries`, Guard.lua `G.Tries`.
	dip_tries = {
		{ spans = {}, n = 0 },
		{ spans = { { 30, 6 } }, n = 1 },
		{ spans = { { 30, 6 }, { 30, 6 }, { 29, 5 } }, n = 1 }, -- up together
		{ spans = { { 54, 30 }, { 30, 6 } }, n = 2 },
		{ spans = { { 30, 6 }, { 54, 30 } }, n = 2 }, -- in any order
		{ spans = { { 54, 30 }, { 31, 7 } }, n = 1 }, -- posted while the first was up
		{ spans = { { 30, 22 }, { 22, 14 }, { 14, 6 } }, n = 3 },
		{ spans = { { 54, 30 }, { 30, 6 } }, sold = 10, n = 1 }, -- one sold in between
		{ spans = { { 54, 30 }, { 30, 6 } }, sold = 2, n = 0 },
		{ spans = { { 240, 216 }, { 30, 6 } }, n = 1 }, -- nine days ago
		{ spans = { { 10, -14 } }, n = 0 }, -- still up
	},
	-- Sales a day observed first: a house's figure (`sold`, any source;
	-- missing when unknown) against the units the player sold there over
	-- the last 7 days (`units`, sale invoices): the figure kept, or raised
	-- to the player's own week (`raised`). velocity.rs `own_floor`,
	-- Market.lua `ns.OwnFloor`.
	own_floor = {
		{ sold = 0, units = 14, out = 2, raised = true },
		{ units = 14, out = 2, raised = true },
		{ sold = 5, units = 14, out = 5, raised = false },
		{ sold = 2, units = 14, out = 2, raised = false }, -- equal: kept
		{ sold = 1.5, units = 0, out = 1.5, raised = false },
		{ units = 0, raised = false },
		{ sold = 0.1, units = 1, out = 0.14285714285714285, raised = true },
		{ sold = 300, units = 2000, out = 300, raised = false },
	},
	-- How many of an item the player sells on a day it sells any: the units
	-- of each of the last 14 days (`days`, today's so far first), the middle
	-- one of the selling days, three at least; today, not over yet, never
	-- makes it lower. velocity.rs `own_pace`, Market.lua `ns.PaceOf`.
	own_pace = {
		{ days = { 40, 60, 0, 90 }, out = 60 },
		{ days = { 95, 60, 80, 90 }, out = 85 },
		{ days = { 40, 60, 80, 90 }, out = 80 }, -- a low start of today
		{ days = { 0, 60, 80, 90, 100 }, out = 85 },
		{ days = { 10, 60, 90 }, out = 60 }, -- today is the third
		{ days = { 400, 60, 0, 0 } }, -- two days are no pace
		{ days = { 0, 0, 0 } },
		{ days = { 5, 5, 5, 5, 200 }, out = 5 }, -- one lucky day is none either
	},
	-- The same from the sales themselves (`sales`: { hours before `now`,
	-- units }; `now` in hours after a midnight, UTC): the days end in the
	-- small hours of the region, so an evening is one day whenever it is
	-- asked, past midnight too. velocity.rs `own_pace_at`, Market.lua
	-- `ns.PaceAt`.
	pace_at = {
		-- Three evenings of 35 and 35, two hours apart: asked late, between
		-- the two hours of the fourth evening, and in the morning.
		{ region = "eu", now = 22, sales = { { 1, 35 }, { 3, 35 }, { 25, 35 }, { 27, 35 }, { 49, 35 }, { 51, 35 } }, out = 70 },
		{ region = "eu", now = 20, sales = { { 23, 35 }, { 25, 35 }, { 47, 35 }, { 49, 35 }, { 71, 35 }, { 73, 35 } }, out = 70 },
		{ region = "eu", now = 9, sales = { { 12, 35 }, { 14, 35 }, { 36, 35 }, { 38, 35 }, { 60, 35 }, { 62, 35 } }, out = 70 },
		-- Two evenings are two days, not three.
		{ region = "eu", now = 20, sales = { { 23, 35 }, { 25, 35 }, { 47, 35 }, { 49, 35 } } },
		-- Past midnight the evening goes on; at the edge a new day starts.
		{ region = "eu", now = 1, sales = { { 0.5, 30 }, { 2, 30 }, { 24, 60 }, { 48, 60 } }, out = 60 },
		{ region = "eu", now = 5, sales = { { 0.5, 30 }, { 2, 30 }, { 24, 60 }, { 48, 60 } }, out = 60 },
		{ region = "us", now = 6, sales = { { 1, 20 }, { 4, 20 }, { 25, 40 }, { 49, 40 } }, out = 40 },
		-- The fifteenth day back is out; one to come is today's.
		{ region = "kr", now = 12, sales = { { 1, 50 }, { 30, 50 }, { 332, 50 } } },
		{ region = "kr", now = 12, sales = { { -1, 50 }, { 30, 50 }, { 322, 50 } }, out = 50 },
	},
	-- The units the player can count on selling in a day, of the `sold` the
	-- house sells: its `share` or its own `pace` when more, never more than
	-- the house sells. velocity.rs `day_room`, Market.lua `ns.DayRoom`.
	day_room = {
		{ sold = 300, share = 0.1, out = 30 },
		{ sold = 300, share = 0.1, pace = 60, out = 60 },
		{ sold = 300, share = 0.1, pace = 12, out = 30 },
		{ sold = 40, share = 0.1, pace = 60, out = 40 },
		{ sold = 0, share = 0.1, pace = 60, out = 0 },
	},
	-- The hours between two moments weighed by the hours' rhythm of sales
	-- (UTC; 24 for a whole day): the share of a day's sales they hold,
	-- times 24. velocity.rs `rhythm_share` × 24, History.lua
	-- `H.RhythmHours`. `from` and `to` in seconds (1797465600 is a midnight,
	-- UTC).
	rhythm_hours = {
		{ from = 1797465600, to = 1797552000, hours = 24 },
		{ from = 1797487200, to = 1797501600, hours = 3.023 },
		{ from = 1797544800, to = 1797546600, hours = 0.6445 },
		{ from = 1797463800, to = 1797471000, hours = 2.3215 }, -- over midnight
		{ from = 1797508800, to = 1797552000, hours = 13.286 },
		{ from = 1797469200, to = 1797469200, hours = 0 },
		{ from = 1797472800, to = 1797469200, hours = 0 },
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
	-- each listing posted at a session of the player and as likely to sell
	-- as real auctions were (1 over 1 + 4 x the root of the units ahead and
	-- the lot over the sales of its hours x the sales a day to the -0.155,
	-- x 1 + ln(above) x those ahead over the same sales, when the price is
	-- `above` times the first real one); the longest within 2 % of the
	-- margin, "not_worth" when none nets anything. duration.rs `pick_duration`,
	-- Guard.lua `G.PickDuration`. p: chance the first listing of 2, 8, 24
	-- hours sells the lot; net: per unit at 2, 8, 24 hours (copper).
	-- One craft valued (crafting.rs `craft_value`, Crafting.lua `C.Worth`):
	-- a unit of the product at the better of what it nets at auction (the
	-- price less the cut rounded down, times the yield rounded, less the
	-- deposits expected to be lost, `lost`; not when the house is known to
	-- sell none, `sold` = 0) and what a merchant pays (`vendor`, times the
	-- yield rounded; a merchant on a tie); each reagent's held units at what
	-- selling one nets (the better of its price after the cut and `sell`,
	-- never above the cheaper buying price), the rest at the cheaper of its
	-- auction price (`ask`) and a merchant's (`buy`). `cut` in basis points.
	-- `make`: what making one of a reagent costs the crafter: counted when it
	-- is 5 % under the cheaper buying price at least, or nobody sells it.
	-- `basis`: "auction", "merchant", "craft" (made) or "held" (every unit
	-- held) per reagent.
	craft = {
		-- The wand: loses at auction, less at a merchant.
		{ ask = 190, sold = 3, cut = 500, lost = 6, vendor = 205, yield = 1, r = { { n = 1, ask = 60, buy = 41 }, { n = 1, ask = 280 } },
			auction = 175, merchant = 205, revenue = 205, outlet = "merchant", cost = 321, profit = -116, basis = { "merchant", "auction" } },
		-- A random yield: the net of a unit times 1.5, rounded (half up).
		{ ask = 899, sold = 400, cut = 500, lost = 26, vendor = 100, yield = 1.5, r = { { n = 2, ask = 220 }, { n = 1, ask = 25, buy = 20 } },
			auction = 1257, merchant = 150, revenue = 1257, outlet = "auction", cost = 460, profit = 797, basis = { "auction", "merchant" } },
		-- Held reagents at what selling them nets (95 of 100; 48 of 50, one held of two).
		{ ask = 500, sold = 10, cut = 500, lost = 0, yield = 1, r = { { n = 3, ask = 100, sell = 20, held = 3 }, { n = 2, ask = 50, held = 1 } },
			auction = 475, revenue = 475, outlet = "auction", cost = 383, profit = 92, basis = { "held", "auction" }, held = { 3, 1 } },
		-- A merchant's good held: what a merchant pays for it.
		{ cut = 500, lost = 0, vendor = 300, yield = 1, r = { { n = 4, buy = 20, sell = 5, held = 9 } },
			merchant = 300, revenue = 300, outlet = "merchant", cost = 20, profit = 280, basis = { "held" }, held = { 4 } },
		-- Known not to sell, and no merchant buys it: worth nothing.
		{ ask = 400, sold = 0, cut = 500, lost = 0, yield = 1, r = { { n = 1, ask = 64 } },
			revenue = 0, outlet = "none", cost = 64, profit = -64, basis = { "auction" } },
		-- No price for the product: the profit is unknown.
		{ cut = 500, lost = 0, yield = 1, r = { { n = 1, ask = 10 } }, cost = 10, basis = { "auction" } },
		-- A reagent with no price: the cost and the profit are unknown.
		{ ask = 300, cut = 500, lost = 5, yield = 1, r = { { n = 1, ask = 10 }, { n = 2 } }, auction = 280, revenue = 280, outlet = "auction", basis = { "auction" } },
		-- Blackwater: a 15 % cut; buying at auction is cheaper than the merchant.
		{ ask = 1000, sold = 50, cut = 1500, lost = 100, vendor = 900, yield = 1, r = { { n = 1, ask = 500, buy = 600 } },
			auction = 750, merchant = 900, revenue = 900, outlet = "merchant", cost = 500, profit = 400, basis = { "auction" } },
		-- A tie goes to the merchant (211 less 10 of cut, less 1 of deposits).
		{ ask = 211, sold = 5, cut = 500, lost = 1, vendor = 200, yield = 1, r = { { n = 1, buy = 150 } },
			auction = 200, merchant = 200, revenue = 200, outlet = "merchant", cost = 150, profit = 50, basis = { "merchant" } },
		-- Held units never count above buying them back (sold at 90 after the cut, bought from a merchant at 60).
		{ ask = 800, sold = 9, cut = 500, lost = 0, yield = 2, r = { { n = 2, ask = 95, buy = 60, held = 2 } },
			auction = 1520, revenue = 1520, outlet = "auction", cost = 120, profit = 1400, basis = { "held" }, held = { 2 } },
		-- A reagent made for less than it costs, two of the five held (at what making one costs, under the 285 they would net): a loss is a gain.
		{ ask = 1500, sold = 12, cut = 500, lost = 25, yield = 1, r = { { n = 5, ask = 300, make = 200, held = 2 }, { n = 1, buy = 40 } },
			auction = 1400, revenue = 1400, outlet = "auction", cost = 1040, profit = 360, basis = { "craft", "merchant" }, held = { 2, 0 } },
		-- Making it saves 5 % exactly: made; a copper less: bought.
		{ ask = 3000, sold = 5, cut = 500, lost = 0, yield = 1, r = { { n = 1, ask = 1000, make = 950 }, { n = 1, ask = 1000, make = 951 } },
			auction = 2850, revenue = 2850, outlet = "auction", cost = 1950, profit = 900, basis = { "craft", "auction" } },
		-- Against a merchant's price too; and one nobody sells is made.
		{ ask = 900, sold = 5, cut = 500, lost = 0, yield = 1, r = { { n = 2, ask = 120, buy = 100, make = 96 }, { n = 1, make = 80 } },
			auction = 855, revenue = 855, outlet = "auction", cost = 280, profit = 575, basis = { "merchant", "craft" } },
		-- What is held whole is not made.
		{ ask = 500, sold = 5, cut = 500, lost = 0, yield = 1, r = { { n = 2, ask = 100, make = 50, held = 2 } },
			auction = 475, revenue = 475, outlet = "auction", cost = 100, profit = 375, basis = { "held" }, held = { 2 } },
	},
	-- The profit a craft is shown with (crafting.rs `shown_profit`, Guard.lua
	-- `G.Shown`): its product halfway between today's price (`ask`) and the
	-- usual one (`usual`) when that is lower; `today`, the profit at today's
	-- price, is kept with `only` when the craft pays at that price alone.
	craft_shown = {
		-- Dearer today than usual: halfway is counted (900 a unit; of the 201
		-- between two prices, 100).
		{ ask = 1000, usual = 800, sold = 10, cut = 500, lost = 10, yield = 2, r = { { n = 1, ask = 500 } }, today = 1390, profit = 1200 },
		{ ask = 1000, usual = 799, sold = 10, cut = 500, yield = 1, r = { { n = 1, ask = 500 } }, today = 450, profit = 355 },
		-- Cheaper today than usual, or no usual price: today's.
		{ ask = 800, usual = 1000, sold = 10, cut = 500, yield = 1, r = { { n = 1, ask = 500 } }, today = 260, profit = 260 },
		{ ask = 800, sold = 10, cut = 500, yield = 1, r = { { n = 1, ask = 500 } }, today = 260, profit = 260 },
		-- It pays halfway though not at the usual price: counted there.
		{ ask = 1000, usual = 500, sold = 10, cut = 500, yield = 1, r = { { n = 1, ask = 600 } }, today = 350, profit = 113 },
		-- It pays at today's price only; and when halfway pays nothing.
		{ ask = 1000, usual = 500, sold = 10, cut = 500, yield = 1, r = { { n = 1, ask = 800 } }, today = 150, profit = 150, only = true },
		{ ask = 1000, usual = 500, sold = 10, cut = 500, yield = 1, r = { { n = 1, ask = 713 } }, today = 237, profit = 237, only = true },
		-- Never less than a merchant pays.
		{ ask = 1000, usual = 300, sold = 10, cut = 500, vendor = 700, yield = 1, r = { { n = 1, ask = 600 } }, today = 350, profit = 100 },
		-- A loss at either price: today's.
		{ ask = 500, usual = 300, sold = 10, cut = 500, yield = 1, r = { { n = 1, ask = 600 } }, today = -125, profit = -125 },
		-- Disenchanted: what the product sells for does not matter.
		{ ask = 500, usual = 300, sold = 10, cut = 500, yield = 1, de = 900, r = { { n = 1, ask = 600 } }, today = 300, profit = 300 },
		-- A reagent with no price: unknown.
		{ ask = 1000, usual = 800, sold = 10, cut = 500, yield = 1, r = { { n = 1 } } },
	},
	-- What disenchanting an item gives, by the game's rules (disenchant.rs
	-- `yields` and `required_skill`, Disenchant.lua `D.Yields` and
	-- `D.Skill`): an item of quality `q` (2 green, 3 blue, 4 epic), `gear`
	-- and item level `ilvl`, the Enchanting skill it needs and its results
	-- { item, chance, least, most }, in order; none for an item that gives
	-- nothing. A case for each band of the rules.
	disenchant_rules = {
		{ q = 2, gear = "armor", ilvl = 15, skill = 1, r = { { 10940, 0.8, 1, 2 }, { 10938, 0.2, 1, 2 } } },
		{ q = 2, gear = "armor", ilvl = 20, skill = 1, r = { { 10940, 0.75, 2, 3 }, { 10939, 0.2, 1, 2 }, { 10978, 0.05, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 25, skill = 25, r = { { 10940, 0.75, 4, 6 }, { 10998, 0.15, 1, 2 }, { 10978, 0.1, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 30, skill = 50, r = { { 11083, 0.75, 1, 2 }, { 11082, 0.2, 1, 2 }, { 11084, 0.05, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 35, skill = 75, r = { { 11083, 0.75, 2, 5 }, { 11134, 0.2, 1, 2 }, { 11138, 0.05, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 40, skill = 100, r = { { 11137, 0.75, 1, 2 }, { 11135, 0.2, 1, 2 }, { 11139, 0.05, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 45, skill = 125, r = { { 11137, 0.75, 2, 5 }, { 11174, 0.2, 1, 2 }, { 11177, 0.05, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 50, skill = 150, r = { { 11176, 0.75, 1, 2 }, { 11175, 0.2, 1, 2 }, { 11178, 0.05, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 55, skill = 175, r = { { 11176, 0.75, 2, 5 }, { 16202, 0.2, 1, 2 }, { 14343, 0.05, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 60, skill = 200, r = { { 16204, 0.75, 1, 2 }, { 16203, 0.2, 1, 2 }, { 14344, 0.05, 1, 1 } } },
		{ q = 2, gear = "armor", ilvl = 70, skill = 225, r = { { 16204, 0.75, 2, 5 }, { 16203, 0.2, 2, 3 }, { 14344, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 1, skill = 1, r = { { 10940, 0.2, 1, 2 }, { 10938, 0.8, 1, 2 } } },
		{ q = 2, gear = "weapon", ilvl = 16, skill = 1, r = { { 10940, 0.2, 2, 3 }, { 10939, 0.75, 1, 2 }, { 10978, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 21, skill = 25, r = { { 10940, 0.15, 4, 6 }, { 10998, 0.75, 1, 2 }, { 10978, 0.1, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 26, skill = 50, r = { { 11083, 0.2, 1, 2 }, { 11082, 0.75, 1, 2 }, { 11084, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 31, skill = 75, r = { { 11083, 0.2, 2, 5 }, { 11134, 0.75, 1, 2 }, { 11138, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 36, skill = 100, r = { { 11137, 0.2, 1, 2 }, { 11135, 0.75, 1, 2 }, { 11139, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 41, skill = 125, r = { { 11137, 0.2, 2, 5 }, { 11174, 0.75, 1, 2 }, { 11177, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 46, skill = 150, r = { { 11176, 0.2, 1, 2 }, { 11175, 0.75, 1, 2 }, { 11178, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 51, skill = 175, r = { { 11176, 0.2, 2, 5 }, { 16202, 0.75, 1, 2 }, { 14343, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 56, skill = 200, r = { { 16204, 0.2, 1, 2 }, { 16203, 0.75, 1, 2 }, { 14344, 0.05, 1, 1 } } },
		{ q = 2, gear = "weapon", ilvl = 70, skill = 225, r = { { 16204, 0.2, 2, 5 }, { 16203, 0.75, 2, 3 }, { 14344, 0.05, 1, 1 } } },
		{ q = 3, gear = "armor", ilvl = 13, skill = 1, r = { { 10978, 1.0, 1, 1 } } },
		{ q = 3, gear = "armor", ilvl = 28, skill = 50, r = { { 11084, 1.0, 1, 1 } } },
		{ q = 3, gear = "armor", ilvl = 33, skill = 75, r = { { 11138, 1.0, 1, 1 } } },
		{ q = 3, gear = "armor", ilvl = 38, skill = 100, r = { { 11139, 1.0, 1, 1 } } },
		{ q = 3, gear = "armor", ilvl = 43, skill = 125, r = { { 11177, 1.0, 1, 1 } } },
		{ q = 3, gear = "armor", ilvl = 48, skill = 150, r = { { 11178, 1.0, 1, 1 } } },
		{ q = 3, gear = "armor", ilvl = 53, skill = 175, r = { { 14343, 1.0, 1, 1 } } },
		{ q = 3, gear = "armor", ilvl = 66, skill = 225, r = { { 14344, 0.995, 1, 1 }, { 20725, 0.005, 1, 1 } } },
		{ q = 4, gear = "armor", ilvl = 23, skill = 25, r = { { 11177, 1.0, 2, 4 } } },
		{ q = 4, gear = "armor", ilvl = 48, skill = 150, r = { { 11178, 1.0, 2, 4 } } },
		{ q = 4, gear = "armor", ilvl = 53, skill = 175, r = { { 14343, 1.0, 2, 4 } } },
		{ q = 4, gear = "armor", ilvl = 58, skill = 200, r = { { 20725, 1.0, 1, 1 } } },
		{ q = 4, gear = "weapon", ilvl = 68, skill = 225, r = { { 20725, 1.0, 1, 2 } } },
		{ q = 4, gear = "weapon", ilvl = 78, skill = 225, r = { { 20725, 0.33, 1, 1 }, { 20725, 0.67, 2, 2 } } },
		{ q = 4, gear = "armor", ilvl = 85, skill = 225, r = { { 20725, 1.0, 1, 2 } } },
		{ q = 4, gear = "armor", ilvl = 78, skill = 225, r = { { 20725, 1.0, 1, 2 } } },
		{ q = 3, gear = "weapon", ilvl = 63, skill = 225, r = { { 14344, 0.995, 1, 1 }, { 20725, 0.005, 1, 1 } } },
		{ q = 1, gear = "armor", ilvl = 33, skill = 75 }, -- white: nothing
		{ q = 0, gear = "weapon", ilvl = 33, skill = 75 }, -- grey: nothing
		{ q = 5, gear = "weapon", ilvl = 75, skill = 225 }, -- legendary: nothing
		{ q = 2, gear = "armor", ilvl = 0, skill = 1 }, -- no level: nothing
	},
	-- An item's three options (disenchant.rs `disenchant_value` and
	-- `purchase`, Disenchant.lua `D.Value` and `D.Purchase`): the item at
	-- auction and from a merchant as a craft's product (`ask`, `sold`,
	-- `cut` in basis points, `lost`, `vendor`; a yield of one), and
	-- disenchanting it at Σ chance × quantity × unit value of its results
	-- `r` ({ p, min, max, ask, vendor }), each unit at the better of its
	-- price after the cut (rounded down) and a merchant's, the sum rounded
	-- once (`de`, `units`). `best`: "disenchant", "merchant", "auction",
	-- "tie" when two are worth the most, "unknown" when a result has no
	-- price or the item none at a house that may sell it. Bought at
	-- `price`: `profit` and `roi`. A result that is an essence (`i`, its
	-- item) is worth the better of selling it as it is and converted, from
	-- the other essence of its tier's prices (`oa`, `ov`), as in
	-- `essence_value`.
	disenchant = {
		-- A green helm of 33: 94s disenchanted, 82s 78c at auction, 86s from a merchant.
		{ ask = 9000, sold = 10, cut = 500, lost = 272, vendor = 8600, r = { { p = 0.75, min = 2, max = 5, ask = 2105 }, { p = 0.20, min = 1, max = 2, ask = 11052 }, { p = 0.05, min = 1, max = 1, ask = 21052 } },
			de = 9400, auction = 8278, merchant = 8600, best = "disenchant", units = { 2000, 10500, 20000 }, price = 11800, profit = -2400, roi = -0.203389830508 },
		-- The same at 1g 9s 17c: 1g 1s at auction.
		{ ask = 10917, sold = 10, cut = 500, lost = 272, vendor = 8600, r = { { p = 0.75, min = 2, max = 5, ask = 2105 }, { p = 0.20, min = 1, max = 2, ask = 11052 }, { p = 0.05, min = 1, max = 1, ask = 21052 } },
			de = 9400, auction = 10100, merchant = 8600, best = "auction", units = { 2000, 10500, 20000 }, price = 8000, profit = 1400, roi = 0.175 },
		-- A merchant pays more than either.
		{ ask = 10917, sold = 10, cut = 500, lost = 272, vendor = 12000, r = { { p = 0.75, min = 2, max = 5, ask = 2105 }, { p = 0.20, min = 1, max = 2, ask = 11052 }, { p = 0.05, min = 1, max = 1, ask = 21052 } },
			de = 9400, auction = 10100, merchant = 12000, best = "merchant", units = { 2000, 10500, 20000 } },
		-- A result without a price: the value, the best and the purchase are unknown.
		{ ask = 9000, sold = 10, cut = 500, lost = 272, vendor = 8600, r = { { p = 0.75, min = 2, max = 5, ask = 2105 }, { p = 0.20, min = 1, max = 2 }, { p = 0.05, min = 1, max = 1, ask = 21052 } },
			auction = 8278, merchant = 8600, best = "unknown", units = { 2000, nil, 20000 }, price = 5000 },
		-- No price for the item at a house that may sell it: unknown.
		{ sold = 2, cut = 500, vendor = 900, r = { { p = 1.0, min = 1, max = 1, ask = 1500 } }, de = 1425, merchant = 900, best = "unknown", units = { 1425 } },
		-- Known not to sell there: the merchant and the disenchant compete.
		{ sold = 0, cut = 500, vendor = 900, r = { { p = 1.0, min = 1, max = 1, ask = 1500 } }, de = 1425, merchant = 900, best = "disenchant", units = { 1425 } },
		-- 9s 50c disenchanted, 9s 50c at auction: a tie, no pick.
		{ ask = 1000, sold = 3, cut = 500, lost = 0, vendor = 200, r = { { p = 1.0, min = 1, max = 1, ask = 1000 } }, de = 950, auction = 950, merchant = 200, best = "tie", units = { 950 } },
		-- The merchant and the auction alike, above the disenchant: a tie too.
		{ ask = 500, sold = 5, cut = 500, lost = 0, vendor = 475, r = { { p = 1.0, min = 1, max = 1, ask = 400 } }, de = 380, auction = 475, merchant = 475, best = "tie", units = { 380 } },
		-- A result a merchant pays more for than the house nets (97 against 95).
		{ ask = 300, sold = 8, cut = 500, lost = 4, vendor = 120, r = { { p = 0.20, min = 1, max = 2, ask = 100, vendor = 97 }, { p = 0.80, min = 1, max = 2, ask = 40, vendor = 3 } },
			de = 75, auction = 281, merchant = 120, best = "auction", units = { 97, 38 }, price = 199, profit = -124, roi = -0.623115577889 },
		-- Blackwater (a 15 % cut): a blue item, its shard and the rare crystal.
		{ ask = 25000, sold = 4, cut = 1500, lost = 900, vendor = 6000, r = { { p = 0.995, min = 1, max = 1, ask = 30000 }, { p = 0.005, min = 1, max = 1, ask = 600000 } },
			de = 27923, auction = 20350, merchant = 6000, best = "disenchant", units = { 25500, 510000 }, price = 24000, profit = 3923, roi = 0.163458333333 },
		-- An epic weapon of 76-80: one crystal or, more often, two.
		{ ask = 900000, sold = 1, cut = 500, lost = 3000, vendor = 40000, r = { { p = 0.33, min = 1, max = 1, ask = 450000 }, { p = 0.67, min = 2, max = 2, ask = 450000 } },
			de = 713925, auction = 852000, merchant = 40000, best = "auction", units = { 427500, 427500 }, price = 700000, profit = 13925, roi = 0.019892857143 },
		-- A green weapon of 15: each Lesser Magic Essence (10s, 9s 50c net)
		-- counts a third of a Greater (45s, 42s 75c net): 14s 25c.
		{ ask = 500, sold = 5, cut = 500, lost = 0, vendor = 100, r = { { p = 0.2, min = 1, max = 2, ask = 100 }, { i = 10938, p = 0.8, min = 1, max = 2, ask = 1000, oa = 4500 } },
			de = 1739, auction = 475, merchant = 100, best = "disenchant", units = { 95, 1425 }, price = 1500, profit = 239, roi = 0.159333333333 },
		-- The same without a price for the Greater: the Lesser as it is.
		{ ask = 500, sold = 5, cut = 500, lost = 0, vendor = 100, r = { { p = 0.2, min = 1, max = 2, ask = 100 }, { i = 10938, p = 0.8, min = 1, max = 2, ask = 1000 } },
			de = 1169, auction = 475, merchant = 100, best = "disenchant", units = { 95, 950 } },
		-- A Greater Magic Essence (30s) counts three Lesser (11s each, 10s 45c net).
		{ ask = 3000, sold = 2, cut = 500, lost = 0, r = { { i = 10939, p = 1.0, min = 1, max = 1, ask = 3000, oa = 1100 } },
			de = 3135, auction = 2850, best = "disenchant", units = { 3135 } },
		-- No price for the Lesser itself: unknown, whatever the Greater fetches.
		{ ask = 500, sold = 5, cut = 500, lost = 0, r = { { i = 10938, p = 1.0, min = 1, max = 1, oa = 4500 } }, auction = 475, best = "unknown", units = {} },
	},
	-- Converting essences before selling them (disenchant.rs `conversion`,
	-- Disenchant.lua `D.Conversion`): a lesser and a greater essence each
	-- at the better of its price after the cut and a merchant's (`la`,
	-- `lv`; `ga`, `gv`); "split" when three lesser are worth more than one
	-- greater, "join" when one greater is worth more than three lesser,
	-- and by how much (`gain`); nothing when they are worth the same or a
	-- price is missing.
	essence = {
		{ cut = 500, la = 11052, ga = 30000, way = "split", gain = 3000 },
		{ cut = 500, la = 11052, ga = 40000, way = "join", gain = 6500 },
		{ cut = 500, la = 11052, ga = 33157 }, -- 3 × 1g 5s = 3g 15s either way
		{ cut = 500, ga = 30000 }, -- no price for the lesser
		{ cut = 1500, la = 1000, ga = 2800, way = "split", gain = 170 },
		{ cut = 500, la = 10, lv = 30, ga = 80, way = "split", gain = 14 }, -- a merchant pays 30c for a lesser
	},
	-- What a unit of an essence is worth counting what converting it
	-- before selling fetches (disenchant.rs `essence_value`, Disenchant.lua
	-- `D.EssenceValue`), from its own prices (`a`, `v`) and the other
	-- essence of its tier's (`oa`, `ov`), each at the better of its price
	-- after the cut and a merchant's: a lesser (`greater` false) the better
	-- of its own and a third of a greater's (rounded down), a greater the
	-- better of its own and three lesser's; its own without the other's,
	-- nothing without its own.
	essence_value = {
		{ cut = 500, greater = false, a = 1000, oa = 4500, value = 1425 },
		{ cut = 500, greater = false, a = 1000, oa = 2700, value = 950 },
		{ cut = 500, greater = true, a = 3000, oa = 1100, value = 3135 },
		{ cut = 500, greater = true, a = 3000, oa = 900, value = 2850 },
		{ cut = 500, greater = false, oa = 4500 }, -- no price of its own
		{ cut = 500, greater = false, a = 1000, value = 950 }, -- the other's missing
		{ cut = 1500, greater = false, a = 1000, oa = 4000, value = 1133 }, -- Blackwater
		{ cut = 500, greater = false, a = 10, v = 30, oa = 60, value = 30 }, -- a merchant pays more
		{ cut = 500, greater = false, a = 100, oa = 310, value = 98 }, -- a third rounded down
	},
	-- Buying `n` units of an essence (`greater`: the greater one) by way of
	-- the other essence of its tier (disenchant.rs `essence_buy`,
	-- Disenchant.lua `D.EssenceBuy`): n greater from 3n lesser combined, n
	-- lesser from ⌈n/3⌉ greater split (`units`), the lesser left over
	-- (`extra`) counted at what one nets sold (`spare`), never above what it
	-- cost (the gold over three per greater, rounded down); the purchase
	-- (`other`, its gold) counts for `worth` = the gold less the ones left
	-- over. It is offered when that is less than buying the n as they are
	-- (`own`; nil: fewer on sale), never when the other one is not on sale
	-- in that quantity (`other` nil).
	essence_buy = {
		{ n = 6, greater = false, own = 90000, other = 72000, spare = 14250, units = 2, extra = 0, worth = 72000 },
		{ n = 5, greater = false, own = 75000, other = 72000, spare = 14250, units = 2, extra = 1, worth = 60000 },
		{ n = 5, greater = false, own = 75000, other = 72000, spare = 9000, units = 2, extra = 1, worth = 63000 },
		{ n = 1, greater = false, own = 15000, other = 36000, spare = 14250, units = 1, extra = 2, worth = 12000 },
		{ n = 1, greater = false, own = 15000, other = 36000 }, -- what is left over has no price: dearer
		{ n = 6, greater = false, own = 72000, other = 72000, spare = 14250 }, -- as dear: as they are
		{ n = 3, greater = true, own = 120000, other = 108000, spare = 12000, units = 9, extra = 0, worth = 108000 },
		{ n = 3, greater = true, other = 108000, units = 9, extra = 0, worth = 108000 }, -- fewer on sale as they are
		{ n = 3, greater = true, own = 120000 }, -- the other one not on sale
		{ n = 4, greater = false, other = 40000, units = 2, extra = 2, worth = 40000 },
		{ n = 0, greater = false, own = 1, other = 1 },
	},
	-- Essences held given converted to a need of `n` (`greater`: of the
	-- greater one; disenchant.rs `essence_held`, Disenchant.lua
	-- `D.EssenceHeld`): `held` spare units of the other one, three lesser a
	-- greater, a greater three lesser: `units` converted, what they `made`
	-- and how many of those the need `covers`. None when they net clearly
	-- more sold (`sells` each, over a tenth more) than the units they
	-- replace cost (`costs` each) with a lesser left over (`left` each),
	-- unless the need would be bought by way of them (`buys`): the ones
	-- held are used before another is bought.
	essence_held = {
		{ n = 6, greater = false, held = 5, sells = 34200, costs = 15000, left = 14250, units = 2, made = 6, covers = 6 },
		{ n = 6, greater = false, held = 1, sells = 34200, costs = 15000, left = 14250, units = 1, made = 3, covers = 3 },
		{ n = 4, greater = false, held = 2, sells = 34200, costs = 15000, left = 14250, units = 2, made = 6, covers = 4 },
		{ n = 2, greater = true, held = 10, sells = 9000, costs = 36000, units = 6, made = 2, covers = 2 },
		{ n = 4, greater = true, held = 8, sells = 9000, costs = 36000, units = 6, made = 2, covers = 2 },
		{ n = 1, greater = true, held = 2, sells = 9000, costs = 36000 }, -- fewer than three
		{ n = 6, greater = false, held = 0, sells = 34200, costs = 15000 },
		{ n = 3, greater = false, held = 1, sells = 49500, costs = 15000, units = 1, made = 3, covers = 3 }, -- a tenth more, not over it
		{ n = 3, greater = false, held = 1, sells = 49501, costs = 15000 }, -- worth more sold
		{ n = 1, greater = false, held = 1, sells = 34200, costs = 15000, left = 14250, units = 1, made = 3, covers = 1 },
		{ n = 1, greater = false, held = 1, sells = 34200, costs = 15000 }, -- the two left over fetch nothing
		{ n = 3, greater = false, held = 1, costs = 15000, units = 1, made = 3, covers = 3 }, -- what they net is not known
		{ n = 61, greater = false, held = 21, sells = 1140, costs = 90, left = 855, units = 21, made = 63, covers = 61, buys = true }, -- bought to be split: split
		{ n = 61, greater = false, held = 21, sells = 1140, costs = 90, left = 0 },
	},
	-- What a unit comes to bought by way of the other essence (disenchant.rs
	-- `essence_each`, Disenchant.lua `D.EssenceEach`), as the shopping
	-- lines say it: `way` "split" (`n` greater bought, three lesser each)
	-- or "join" (`n` lesser bought, one greater a three), `cost` their gold,
	-- `wanted` the units needed and `direct` what those cost as they are
	-- (nil: fewer on sale). `each`: the gold over the units it gives,
	-- `own`: `direct` over the units wanted, each rounded up.
	essence_each = {
		{ way = "split", n = 2, cost = 72000, wanted = 6, direct = 90000, each = 12000, own = 15000 },
		{ way = "join", n = 9, cost = 96001, wanted = 3, each = 32001 }, -- fewer on sale as they are; rounded up
		{ way = "split", n = 1, cost = 36001, wanted = 1, direct = 15000, each = 12001, own = 15000 }, -- one wanted, three made
		{ way = "join", n = 6, cost = 6000, wanted = 2, direct = 72001, each = 3000, own = 36001 },
		{ way = "split", n = 3, cost = 100, wanted = 7, direct = 0, each = 12, own = 0 },
		{ way = "join", n = 2, cost = 500, wanted = 0, direct = 7, each = 500, own = 7 }, -- under three: at least one made
	},
	-- Buying from a merchant to sell at auction (merchant.rs `resale_unit`,
	-- the addon's merchant labels): a purchase of `stack` units at `price`
	-- costs `buy_unit` = ⌈price / stack⌉ a unit; a unit sold at `sell_unit`
	-- (the bargains' resale price) nets `net_unit` = the price less the cut
	-- (`cut_bps`, rounded down as `net_of_cut`) less the deposits expected
	-- to be lost on it (`deposit_loss`, a unit); `profit_unit` = net − buy.
	resale = {
		{ price = 1000, stack = 3, sell_unit = 900, cut_bps = 500, deposit_loss = 12, expect = { buy_unit = 334, net_unit = 843, profit_unit = 509 } }, -- 333.3 rounds up
		{ price = 500, stack = 1, sell_unit = 520, cut_bps = 500, deposit_loss = 10, expect = { buy_unit = 500, net_unit = 484, profit_unit = -16 } }, -- a loss
		{ price = 2000, stack = 5, sell_unit = 999, cut_bps = 500, deposit_loss = 0, expect = { buy_unit = 400, net_unit = 950, profit_unit = 550 } }, -- a cut of 49.95 is 49
		{ price = 7, stack = 20, sell_unit = 1234, cut_bps = 1500, deposit_loss = 3, expect = { buy_unit = 1, net_unit = 1046, profit_unit = 1045 } }, -- Blackwater; 0.35 is 1
		{ price = 1200, stack = 4, sell_unit = 330, cut_bps = 500, deposit_loss = 1, expect = { buy_unit = 300, net_unit = 313, profit_unit = 13 } },
		{ price = 1001, stack = 20, sell_unit = 60, cut_bps = 500, deposit_loss = 0, expect = { buy_unit = 51, net_unit = 57, profit_unit = 6 } },
		{ price = 100, stack = 1, sell_unit = 110, cut_bps = 500, deposit_loss = 20, expect = { buy_unit = 100, net_unit = 85, profit_unit = -15 } }, -- the deposits eat the margin
	},
	-- Minutes an action takes once there and the way to a place, measured by
	-- hand in game (today.rs `ACTION_MINUTES`, Home.lua `H.ACTION` and
	-- `H.TRAVEL`), and the chance of selling counted when nothing says it
	-- (`UNKNOWN_SALE`, `H.UNKNOWN_SALE`) with the days a sale is looked at
	-- (`SALE_HORIZON_DAYS`, `H.HORIZON`): the next move and the addon's
	-- ranking weigh lines alike.
	action_minutes = {
		buy = 1.5, buyEach = 0.25, post = 1, merchantBuy = 1, merchantSell = 0.5,
		craft = 0.5, craftEach = 0.05, disenchantEach = 0.05, far = 6, house = 8,
		unknown_sale = 0.5, horizon = 2,
	},
	-- The chance that the units posted all sell within two days
	-- (liquidity.rs `sale_chance`, Home.lua `H.SaleChance`): `sold` a day,
	-- `ahead` the units a buyer takes first, `held` at a price held over a
	-- dump, `seen` the units seen going behind a figure that is an estimate.
	-- `bargain`: the most counted for what is bought at auction to sell
	-- again. `sure` and `likely`: from where the addon says «very likely» (or more)
	-- and «likely» (over it).
	sale_chance = {
		reach = 0.4, reach_held = 0.15, spread = 2.5, unseen = 5, bargain = 0.75, sure = 0.8, likely = 0.5,
		{ sold = 10, units = 1, p = 0.79723 },
		{ sold = 100, units = 5, p = 0.86629 },
		{ sold = 1, units = 1, p = 0.46444 },
		{ sold = 0.1, units = 1, p = 0.15618 },
		{ sold = 100, units = 5, ahead = 195, p = 0.35699 },
		{ sold = 100, units = 5, ahead = -5, p = 0.86629 },
		{ sold = 100, units = 20, ahead = 300, held = true, p = 0.17186 },
		{ sold = 5000, units = 10, held = true, p = 0.97748 },
		{ sold = 20, units = 2, seen = 0, p = 0.64505 },
		{ sold = 20, units = 2, seen = 40, p = 0.78639 },
		{ sold = 0, units = 3, p = 0.00000 },
	},
	-- The units a buyer takes before ours at `price` (pricing.rs
	-- `PriceBook::front`, Guard.lua `G.Front`): `total` on sale, the cheapest
	-- `levels` known (`flat`: the source tells no levels).
	front = {
		{ price = 99, total = 30, levels = { { 100, 5 }, { 101, 3 } }, expect = 0 },
		{ price = 100, total = 30, levels = { { 100, 5 }, { 101, 3 } }, expect = 2.5 },
		{ price = 101, total = 30, levels = { { 100, 5 }, { 101, 3 } }, expect = 6.5 },
		{ price = 150, total = 30, levels = { { 100, 5 }, { 101, 3 } }, expect = 19 }, -- half of the 22 not told
		{ price = 150, total = 8, levels = { { 100, 5 }, { 101, 3 } }, expect = 8 },
		{ price = 150, total = 30, levels = { { 100, 1 } }, flat = true, expect = 15.5 }, -- the lowest price alone is known: one unit's
		{ price = 100, total = 30, levels = { { 100, 1 } }, flat = true, expect = 0.5 },
		{ price = 99, total = 30, levels = { { 100, 1 } }, flat = true, expect = 0 },
	},
	-- The units a merchant resale may add behind those already on sale at
	-- or under its price (merchant.rs `within_wait`, Resale.lua
	-- `R.WithinWait`): three days of sales less what stands ahead.
	resale_wait = {
		{ sold = 10, ahead = 20, expect = 10 },
		{ sold = 10, ahead = 40, expect = 0 },
		{ sold = 0, ahead = 0, expect = 0 },
		{ sold = 2.5, ahead = 1, expect = 6 },
		{ sold = 1000, ahead = 0, expect = 3000 },
	},
	-- One trip to a merchant (merchant.rs `trip_units`, Resale.lua
	-- `R.TripUnits`): a resale line never asks for more than one bag of 16
	-- slots carries at the item's stack size (`stack`; 20 when unknown).
	resale_trip = {
		{ stack = 20, expect = 320 },
		{ expect = 320 }, -- the client has not said
		{ stack = 0, expect = 320 },
		{ stack = 1, expect = 16 },
		{ stack = 1000, expect = 16000 },
	},
	-- The price a merchant good is counted on to fetch at auction
	-- (merchant.rs `resale_ceiling`, Resale.lua `R.Ceiling`): the bargains'
	-- price (`sell`), never above 10 times the merchant's price a unit
	-- (`buy_unit`).
	resale_markup = {
		{ sell = 900, buy_unit = 20, expect = 200 },
		{ sell = 150, buy_unit = 20, expect = 150 },
		{ sell = 200, buy_unit = 20, expect = 200 },
		{ sell = 20000, buy_unit = 5, expect = 50 },
		{ sell = 50, buy_unit = 0, expect = 10 }, -- a price of nothing counts as 1c
	},
	-- Buying gear at auction to disenchant it (disenchant.rs
	-- `deal_ceiling` and `results_cap`). `ceiling`: the highest price that
	-- still leaves the bargains' least profit a unit (`min_profit`) and
	-- their discount (`min_discount`) below the expected value (`expected`,
	-- net): min(expected − min_profit, ⌊expected × (1 − min_discount)⌋);
	-- nil when that is under 1 copper or the value is unknown. `cap`: the
	-- items whose results the player's share of their sales sells in a day,
	-- as the bargains' units: each result (`r`, by `item`; the same item
	-- twice adds up) comes out at Σ p × (min + max) / 2 units an item and
	-- sells max(1, ⌊sold × share⌋) units; the items are the least over the
	-- results of ⌊that / units an item + 1e-9⌋; nil when a result's sales
	-- a day are unknown or none.
	de_deal = {
		ceiling = {
			{ expected = 9400, min_profit = 1, min_discount = 0.2, expect = { max_unit = 7520 } },
			{ expected = 1000, min_profit = 300, min_discount = 0.2, expect = { max_unit = 700 } }, -- the least profit binds
			{ expected = 3, min_profit = 1, min_discount = 0.2, expect = { max_unit = 2 } },
			{ expected = 1, min_profit = 1, min_discount = 0.2, expect = {} }, -- nothing to pay
			{ min_profit = 1, min_discount = 0.2, expect = {} }, -- a result without a price
			{ expected = 27923, min_profit = 1, min_discount = 0, expect = { max_unit = 27922 } },
			{ expected = 12345, min_profit = 1, min_discount = 0.25, expect = { max_unit = 9258 } },
			{ expected = -5, min_profit = 1, min_discount = 0.2, expect = {} },
		},
		cap = {
			-- A green helm of 33: the dust binds (30 a day of 120, 2.625 an item).
			{ share = 0.25, r = { { item = 11083, p = 0.75, min = 2, max = 5, sold = 120 }, { item = 11134, p = 0.2, min = 1, max = 2, sold = 30 }, { item = 11138, p = 0.05, min = 1, max = 1, sold = 4 } }, expect = { units = 11 } },
			-- The same, the essence's sales unknown: not listed.
			{ share = 0.25, r = { { item = 11083, p = 0.75, min = 2, max = 5, sold = 120 }, { item = 11134, p = 0.2, min = 1, max = 2 }, { item = 11138, p = 0.05, min = 1, max = 1, sold = 4 } }, expect = {} },
			{ share = 0.25, r = { { item = 11138, p = 1, min = 1, max = 1, sold = 10 } }, expect = { units = 2 } },
			-- An epic weapon of 78: 1.67 crystals an item, one sold a day: none.
			{ share = 0.25, r = { { item = 20725, p = 0.33, min = 1, max = 1, sold = 6 }, { item = 20725, p = 0.67, min = 2, max = 2, sold = 6 } }, expect = { units = 0 } },
			{ share = 0.25, r = { { item = 11138, p = 1, min = 1, max = 1, sold = 0 } }, expect = {} }, -- known not to sell
			{ share = 0.25, r = { { item = 11138, p = 1, min = 1, max = 1, sold = 2 } }, expect = { units = 1 } }, -- at least one, as a bargain
			-- A green weapon of 20: the essence binds; a shard sold once a day allows 20.
			{ share = 0.25, r = { { item = 10940, p = 0.2, min = 2, max = 3, sold = 200 }, { item = 10939, p = 0.75, min = 1, max = 2, sold = 40 }, { item = 10978, p = 0.05, min = 1, max = 1, sold = 1 } }, expect = { units = 8 } },
		},
		-- Deals that make the same dust share its sales (disenchant.rs
		-- `share_results`, Disenchant.lua `D.ShareResults`), best first,
		-- less the units the plan's crafts to disenchant already make
		-- (`used`). `r.units`: all the units of that result the deal gives.
		-- The cost of the pieces kept is pro rata (rounded up).
		share = {
			-- 40 dust a day at 25 %: 10 units; the second deal gets 2 of them.
			{ share = 0.25, deals = { { n = 4, cost = 2400, expected = 1000, r = { { item = 10940, units = 8, sold = 40 } } }, { n = 4, cost = 2400, expected = 1000, r = { { item = 10940, units = 8, sold = 40 } } } }, expect = { n = { 4, 1 }, cost = { 2400, 600 } } },
			-- Crafts already make 9 of the 10: the first deal keeps none, the second neither.
			{ share = 0.25, used = { { item = 10940, units = 9 } }, deals = { { n = 4, cost = 2400, expected = 1000, r = { { item = 10940, units = 8, sold = 40 } } }, { n = 4, cost = 2400, expected = 1000, r = { { item = 10940, units = 8, sold = 40 } } } }, expect = { n = {}, cost = {} } },
			-- Two results: the essence binds (10 a day: 2 units; 0.5 an item).
			{ share = 0.25, deals = { { n = 6, cost = 3000, expected = 900, r = { { item = 10940, units = 12, sold = 400 }, { item = 10938, units = 3, sold = 10 } } } }, expect = { n = { 4 }, cost = { 2000 } } },
			-- Different dusts do not touch each other.
			{ share = 0.25, deals = { { n = 3, cost = 300, expected = 200, r = { { item = 10940, units = 3, sold = 12 } } }, { n = 3, cost = 300, expected = 200, r = { { item = 11083, units = 3, sold = 12 } } } }, expect = { n = { 3, 3 }, cost = { 300, 300 } } },
			-- A cut that leaves no profit drops the deal.
			{ share = 0.25, deals = { { n = 2, cost = 1900, expected = 1000, r = { { item = 10940, units = 4, sold = 40 } } }, { n = 4, cost = 3999, expected = 1000, r = { { item = 10940, units = 8, sold = 40 } } } }, expect = { n = { 2 }, cost = { 1900 } } },
			-- Cut to 3, the second keeps a profit: 3000 less 2850.
			{ share = 0.25, deals = { { n = 2, cost = 1900, expected = 1000, r = { { item = 10940, units = 4, sold = 40 } } }, { n = 4, cost = 3800, expected = 1000, r = { { item = 10940, units = 8, sold = 40 } } } }, expect = { n = { 2, 3 }, cost = { 1900, 2850 } } },
		},
	},
	-- The units still worth buying of an item to sell (trading.rs
	-- `share_left`, History.lua `H.ShareLeft`): the player's share of a
	-- day's sales (`cap`, at least one), less what it already has to sell.
	share_left = {
		{ cap = 10, waiting = 0, n = 10 },
		{ cap = 10, waiting = 4, n = 6 },
		{ cap = 10, waiting = 10, n = 0 },
		{ cap = 10, waiting = 3000, n = 0 },
		{ cap = 0, waiting = 0, n = 1 }, -- a slow seller: one at least
		{ cap = 0, waiting = 1, n = 0 },
	},
	-- A bargain (trading.rs `bargain_ceiling` and `bargain_worth`,
	-- History.lua `H.Ceiling` and `H.Worth`; the merchant resales to a
	-- vendor keep it too). The most worth paying for a unit: the lower of
	-- the discount's `threshold` and what still nets `share` of the price,
	-- ⌊net ⁄ (1 + share) + 1e-9⌋ (`net`: what a unit brings once sold, after
	-- the cut and the deposits expected to be lost); nil under 1c. A line is
	-- offered when its net `profit` is positive, at least `share` of its
	-- capital (`cost`) and at least ⌈500 × share⌉ (1s at 20 %).
	bargain = {
		ceiling = {
			{ net = 931, threshold = 800, share = 0.2, max = 775 }, -- the share binds (a faction house's 5 % cut)
			{ net = 833, threshold = 800, share = 0.2, max = 694 }, -- Blackwater's 15 % cut
			{ net = 1200, threshold = 800, share = 0.2, max = 800 }, -- the discount binds
			{ net = 208, threshold = 207, share = 0.2, max = 173 }, -- a merchant paying 2s 8c
			{ net = 1200, threshold = 2000, share = 0.2, max = 1000 }, -- exactly
			{ net = 1, threshold = 800, share = 0.2 }, -- nothing worth paying
			{ net = -40, threshold = 800, share = 0.2 },
			{ net = 931, threshold = 800, share = 0, max = 800 },
		},
		worth = {
			{ profit = 75, cost = 15525, share = 0.2, ok = false }, -- 75 units for 1g 55s earning 75c
			{ profit = 2000, cost = 10000, share = 0.2, ok = true },
			{ profit = 1999, cost = 10000, share = 0.2, ok = false },
			{ profit = 100, cost = 400, share = 0.2, ok = true }, -- the least a line earns: 1s
			{ profit = 99, cost = 400, share = 0.2, ok = false },
			{ profit = 43, cost = 50, share = 0.2, ok = false }, -- 86 %, but crumbs
			{ profit = 1, cost = 1, share = 0, ok = true },
			{ profit = 0, cost = 1, share = 0, ok = false },
			{ profit = 150, cost = 500, share = 0.25, ok = true }, -- the least: 1s 25c
		},
	},
	-- Crafting to disenchant (crafting.rs `craft_value_with` and
	-- disenchant.rs `expected_with_observed`; Crafting.lua `C.Worth` with
	-- `de`, Disenchant.lua `D.ObservedValue` and `D.Counted`). `outlet`: a
	-- craft valued as in `craft` with a third outlet, `de` what one unit
	-- gives disenchanted (net, on average): the output disenchanted is
	-- worth that times the yield (rounded, half up), and it is the outlet
	-- only when it gives strictly more than selling (a tie sells) and the
	-- sale is known (an auction price, or a house known to sell none); the
	-- revenue and the profit count that one outlet alone. `observed`: the
	-- player's own disenchants of a band (`n` of them, `r` the units of
	-- each result in all, each result at the better of its price after the
	-- cut and a merchant's): their average Σ units ⁄ n × value, rounded
	-- once (`own`; nil when a result has no price), counts with the
	-- `estimate` (`value`, and `observed` = n when it is in it).
	craft_de = {
		outlet = {
			-- Green bracers: disenchanted they give more than sold.
			{ ask = 500, sold = 4, cut = 500, lost = 10, vendor = 120, yield = 1, de = 700, r = { { n = 2, ask = 150 } },
				auction = 465, merchant = 120, disenchant = 700, revenue = 700, outlet = "disenchant", cost = 300, profit = 400 },
			{ ask = 1000, sold = 5, cut = 500, lost = 0, vendor = 100, yield = 1, de = 800, r = { { n = 1, ask = 300 } },
				auction = 950, merchant = 100, disenchant = 800, revenue = 950, outlet = "auction", cost = 300, profit = 650 },
			-- A tie sells (842 less 42 of cut, 800 disenchanted).
			{ ask = 842, sold = 2, cut = 500, lost = 0, yield = 1, de = 800, r = { { n = 1, buy = 100 } },
				auction = 800, disenchant = 800, revenue = 800, outlet = "auction", cost = 100, profit = 700 },
			-- No price at a house that may sell it: the sale is not known, the merchant counts.
			{ cut = 500, lost = 0, vendor = 50, yield = 1, de = 600, r = { { n = 1, ask = 200 } },
				merchant = 50, disenchant = 600, revenue = 50, outlet = "merchant", cost = 200, profit = -150 },
			-- Known not to sell and no merchant buys it: disenchanted it is worth something.
			{ ask = 400, sold = 0, cut = 500, lost = 0, yield = 1, de = 300, r = { { n = 1, ask = 100 } },
				disenchant = 300, revenue = 300, outlet = "disenchant", cost = 100, profit = 200 },
			-- A random yield: 333 × 1.5 = 499.5, rounded half up.
			{ ask = 300, sold = 10, cut = 500, lost = 0, yield = 1.5, de = 333, r = { { n = 3, ask = 50 } },
				auction = 428, disenchant = 500, revenue = 500, outlet = "disenchant", cost = 150, profit = 350 },
			-- Nobody can disenchant it: the craft as ever (Blackwater's cut).
			{ ask = 600, sold = 2, cut = 1500, lost = 30, vendor = 90, yield = 1, r = { { n = 1, ask = 200 } },
				auction = 480, merchant = 90, revenue = 480, outlet = "auction", cost = 200, profit = 280 },
			-- A reagent without a price: the outlet is known, the profit is not.
			{ ask = 500, sold = 3, cut = 500, lost = 0, yield = 1, de = 900, r = { { n = 1 } },
				auction = 475, disenchant = 900, revenue = 900, outlet = "disenchant" },
			-- Blackwater: the auction still nets more; the reagents held count what selling them nets.
			{ ask = 2000, sold = 1, cut = 1500, lost = 200, vendor = 400, yield = 1, de = 1450, r = { { n = 2, ask = 300, sell = 40, held = 2 } },
				auction = 1500, merchant = 400, disenchant = 1450, revenue = 1500, outlet = "auction", cost = 510, profit = 990 },
			-- Nothing to gain disenchanting it: no outlet.
			{ ask = 100, sold = 1, cut = 500, lost = 0, yield = 1, de = 0, r = { { n = 1, ask = 50 } },
				auction = 95, revenue = 95, outlet = "auction", cost = 50, profit = 45 },
		},
		-- The rules' estimate counts as 60 disenchants, the player's own are
		-- added from the first. `q`, `gear` and `ilvl`: the band, whose rules
		-- his results may contradict (`dropped`).
		observed = {
			-- Strange Dust at 1s (95c net), a Lesser Astral at 4s (3s 80c).
			{ n = 20, cut = 500, estimate = 499, q = 2, gear = "armor", ilvl = 25, r = { { item = 10940, units = 60, ask = 100 }, { item = 10998, units = 6, ask = 400 } }, own = 399, value = 474, observed = 20 },
			{ n = 1, cut = 500, estimate = 499, q = 2, gear = "armor", ilvl = 25, r = { { item = 10940, units = 4, ask = 100 } }, own = 380, value = 497, observed = 1 }, -- the first counts
			{ n = 25, cut = 500, estimate = 499, q = 2, gear = "armor", ilvl = 25, r = { { item = 10940, units = 75, ask = 100 }, { item = 10978, units = 2 } }, value = 499 }, -- a shard without a price
			{ n = 34, cut = 500, estimate = 310, r = { { item = 10940, units = 102, ask = 100, vendor = 97 } }, own = 291, value = 303, observed = 34 }, -- a merchant pays more
			{ n = 0, cut = 500, r = {} }, -- nothing recorded, no estimate
			{ n = 40, cut = 1500, estimate = 900, q = 3, gear = "armor", ilvl = 35, r = { { item = 11138, units = 40, ask = 1000 } }, own = 850, value = 880, observed = 40 }, -- Blackwater
			{ n = 60, cut = 500, estimate = 11, r = { { item = 10940, units = 3, ask = 200 } }, own = 10, value = 11, observed = 60 }, -- 10.5 rounds up
			-- Two thousand by the rules: nothing contradicts them.
			{ n = 2000, cut = 500, estimate = 499, q = 2, gear = "armor", ilvl = 25, r = { { item = 10940, units = 7500, ask = 100 }, { item = 10998, units = 450, ask = 400 }, { item = 10978, units = 200, ask = 500 } }, own = 489, value = 489, observed = 2000 },
			-- A green weapon that gives dust only: three may be chance, four
			-- are not (the essence comes three times in four); the lower of
			-- the two counts, and from twenty the player's own alone.
			{ n = 3, cut = 500, estimate = 500, q = 2, gear = "weapon", ilvl = 28, r = { { item = 11083, units = 5, ask = 100 } }, own = 158, value = 484, observed = 3 },
			{ n = 4, cut = 500, estimate = 500, q = 2, gear = "weapon", ilvl = 28, r = { { item = 11083, units = 6, ask = 100 } }, own = 143, value = 143, observed = 4, dropped = true },
			{ n = 24, cut = 500, estimate = 500, q = 2, gear = "weapon", ilvl = 28, r = { { item = 11083, units = 48, ask = 400 } }, own = 760, value = 760, observed = 24, dropped = true },
			-- A material the rules do not list there: at once, never dearer on
			-- its one word; without its price nothing is known.
			{ n = 1, cut = 500, estimate = 300, q = 2, gear = "armor", ilvl = 25, r = { { item = 11083, units = 1, ask = 1000 } }, own = 950, value = 300, observed = 1, dropped = true },
			{ n = 2, cut = 500, estimate = 300, q = 2, gear = "armor", ilvl = 25, r = { { item = 11083, units = 2 } }, dropped = true },
			-- An item that is no material says nothing of the rules.
			{ n = 1, cut = 500, estimate = 300, q = 2, gear = "armor", ilvl = 25, r = { { item = 118, units = 1, ask = 100 } }, own = 95, value = 297, observed = 1 },
			-- The rules' estimate without a price: the player's own from twenty.
			{ n = 19, cut = 500, q = 2, gear = "armor", ilvl = 25, r = { { item = 10940, units = 95, ask = 100 } }, own = 475 },
			{ n = 20, cut = 500, q = 2, gear = "armor", ilvl = 25, r = { { item = 10940, units = 100, ask = 100 } }, own = 475, value = 475, observed = 20 },
		},
	},
	-- The chance that a unit of a lot of `units` put at the first price for a
	-- day sells before the listing expires (the mean over the lot, a tenth of
	-- a day's sales at least): liquidity.rs `lot_sells`, Guard.lua
	-- `G.SellThrough`.
	lot_sells = {
		{ units = 1, sold = 100, p = 0.70085 },
		{ units = 10, sold = 100, p = 0.70085 },
		{ units = 100, sold = 100, p = 0.45265 },
		{ units = 1, sold = 1, p = 0.20478 },
		{ units = 5, sold = 2, p = 0.20144 },
		{ units = 20, sold = 8, p = 0.26004 },
		{ units = 1, sold = 5000, p = 0.81954 },
		{ units = 500, sold = 5000, p = 0.81954 },
		{ units = 3, sold = 0.4, p = 0.09857 },
		{ units = 7, sold = 0, p = 0.05000 },
	},
	-- The hours within which a lot is sold half of the times, listed for
	-- `d` hours at a time at a chance `p` a listing: liquidity.rs
	-- `hours_to_sell`, Guard.lua `G.HoursToSell` (none: it never sells).
	hours_to_sell = {
		{ units = 20, ahead = 100, above = 1, per_hour = 1, d = 24, p = 0.200000000, hours = 74.5508 },
		{ units = 10, ahead = 0, above = 1, per_hour = 60, d = 24, p = 0.850000000, hours = 0.2798 },
		{ units = 10, ahead = 30, above = 2.5, per_hour = 60, d = 24, p = 0.819620341, hours = 1.7726 },
		{ units = 4, ahead = 60, above = 3, per_hour = 1.25, d = 8, p = 0.021577091, hours = 254.2111 },
		{ units = 5, ahead = 0, above = 1, per_hour = 2, d = 24, p = 0.000000000 },
		{ units = 40, ahead = 0, above = 1, per_hour = 16.6666667, d = 24, p = 0.666783992, hours = 5.9937 },
	},
	duration = {
		{ margin = 1000, vendor = 100, neutral = false, qty = 40, ahead = 0, above = 1, sold = 400, sessions = 1, hour = 21, correction = 1, best = 24, reason = "best", p = { 0.403182498, 0.553817986, 0.666783992 }, net = { 781.590951, 896.493091, 934.127246 } },
		{ margin = 1000, vendor = 1500, neutral = false, qty = 25, ahead = 0, above = 1, sold = 400, sessions = 3, hour = 13, correction = 1, best = 8, reason = "best", p = { 0.415932860, 0.605404200, 0.716806801 }, net = { 722.927978, 750.561860, 629.795460 } },
		{ margin = 1000, vendor = 0, neutral = false, qty = 1, ahead = 0, above = 1, sold = 400, sessions = 1, hour = 21, correction = 1, best = 24, reason = "best", p = { 0.810339500, 0.887009189, 0.926770995 }, net = { 993.177702, 998.557455, 999.607310 } },
		{ margin = 1000, vendor = 500, neutral = true, qty = 10, ahead = 0, above = 1, sold = 100, sessions = 1, hour = 21, correction = 1, best = 2, reason = "best", p = { 0.352721538, 0.500308372, 0.617464369 }, net = { 561.630408, 438.155030, 66.751838 } },
		{ margin = 1000, vendor = 50, neutral = false, qty = 10, ahead = 30, above = 1, sold = 200, sessions = 3, hour = 8, correction = 1, best = 24, reason = "best", p = { 0.235905409, 0.403664948, 0.559630793 }, net = { 601.827426, 789.854386, 893.010599 } },
		{ margin = 100, vendor = 400, neutral = false, qty = 20, ahead = 0, above = 1, sold = 1000, sessions = 2, hour = 20, correction = 1, best = 2, reason = "best", p = { 0.630499079, 0.765858775, 0.837591971 }, net = { 82.995116, 74.296402, 53.235275 } },
		{ margin = 1000, vendor = 200, neutral = false, qty = 30, ahead = 0, above = 1, sold = 300, sessions = 1, hour = 21, correction = 0.5, best = 24, reason = "best", p = { 0.290939773, 0.429842688, 0.548614202 }, net = { 627.825155, 771.430304, 818.378004 } },
		{ margin = 2500, vendor = 0, neutral = false, qty = 5, ahead = 0, above = 1, sold = 0, sessions = 1, hour = 21, correction = 1, best = 24, reason = "not_worth", p = { 0.000000000, 0.000000000, 0.000000000 }, net = { 0.000000, 0.000000, 0.000000 } },
		{ margin = 1000, vendor = 0, neutral = false, qty = 4, ahead = 0, above = 1, sold = 1, sessions = 1, hour = 21, correction = 1, best = 24, reason = "best", p = { 0.040491123, 0.071957116, 0.111111111 }, net = { 116.621163, 200.710449, 297.668038 } },
		{ margin = 1000, vendor = 600, neutral = false, qty = 60, ahead = 200, above = 1, sold = 150, sessions = 2, hour = 13, correction = 1, best = 8, reason = "best", p = { 0.104066306, 0.200157275, 0.292211170 }, net = { 223.891985, 257.169702, 82.623279 } },
		{ margin = 40, vendor = 900, neutral = false, qty = 5, ahead = 0, above = 1, sold = 40, sessions = 1, hour = 21, correction = 1, best = 2, reason = "not_worth", p = { 0.297194259, 0.437241884, 0.556063935 }, net = { -43.360359, -157.511066, -356.892794 } },
		{ margin = 1000, vendor = 100, neutral = false, qty = 20, ahead = 300, above = 1.25, sold = 400, sessions = 1, hour = 21, correction = 1, best = 24, reason = "best", p = { 0.084691302, 0.232336231, 0.377355417 }, net = { 220.563838, 511.422627, 683.505943 } },
		{ margin = 1000, vendor = 300, neutral = false, qty = 4, ahead = 60, above = 3, sold = 30, sessions = 2, hour = 13, correction = 1, best = 2, reason = "not_worth", p = { 0.002862194, 0.024092699, 0.083154799 }, net = { -34.525506, -99.541778, -225.772691 } },
		{ margin = 1000, vendor = 300, neutral = false, qty = 40, ahead = 1, above = 5, sold = 60, sessions = 1, hour = 21, correction = 1, best = 24, reason = "best", p = { 0.133185104, 0.248152110, 0.357150078 }, net = { 314.660771, 470.471547, 496.420239 } },
		{ margin = 600, vendor = 1200, neutral = false, qty = 3, ahead = 20, above = 1, sold = 15, sessions = 1, hour = 21, correction = 1, best = 2, reason = "best", p = { 0.093964125, 0.160052882, 0.235003907 }, net = { 5.498384, -268.687323, -963.106034 } },
	},
	-- The skill from which a recipe the character does not know is counted
	-- on: a trainer's window (`trainer`), else the skill its item asks
	-- (`item`); without either where it turns yellow (`y`), the latest it
	-- can be learned, as an estimate (`est`). leveling.rs `learn_at`
	-- (crates/capital-engine/src/leveling.rs tests read this), Planner.lua
	-- `P.LearnAt` (addon/tests/test_planner.lua).
	learn = {
		{ y = 250, at = 250, est = true }, -- an enchanted bar: no orange range, never 240
		{ y = 250, trainer = 240, at = 240, est = false },
		{ y = 250, item = 235, at = 235, est = false },
		{ y = 250, item = 235, trainer = 245, at = 245, est = false }, -- the window wins
		{ y = 120, trainer = 0, at = 1, est = false }, -- a line that asks no skill
		{ y = 0, at = 1, est = true },
	},
	-- The most to pay for a unit of a material: three times its usual price
	-- (`ratio`, the threshold of a market reset). pricing.rs `dearest`
	-- (`anomaly::RESET_RATIO`; read by crates/capital-engine/src/leveling.rs
	-- tests), Anomaly.lua `A.Dearest` (`A.RESET_RATIO`; read by
	-- addon/tests/test_planner.lua).
	dearest = { ratio = 3, { usual = 102, most = 306 }, { usual = 1, most = 3 }, { usual = 33333, most = 99999 } },
	-- The path to 300 on recipes all known
	-- (leveling.rs `plan`, read by crates/capital-engine/src/leveling.rs
	-- tests; Planner.lua `P.Plan`, read by addon/tests/test_planner.lua).
	-- `items`: what the house lists (`levels` the cheapest prices and their
	-- units, `listed` all of them, `price` the market value), what a
	-- merchant asks (`vendor`) and pays (`sells`), the units held (`have`),
	-- its usual price (`usual`; none: not known).
	-- `sold`: its sales a day; a tenth of a week's is what the house takes
	-- of a product, less the units held (`have`), at the price less 5 %.
	-- `steps`: recipe, from, to, crafts, materials, sold back; `buy`: item,
	-- units, those not on sale now, gold.
	path = {
		-- one craft a point; 5 at 100, 5 at 200, the 29 not on sale at 200
		{ skill = 1, recipes = { { id = 1, out = 201, y = 40, g = 40, r = { { 101, 1 } } } }, items = { [101] = { levels = { { 100, 5 }, { 200, 5 } }, listed = 10, price = 100 }, [201] = { sells = 20 } }, steps = { "1 1 40 39 7300 780" }, buy = { "101 39 29 7300" }, to = 40, cost = 7300, back = 780 },
		-- more on sale than the levels known: the rest at the last of them
		{ skill = 1, recipes = { { id = 1, out = 201, y = 11, g = 11, r = { { 101, 20 } } } }, items = { [101] = { levels = { { 10, 50 }, { 12, 50 } }, listed = 5000, price = 11 }, [201] = {} }, steps = { "1 1 11 10 2300 0" }, buy = { "101 200 0 2300" }, to = 11, cost = 2300, back = 0 },
		-- a merchant's price, the same as the house's: the merchant; 30 held
		{ skill = 1, recipes = { { id = 1, out = 201, y = 51, g = 51, r = { { 101, 2 }, { 102, 1 } } } }, items = { [101] = { levels = { { 25, 200 } }, listed = 200, price = 25, vendor = 25, have = 30 }, [102] = { vendor = 7 }, [201] = { sells = 90 } }, steps = { "1 1 51 50 2100 4500" }, buy = { "101 70 0 1750", "102 50 0 350" }, to = 51, cost = 2100, back = 4500 },
		-- a bolt made from cloth costs less than one bought
		{ skill = 60, recipes = { { id = 1, out = 301, y = 1, g = 62, r = { { 101, 2 } } }, { id = 2, out = 201, y = 90, g = 120, r = { { 301, 3 } } } }, items = { [101] = { levels = { { 10, 1000 } }, listed = 1000, price = 10 }, [301] = { levels = { { 40, 300 } }, listed = 300, price = 40, sells = 15 }, [201] = { sells = 50 } }, steps = { "2 60 120 150 9000 7500" }, buy = { "101 900 0 9000" }, to = 120, cost = 9000, back = 7500 },
		-- yellow, then green: more crafts a point; another recipe takes over
		{ skill = 100, recipes = { { id = 1, out = 201, y = 105, g = 145, r = { { 101, 1 } } }, { id = 2, out = 202, y = 130, g = 170, r = { { 102, 1 } } } }, items = { [101] = { levels = { { 100, 9000 } }, listed = 9000, price = 100 }, [102] = { levels = { { 260, 9000 } }, listed = 9000, price = 260 }, [201] = { sells = 5 }, [202] = { sells = 5 } }, steps = { "1 100 126 35 3500 175", "2 126 170 176 45760 880" }, buy = { "101 35 0 3500", "102 176 0 45760" }, to = 170, cost = 49260, back = 1055 },
		-- two a craft; a stack of 200 and one unit past it, the rest at its price
		{ skill = 1, recipes = { { id = 1, out = 201, yield = 2, y = 26, g = 26, r = { { 101, 9 } } } }, items = { [101] = { levels = { { 3, 200 }, { 5, 1 } }, listed = 201, price = 3 }, [201] = { sells = 1 } }, steps = { "1 1 26 25 725 50" }, buy = { "101 225 24 725" }, to = 26, cost = 725, back = 50 },
		-- the house short of them, a little cheaper: the merchant, who has them all
		{ skill = 1, recipes = { { id = 1, out = 201, y = 51, g = 51, r = { { 101, 2 } } } }, items = { [101] = { levels = { { 8, 5 }, { 9, 1 } }, listed = 6, price = 8, vendor = 10 }, [201] = { sells = 3 } }, steps = { "1 1 51 50 1000 150" }, buy = { "101 100 0 1000" }, to = 51, cost = 1000, back = 150 },
		-- one unit at 100 g beside the 20 left moves nothing: the units missing at the usual price
		{ skill = 1, recipes = { { id = 1, out = 201, y = 60, g = 60, r = { { 101, 2 } } } }, items = { [101] = { levels = { { 100, 20 }, { 1000000, 1 } }, listed = 21, price = 100, usual = 102 }, [201] = { sells = 20 } }, steps = { "1 1 60 59 11996 1180" }, buy = { "101 118 98 11996" }, to = 60, cost = 11996, back = 1180 },
		-- only units at 100 g: none is on sale, all counted at the usual price
		{ skill = 1, recipes = { { id = 1, out = 201, y = 60, g = 60, r = { { 101, 2 } } } }, items = { [101] = { levels = { { 1000000, 200 } }, listed = 200, price = 1000000, usual = 102 }, [201] = { sells = 20 } }, steps = { "1 1 60 59 12036 1180" }, buy = { "101 118 118 12036" }, to = 60, cost = 12036, back = 1180 },
		-- up to three times the usual price is paid (306), a copper over is not
		{ skill = 1, recipes = { { id = 1, out = 201, y = 11, g = 11, r = { { 101, 2 } } } }, items = { [101] = { levels = { { 100, 5 }, { 306, 5 }, { 307, 90 } }, listed = 100, price = 120, usual = 102 }, [201] = {} }, steps = { "1 1 11 10 5090 0" }, buy = { "101 20 10 5090" }, to = 11, cost = 5090, back = 0 },
		-- the short one costs more at its usual price than another recipe does in full: the other one
		{ skill = 1, recipes = { { id = 1, out = 201, y = 60, g = 60, r = { { 101, 1 } } }, { id = 2, out = 202, y = 60, g = 60, r = { { 102, 1 } } } }, items = { [101] = { levels = { { 90, 4 }, { 5000, 900 } }, listed = 904, price = 90, usual = 300 }, [102] = { levels = { { 200, 500 } }, listed = 500, price = 200, usual = 200 }, [201] = {}, [202] = {} }, steps = { "2 1 60 59 11800 0" }, buy = { "102 59 0 11800" }, to = 60, cost = 11800, back = 0 },
		-- one price and no levels, over three times the usual one
		{ skill = 1, recipes = { { id = 1, out = 201, y = 21, g = 21, r = { { 101, 1 } } } }, items = { [101] = { price = 400, listed = 50, usual = 100 }, [201] = {} }, steps = { "1 1 21 20 2000 0" }, buy = { "101 20 20 2000" }, to = 21, cost = 2000, back = 0 },
		-- a merchant has them, where the house has some only at a dear price
		{ skill = 1, recipes = { { id = 1, out = 201, y = 21, g = 21, r = { { 101, 1 } } } }, items = { [101] = { levels = { { 10, 5 }, { 900, 90 } }, listed = 95, price = 10, usual = 12, vendor = 15 }, [201] = {} }, steps = { "1 1 21 20 300 0" }, buy = { "101 20 0 300" }, to = 21, cost = 300, back = 0 },
		-- the house takes 7 of the product; 3 held already: 4; 40 held: none
		{ skill = 1, recipes = { { id = 1, out = 201, y = 41, g = 41, r = { { 101, 1 } } } }, items = { [101] = { levels = { { 10, 900 } }, listed = 900, price = 10 }, [201] = { levels = { { 200, 30 } }, listed = 30, price = 200, sold = 10 } }, steps = { "1 1 41 40 400 1330" }, buy = { "101 40 0 400" }, to = 41, cost = 400, back = 1330 },
		{ skill = 1, recipes = { { id = 1, out = 201, y = 41, g = 41, r = { { 101, 1 } } } }, items = { [101] = { levels = { { 10, 900 } }, listed = 900, price = 10 }, [201] = { levels = { { 200, 30 } }, listed = 30, price = 200, sold = 10, have = 3 } }, steps = { "1 1 41 40 400 760" }, buy = { "101 40 0 400" }, to = 41, cost = 400, back = 760 },
		{ skill = 1, recipes = { { id = 1, out = 201, y = 41, g = 41, r = { { 101, 1 } } } }, items = { [101] = { levels = { { 10, 900 } }, listed = 900, price = 10 }, [201] = { levels = { { 200, 30 } }, listed = 30, price = 200, sold = 10, have = 40 } }, steps = { "1 1 41 40 400 0" }, buy = { "101 40 0 400" }, to = 41, cost = 400, back = 0 },
	},
	-- The capital rule while levelling (leveling.rs `capital` and
	-- `reserve_of`, read by crates/capital-engine/src/goal.rs tests;
	-- Leveling.lua `L.CapitalRule` and Sets.lua `S.Reserve`, read by
	-- addon/tests/test_leveling.lua). The reserve is `share` of the gold
	-- the plan was made with (`base`, else `money`), rounded half up; a
	-- share outside 0 ≤ share < 1 is 0.25. What can be spent: the gold less
	-- the reserve, less what the plan's purchases take (`spent`), never
	-- below 0. A purchase of `need` it does not pay is `short` by
	-- `missing`; `below` when the gold pays it only under the reserve;
	-- `to_have`: the least gold with which a plan made then pays it, its
	-- reserve kept. The verdict: "ok", "below_reserve" (a `tool`), then
	-- "sell_first" (something to `sell`), else "short". No `expect`:
	-- nothing to buy.
	capital = {
		-- 3 g, Enchanting at 213: the stretch to 225 asks 12 g.
		{ need = 120000, money = 30000, share = 0.25, expect = { reserve = 7500, spendable = 22500, short = true, below = false, missing = 97500, to_have = 160000, verdict = "short" } },
		{ need = 50000, money = 1000000, share = 0.25, expect = { reserve = 250000, spendable = 750000, short = false, below = false, missing = 0, to_have = 66667, verdict = "ok" } },
		-- The plan was made with 4 g and its purchases took 60s first.
		{ need = 5000, money = 20000, base = 40000, spent = 6000, share = 0.25, sell = true, expect = { reserve = 10000, spendable = 4000, short = true, below = true, missing = 1000, to_have = 14667, verdict = "sell_first" } },
		{ need = 5000, money = 20000, base = 40000, spent = 6000, share = 0.25, sell = true, tool = true, expect = { reserve = 10000, spendable = 4000, short = true, below = true, missing = 1000, to_have = 14667, verdict = "below_reserve" } },
		-- A tool the gold does not pay even under the reserve.
		{ need = 5000, money = 3000, share = 0.25, tool = true, expect = { reserve = 750, spendable = 2250, short = true, below = false, missing = 2750, to_have = 6667, verdict = "short" } },
		{ need = 9000, money = 10001, share = 1.5, expect = { reserve = 2500, spendable = 7501, short = true, below = true, missing = 1499, to_have = 12000, verdict = "short" } }, -- the default share
		{ need = 500, money = 500, share = 0, expect = { reserve = 0, spendable = 500, short = false, below = false, missing = 0, to_have = 500, verdict = "ok" } },
		-- The plan's purchases took more than the gold less the reserve.
		{ need = 1, money = 10000, spent = 9000, share = 0.25, expect = { reserve = 2500, spendable = 0, short = true, below = true, missing = 1, to_have = 12001, verdict = "short" } },
		{ need = 0, money = 30000, share = 0.25 },
	},
	-- A merchant's offer holds while it was seen under the newest client
	-- build (the client's own and the offers'; one seen before builds were
	-- kept counts older than any known build): hotfixes change merchants'
	-- prices. Of each merchant's item, a character (`me`) takes the price
	-- it saw itself, else the latest seen. merchant.rs `compare_builds` and
	-- `current_offers` (read by crates/capital-engine/src/tests.rs),
	-- Resale.lua `R.CompareBuilds` and `R.Current`. `cmp`: -1, 0, 1. A row:
	-- the merchant (`npc`), the item (`i`), the price (`p`), when (`at`),
	-- under which build (`b`), by whom (`by`); `expect`: "npc:item" = price.
	offers = {
		builds = {
			{ a = "1.60.1.71309", b = "1.60.1.71400", cmp = -1 },
			{ a = "1.60.10", b = "1.60.9", cmp = 1 }, -- numbers, not text
			{ a = "1.60.1", b = "1.60.1.71309", cmp = -1 }, -- the version before its builds
			{ a = "1.60.1.71309", b = "1.60.1.71309", cmp = 0 },
			{ a = "1.61", b = "1.60.99.99999", cmp = 1 },
			{ a = "1.60.x.5", b = "1.60.0.5", cmp = 0 }, -- a part that is no number counts 0
		},
		pick = {
			-- The 9 December build: merchant 7 seen before it, 8 after; 9 by
			-- two characters (A with a discount); 10 before builds were kept.
			{ client = "1.60.1", me = "A", rows = {
				{ npc = 7, i = 20, p = 100000, at = 100, b = "1.60.1.71000", by = "A" },
				{ npc = 8, i = 20, p = 20000, at = 200, b = "1.60.1.71309", by = "A" },
				{ npc = 9, i = 30, p = 1000, at = 300, b = "1.60.1.71309", by = "B" },
				{ npc = 9, i = 30, p = 900, at = 250, b = "1.60.1.71309", by = "A" },
				{ npc = 10, i = 40, p = 500, at = 50 },
			}, expect = { ["7:20"] = 100000, ["8:20"] = 20000, ["9:30"] = 900 } }, -- the same game version: merchant 7 holds
			-- One merchant's item seen under two builds: the newer build's price, though seen earlier.
			{ client = "1.60.1.71309", rows = {
				{ npc = 11, i = 50, p = 500, at = 400, b = "1.60.1.71000", by = "A" },
				{ npc = 11, i = 50, p = 450, at = 300, b = "1.60.1.71309", by = "B" },
			}, expect = { ["11:50"] = 450 } },
			{ client = "1.60.1", me = "C", rows = {
				{ npc = 9, i = 30, p = 1000, at = 300, b = "1.60.1.71309", by = "B" },
				{ npc = 9, i = 30, p = 900, at = 250, b = "1.60.1.71309", by = "A" },
			}, expect = { ["9:30"] = 1000 } },
			{ rows = {
				{ npc = 9, i = 30, p = 1000, at = 300, b = "1.60.1.71309", by = "B" },
				{ npc = 9, i = 30, p = 900, at = 250, b = "1.60.1.71309", by = "A" },
			}, expect = { ["9:30"] = 1000 } }, -- nobody asking: the latest
			-- The client moved on: nothing seen before holds.
			{ client = "1.60.2", me = "A", rows = {
				{ npc = 8, i = 20, p = 20000, at = 200, b = "1.60.1.71309", by = "A" },
			}, expect = {} },
			-- No build known at all: every offer holds.
			{ rows = { { npc = 10, i = 40, p = 500, at = 50 }, { npc = 11, i = 40, p = 450, at = 60, by = "A" } }, expect = { ["10:40"] = 500, ["11:40"] = 450 } },
			-- A's own price of an older build: the latest seen instead.
			{ me = "A", rows = {
				{ npc = 9, i = 30, p = 900, at = 250, b = "1.60.1.71000", by = "A" },
				{ npc = 9, i = 30, p = 1000, at = 300, b = "1.60.1.71309", by = "B" },
			}, expect = { ["9:30"] = 1000 } },
		},
	},
	-- A drop chance from the world catalogue (Efficient Games' loot counts,
	-- merged across builds and a source's `|quest` and `|group` keys):
	-- capital-core world.rs `drop_chance`, the addon's World.lua. A source
	-- opened `windows` times, the item in `drops` of them. The chance a kill
	-- (or an opening) is `looted` × drops / windows, where `looted` is the
	-- share of corpses with loot, (looked − empty) / looked over the corpses
	-- looked at solo (`looked`: deaths − unknown), only with 10 or more of
	-- them, else 1 (nodes, chests, fishing: 1). It is shown as a percentage
	-- only when the Wilson 90 % interval (z = 1.645) of p = min(drops,
	-- windows) / windows is narrower than half of p (4 × half-width < p);
	-- the percentage is ⌊chance × 100 + 0.5⌋, at most 100, "<1%" when
	-- that is 0. Otherwise the counts: «visto cadere N volte su M» / «seen
	-- dropping N times in M» (N = 1: «1 volta», «once»).
	world_chance = {
		{ drops = 9, windows = 9, chance = 1.0, it = "100%", en = "100%" }, -- a herb from its node
		{ drops = 3, windows = 3, chance = 1.0, it = "100%", en = "100%" }, -- the fewest that show 100 %
		{ drops = 2, windows = 2, chance = 1.0, it = "visto cadere 2 volte su 2", en = "seen dropping 2 times in 2" },
		{ drops = 2, windows = 5, chance = 0.4, it = "visto cadere 2 volte su 5", en = "seen dropping 2 times in 5" },
		{ drops = 1, windows = 3, chance = 0.333333333333, it = "visto cadere 1 volta su 3", en = "seen dropping once in 3" },
		{ drops = 1, windows = 1, chance = 1.0, it = "visto cadere 1 volta su 1", en = "seen dropping once in 1" },
		{ drops = 60, windows = 100, looked = 100, empty = 20, chance = 0.48, it = "48%", en = "48%" }, -- a fifth of the corpses empty
		{ drops = 30, windows = 40, looked = 25, empty = 5, chance = 0.6, it = "60%", en = "60%" },
		{ drops = 5, windows = 8, looked = 8, empty = 4, chance = 0.625, it = "visto cadere 5 volte su 8", en = "seen dropping 5 times in 8" }, -- under 10 corpses: no share
		{ drops = 13, windows = 19, chance = 0.684210526316, it = "68%", en = "68%" }, -- a fishing spot
		{ drops = 6, windows = 19, chance = 0.315789473684, it = "visto cadere 6 volte su 19", en = "seen dropping 6 times in 19" },
		{ drops = 12, windows = 10, chance = 1.2, it = "100%", en = "100%" }, -- two slots in a window: at most 100
		{ drops = 100, windows = 5000, chance = 0.02, it = "2%", en = "2%" },
		{ drops = 40, windows = 2000, chance = 0.02, it = "visto cadere 40 volte su 2000", en = "seen dropping 40 times in 2000" }, -- still too wide
		{ drops = 160, windows = 40000, chance = 0.004, it = "<1%", en = "<1%" },
	},
	-- What one kill (or opening) of a source is worth at this house:
	-- capital-core world.rs `farm_value`, the addon's World.lua. Each item
	-- comes `looted` × q / windows units a kill (`looted` as in
	-- `world_chance`; `q` the units seen in all the windows), each unit at
	-- the house's one valuation: at auction the price less the cut (rounded
	-- down, `cut` in basis points) less the deposits expected to be lost a
	-- unit (`lost`), not when the house is known to sell none (`sold` = 0)
	-- nor for a bound item (`bound`); from a merchant (`vendor`); the
	-- better, a merchant on a tie, never under 0; a quest item 0; no price
	-- at all: not counted (`unpriced`). Coins: `looted` × `copper`, the
	-- average copper a window (coins / windows × copper / copperWindows of
	-- the data). `per_kill`: the sum, rounded once (half up). The market's
	-- cap: an item valued at auction whose sales a day are known takes
	-- max(1, ⌊sold × max_share⌋) units a day; `cap_kills` = ⌊the least over
	-- those items of their units a day / units a kill + 1e-9⌋ (nil when no
	-- item is capped); `after_cap`: a kill's worth once every capped item
	-- is past its cap (those at their merchant price, or 0), rounded once
	-- (nil when no item is capped). `values`: each item's unit value.
	farm_value = {
		-- A creature: linen, a green, a grey, a quest item; a fifth of the corpses empty.
		{ cut = 500, max_share = 0.1, windows = 40, looked = 50, empty = 10, copper = 25, items = {
			{ q = 30, ask = 100, sold = 400, vendor = 13, lost = 2 },
			{ q = 1, ask = 50000, sold = 2, vendor = 1500, lost = 300 },
			{ q = 20, vendor = 40 },
			{ q = 10, quest = true },
		}, expect = { values = { 93, 47200, 40, 0 }, per_kill = 1036, cap_kills = 50, after_cap = 74, unpriced = 0 } },
		-- A herb node: the herb, a rarer one without a merchant, an item without any price.
		{ cut = 500, max_share = 0.1, windows = 9, items = {
			{ q = 16, ask = 30, sold = 1000, vendor = 4, lost = 1 },
			{ q = 1, ask = 2000, sold = 50, lost = 20 },
			{ q = 1 },
		}, expect = { values = { 28, 1880 }, per_kill = 259, cap_kills = 45, after_cap = 7, unpriced = 1 } },
		-- Blackwater (a 15 % cut); 455.5 rounds up.
		{ cut = 1500, max_share = 0.1, windows = 12, copper = 40.5, items = {
			{ q = 12, ask = 500, sold = 30, vendor = 100, lost = 10 },
		}, expect = { values = { 415 }, per_kill = 456, cap_kills = 3, after_cap = 141, unpriced = 0 } },
		-- Known not to sell here: a merchant's price, else nothing.
		{ cut = 500, max_share = 0.1, windows = 10, items = {
			{ q = 5, ask = 900, sold = 0, vendor = 50 },
			{ q = 5, ask = 900, sold = 0 },
		}, expect = { values = { 50, 0 }, per_kill = 25, unpriced = 0 } },
		-- A bound item: its merchant price only; sales unknown: no cap.
		{ cut = 500, max_share = 0.1, windows = 10, items = {
			{ q = 1, ask = 9000, sold = 3, vendor = 700, bound = true },
			{ q = 4, ask = 250, lost = 3, vendor = 10 },
		}, expect = { values = { 700, 235 }, per_kill = 164, unpriced = 0 } },
		-- A tie goes to the merchant (211 less 10 of cut, less 1); under 10 corpses: no share.
		{ cut = 500, max_share = 0.25, windows = 8, looked = 8, empty = 4, copper = 12, items = {
			{ q = 8, ask = 211, sold = 5, vendor = 200, lost = 1 },
		}, expect = { values = { 200 }, per_kill = 212, unpriced = 0 } },
		-- 0.8 × 6 / 20 a kill: 12 a day are 50 kills, not 49.
		{ cut = 500, max_share = 0.1, windows = 20, looked = 30, empty = 6, items = {
			{ q = 6, ask = 40, sold = 120, vendor = 5, lost = 8 },
		}, expect = { values = { 30 }, per_kill = 7, cap_kills = 50, after_cap = 1, unpriced = 0 } },
		-- Coins only.
		{ cut = 500, max_share = 0.1, windows = 5, copper = 100, expect = { values = {}, per_kill = 100, unpriced = 0 } },
	},
	-- The skill a herb or a vein needs, by its English name, any case, the
	-- spaces around it left out (capital-core world.rs `node_skill`, the
	-- addon's World.lua W.NodeSkill); nil: a node the table does not know.
	node_skill = {
		{ name = "Peacebloom", skill = 1 },
		{ name = "Silverleaf", skill = 1 },
		{ name = " kingsblood ", skill = 125 },
		{ name = "Khadgar's Whisker", skill = 185 },
		{ name = "Arthas' Tears", skill = 220 },
		{ name = "Dreamfoil", skill = 270 },
		{ name = "Black Lotus", skill = 300 },
		{ name = "Copper Vein", skill = 1 },
		{ name = "MITHRIL DEPOSIT", skill = 175 },
		{ name = "Ooze Covered Rich Thorium Vein", skill = 275 },
		{ name = "Heavy Thorium Vein" },
		{ name = "Demo Herb Node" },
	},
	-- A zone within a character's reach (capital-core world.rs `zone_floor`
	-- and `zone_in_reach`, World.lua W.ZoneFloor and W.InReach): its lowest
	-- level the game's (`game` = { lo, hi }) when it gives one, else the
	-- lowest of its creatures' minimum levels (`mins`); within reach when
	-- that is at most two levels over the character's (`level`).
	zone_reach = {
		{ level = 1, mins = { 19, 39, 58 }, floor = 19, reach = false }, -- Westfall's creatures, a level-1 character
		{ level = 17, mins = { 19, 39, 58 }, floor = 19, reach = true },
		{ level = 16, mins = { 19, 39, 58 }, floor = 19, reach = false },
		{ level = 7, game = { 10, 20 }, mins = { 19 }, floor = 10, reach = false }, -- the game's levels first
		{ level = 8, game = { 10, 20 }, mins = { 19 }, floor = 10, reach = true },
		{ level = 1, game = { 0, 0 }, mins = { 1, 9 }, floor = 1, reach = true }, -- the game says nothing: the creatures
		{ level = 60, game = { 55, 60 }, mins = {}, floor = 55, reach = true },
		{ level = 1, mins = {}, reach = true }, -- nothing known: within reach
		{ level = 30, mins = { 0, 33 }, floor = 33, reach = false },
	},
	-- Blackwater's houses for a character's level (capital-core world.rs
	-- `blackwater_in_reach`, World.lua W.BlackwaterFor): `floors` the lowest
	-- levels known of the zones they stand in.
	blackwater = {
		{ level = 8, floors = { 30, 40, 55 }, reach = false },
		{ level = 27, floors = { 30, 40, 55 }, reach = false },
		{ level = 28, floors = { 40, 30, 55 }, reach = true },
		{ level = 35, floors = { 55 }, reach = false }, -- the only one whose levels are known
		{ level = 60, floors = { 30, 40, 55 }, reach = true },
		{ level = 5, floors = {}, reach = true }, -- nothing known
	},
	-- The other faction's land (capital-core world.rs `their_land`, the
	-- addon's World.lua W.TheirLand): what the land is, not its levels.
	-- Nobody is sent to farm there; what the player farmed there stays.
	zone_land = {
		{ map = 1429, faction = "Alliance", theirs = false }, -- Elwynn Forest
		{ map = 1429, faction = "Horde", theirs = true },
		{ map = 1426, faction = "Horde", theirs = true }, -- Dun Morogh
		{ map = 1436, faction = "Horde", theirs = true }, -- Westfall
		{ map = 1432, faction = "Horde", theirs = true }, -- Loch Modan
		{ map = 1438, faction = "Horde", theirs = true }, -- Teldrassil
		{ map = 1439, faction = "Horde", theirs = true }, -- Darkshore
		{ map = 1433, faction = "Horde", theirs = true }, -- Redridge, Duskwood, the Wetlands: no flight master for the Horde
		{ map = 1431, faction = "Horde", theirs = true },
		{ map = 1437, faction = "Horde", theirs = true },
		{ map = 1431, faction = "Alliance", theirs = false },
		{ map = 1453, faction = "Horde", theirs = true }, -- Stormwind City
		{ map = 1411, faction = "Alliance", theirs = true }, -- Durotar
		{ map = 1412, faction = "Alliance", theirs = true }, -- Mulgore
		{ map = 1420, faction = "Alliance", theirs = true }, -- Tirisfal Glades
		{ map = 1421, faction = "Alliance", theirs = true }, -- Silverpine Forest
		{ map = 1413, faction = "Alliance", theirs = true }, -- the Barrens
		{ map = 1413, faction = "Horde", theirs = false },
		{ map = 1454, faction = "alliance", theirs = true }, -- Orgrimmar, the faction as the app writes it
		{ map = 1442, faction = "Alliance", theirs = false }, -- Stonetalon: the catalogue met only the Horde there, the land is of both
		{ map = 1442, faction = "Horde", theirs = false },
		{ map = 1440, faction = "Horde", theirs = false }, -- Ashenvale
		{ map = 1424, faction = "Alliance", theirs = false }, -- Hillsbrad Foothills
		{ map = 1434, faction = "Horde", theirs = false }, -- Stranglethorn Vale
		{ map = 1429, faction = "", theirs = false }, -- faction not known: nothing hidden
	},
	-- What a kill is shown as worth (capital-core world.rs `shrunk_worth`,
	-- the addon's World.lua W.Shrink): its own worth `own` over `windows`
	-- loot windows, weighed with 30 windows of its level's `average` (nil:
	-- its own alone), rounded half up. The average (`level_average`,
	-- W.LevelAverage) of `list` ({ own worth, windows }) is by windows.
	farm_worth = {
		{ own = 500, windows = 10, average = 100, worth = 200 }, -- ten windows of a lucky drop
		{ own = 500, windows = 30, average = 100, worth = 300 },
		{ own = 100, windows = 300, average = 1000, worth = 182 }, -- many windows: mostly its own
		{ own = 815, windows = 40, average = 815, worth = 815 },
		{ own = 815, windows = 40, worth = 815 },
		{ own = 0, windows = 12, average = 7, worth = 5 },
		{ own = 1, windows = 30, average = 2, worth = 2 }, -- 1.5: half up
		{ list = { { 100, 10 }, { 200, 30 } }, average = 175 },
		{ list = { { 5025, 11 }, { 175, 60 }, { 175, 20 } }, average = 761.26373626374 },
		{ list = {} },
	},
	-- The order of spots (world.rs `order_spots`, World.lua W.Order) for a
	-- character of `level`, each row { rate, level (false: a node), key }:
	-- the best rate first; of those within a tenth of the best of them the
	-- lower level first, a node as of the character's own. `order`: the keys.
	farm_order = {
		{ level = 38, rows = { { 1000, 39, "a" }, { 950, 36, "b" }, { 890, 30, "c" }, { 940, false, "d" } }, order = "b,d,a,c" },
		{ level = 38, rows = { { 100, 38, "b" }, { 100, 38, "a" }, { 90, 24, "c" }, { 89, 23, "d" } }, order = "c,a,b,d" }, -- a tenth exactly is of like value
		{ level = 20, rows = { { 0, 20, "x" }, { 0, 18, "y" } }, order = "y,x" },
		{ level = 20, rows = {}, order = "" },
	},
	-- What a session of a character of level `was` (nil: not kept) weighs in
	-- the pace on spots never farmed at `level` (session.rs `nearness`,
	-- Goal.lua G.Nearness): half every five levels between them.
	farm_nearness = {
		{ level = 38, weight = 1 },
		{ was = 38, level = 38, weight = 1 },
		{ was = 33, level = 38, weight = 0.5 },
		{ was = 48, level = 38, weight = 0.25 },
		{ was = 60, level = 57, weight = 0.65975395538645 },
	},
	-- Gold an hour (capital-core session.rs `pace`, `gold_per_hour`,
	-- `loot_value`, `per_hour`; the addon's Sessions.lua F.Pace, F.PerHour
	-- and World.lua W.SessionLoot). A source's pace: `n` kills (openings,
	-- casts) over `seconds` of active time, n × 3600 / seconds, only with
	-- 600 seconds or more and n > 0 (else none, and the source is left
	-- out). Its hour: pace × `per_kill`; past `cap_kills` (the market's cap
	-- a day, the hour being the day's only farming there) the kills beyond
	-- are worth `after_cap`. `per_hour`: the sources' hours summed, rounded
	-- once (half up); none measured: nil, never a guessed rate.
	-- A session's loot (`loot`): each item's `units` at the one valuation of
	-- `farm_value` (auction less the cut and `lost`, or a merchant, the
	-- better, a merchant on a tie, never under 0; a quest item 0; no price:
	-- not counted, `unpriced`); of an item valued at auction whose sales a
	-- day are known, the units past max(1, ⌊sold × max_share⌋) at its
	-- merchant's price (or 0); plus `coins`, rounded once (`value`); and
	-- `per_hour` = ⌊value × 3600 / seconds + 0.5⌋.
	farm_hour = {
		-- 51 wolves in 38 minutes.
		{ sources = { { n = 51, seconds = 2280, per_kill = 815, pace = 80.526315789474 } }, per_hour = 65629 },
		-- 120 an hour, the market's cap at 16: 104 at the merchant's worth.
		{ sources = { { n = 120, seconds = 3600, per_kill = 912, cap_kills = 16, after_cap = 815, pace = 120 } }, per_hour = 99352 },
		-- A creature and a herb node, each over its own sessions.
		{ sources = { { n = 46, seconds = 3600, per_kill = 1036, cap_kills = 50, after_cap = 74, pace = 46 }, { n = 20, seconds = 1800, per_kill = 259, cap_kills = 45, after_cap = 7, pace = 40 } }, per_hour = 58016 },
		-- Under ten active minutes: no pace, nothing said.
		{ sources = { { n = 10, seconds = 599, per_kill = 500 } } },
		-- One source measured, the other not yet.
		{ sources = { { n = 10, seconds = 540, per_kill = 500 }, { n = 30, seconds = 1800, per_kill = 200, pace = 60 } }, per_hour = 12000 },
		-- At the cap exactly, and half a kill past it.
		{ sources = { { n = 50, seconds = 3600, per_kill = 100, cap_kills = 50, after_cap = 10, pace = 50 } }, per_hour = 5000 },
		{ sources = { { n = 101, seconds = 7200, per_kill = 100, cap_kills = 50, after_cap = 10, pace = 50.5 } }, per_hour = 5005 },
		-- Nothing killed.
		{ sources = { { n = 0, seconds = 3600, per_kill = 100 } } },
		-- Ten minutes exactly.
		{ sources = { { n = 7, seconds = 600, per_kill = 333, pace = 42 } }, per_hour = 13986 },
		-- A session's loot: 10 fangs at auction (the share of 40 a day), 30 at
		-- the merchant; a grey; a quest item; one item without a price.
		{ cut = 500, max_share = 0.25, seconds = 2280, coins = 12000, loot = {
			{ units = 40, ask = 200, sold = 40, vendor = 25, lost = 4 },
			{ units = 3, vendor = 1000 },
			{ units = 2, quest = true },
			{ units = 1 },
		}, value = 17610, unpriced = 1, per_hour = 27805 },
		-- Blackwater: a bound item, sales unknown (no cap), known not to sell.
		{ cut = 1500, max_share = 0.1, seconds = 600, coins = 0, loot = {
			{ units = 5, ask = 9000, sold = 3, vendor = 700, bound = true },
			{ units = 12, ask = 250, lost = 3, vendor = 10 },
			{ units = 4, ask = 900, sold = 0, vendor = 50 },
			{ units = 7, ask = 900, sold = 0 },
		}, value = 6220, unpriced = 0, per_hour = 37320 },
		-- A tie goes to the merchant (no cap); under the share, all at auction.
		{ cut = 500, max_share = 0.25, seconds = 1800, coins = 250, loot = {
			{ units = 8, ask = 211, sold = 5, vendor = 200, lost = 1 },
			{ units = 3, ask = 1000, sold = 100, vendor = 10 },
		}, value = 4700, unpriced = 0, per_hour = 9400 },
		-- An auction under nothing is worth 0; a grey.
		{ cut = 500, max_share = 0.25, seconds = 600, coins = 0, loot = {
			{ units = 2, ask = 10, sold = 5, lost = 20 },
			{ units = 6, vendor = 15 },
		}, value = 90, unpriced = 0, per_hour = 540 },
		-- Sales of 8 a day at a tenth: one unit at auction, the rest at 6c.
		{ cut = 500, max_share = 0.1, seconds = 3000, coins = 4567, loot = {
			{ units = 25, ask = 120, sold = 8, vendor = 6, lost = 2 },
		}, value = 4823, unpriced = 0, per_hour = 5788 },
	},
	-- Vendor flipping (vendor_flip.rs `opportunities` and `optimize`,
	-- Vendor.lua `V.Opportunities` and `V.Optimize`): listings { item,
	-- variant (nil: plain), units, buyout }, the merchant's price of one unit
	-- by "item|variant", the commodities, the stack sizes, the gold to spend,
	-- the free bag slots (nil: no limit) and the search's steps (nil: the
	-- default). Expected: the groups in order { item, variant, kind, units,
	-- cost, profit, roi in basis points, cheapest unit }, the plan's totals
	-- and its purchases per group { item, variant, units, cost, profit }.
	vendor_flip = {
		-- Price levels of a commodity under, at and over the merchant's price (two listings at 90 make one level), an item's auction one copper under, one at the price, an item whose price is unknown: everything fits.
		{ listings = { { 1, nil, 10, 900 }, { 1, nil, 5, 500 }, { 1, nil, 3, 330 }, { 1, nil, 4, 360 }, { 2, nil, 1, 999 }, { 2, nil, 1, 1000 }, { 3, nil, 1, 1 } }, prices = { ["1|"] = 100, ["2|"] = 1000 }, commodity = { [1] = true }, stack = { [1] = 20 }, budget = 100000,
			expect = { groups = { { 1, nil, "commodity", 14, 1260, 140, 1111, 90 }, { 2, nil, "item", 1, 999, 1, 10, 999 } },
			plan = { n = 15, c = 2259, p = 141, optimal = true, all = true, picks = { { 1, nil, 14, 1260, 140 }, { 2, nil, 1, 999, 1 } } } },
		},
		-- The most return on capital first would buy the 30c auction and stop at 30; the most profit within 1s is the two others, 48.
		{ listings = { { 10, nil, 1, 60 }, { 11, nil, 1, 50 }, { 12, nil, 1, 50 } }, prices = { ["10|"] = 90, ["11|"] = 74, ["12|"] = 74 }, commodity = {}, stack = {}, budget = 100,
			expect = { groups = { { 10, nil, "item", 1, 60, 30, 5000, 60 }, { 11, nil, "item", 1, 50, 24, 4800, 50 }, { 12, nil, "item", 1, 50, 24, 4800, 50 } },
			plan = { n = 2, c = 100, p = 48, optimal = true, all = false, picks = { { 11, nil, 1, 50, 24 }, { 12, nil, 1, 50, 24 } } } },
		},
		-- A commodity bought by the unit within 50c: the five at 6c, then two of the ten at 8c.
		{ listings = { { 20, nil, 5, 30 }, { 20, nil, 10, 80 } }, prices = { ["20|"] = 10 }, commodity = { [20] = true }, stack = { [20] = 20 }, budget = 50,
			expect = { groups = { { 20, nil, "commodity", 15, 110, 40, 3636, 6 } },
			plan = { n = 7, c = 46, p = 24, optimal = true, all = false, picks = { { 20, nil, 7, 46, 24 } } } },
		},
		-- A stack of 20 bought whole; four purchases for two free bag slots: the least profit per slot goes.
		{ listings = { { 30, nil, 20, 1000 }, { 31, nil, 1, 100 }, { 32, nil, 1, 100 }, { 33, nil, 1, 100 } }, prices = { ["30|"] = 60, ["31|"] = 150, ["32|"] = 130, ["33|"] = 120 }, commodity = {}, stack = { [30] = 20 }, budget = 10000, slots = 2,
			expect = { groups = { { 30, nil, "item", 20, 1000, 200, 2000, 50 }, { 31, nil, "item", 1, 100, 50, 5000, 100 }, { 32, nil, "item", 1, 100, 30, 3000, 100 }, { 33, nil, "item", 1, 100, 20, 2000, 100 } },
			plan = { n = 21, c = 1100, p = 250, optimal = false, all = false, picks = { { 30, nil, 20, 1000, 200 }, { 31, nil, 1, 100, 50 } } } },
		},
		-- Variants with prices of their own (one over its listing, one under); no gold: nothing to buy.
		{ listings = { { 40, "b:1", 1, 500 }, { 40, nil, 1, 500 }, { 40, "b:2", 1, 700 } }, prices = { ["40|"] = 600, ["40|b:1"] = 800, ["40|b:2"] = 650 }, commodity = {}, stack = {}, budget = 0,
			expect = { groups = { { 40, "b:1", "item", 1, 500, 300, 6000, 500 }, { 40, nil, "item", 1, 500, 100, 2000, 500 } },
			plan = { n = 0, c = 0, p = 0, optimal = true, all = false, picks = {} } },
		},
		-- At the price, unknown, a commodity whose total is not a whole multiple (rounded up: 28c for 3 is 10c each, none; 25c is 9c each).
		{ listings = { { 50, nil, 1, 100 }, { 51, nil, 1, 10 }, { 60, nil, 3, 28 }, { 60, nil, 3, 25 } }, prices = { ["50|"] = 100, ["60|"] = 10 }, commodity = { [60] = true }, stack = { [60] = 20 }, budget = 1000,
			expect = { groups = { { 60, nil, "commodity", 3, 27, 3, 1111, 9 } },
			plan = { n = 3, c = 27, p = 3, optimal = true, all = true, picks = { { 60, nil, 3, 27, 3 } } } },
		},
		-- A budget smaller than any purchase.
		{ listings = { { 80, nil, 1, 500 }, { 81, nil, 2, 300 } }, prices = { ["80|"] = 600, ["81|"] = 200 }, commodity = {}, stack = { [81] = 20 }, budget = 299,
			expect = { groups = { { 80, nil, "item", 1, 500, 100, 2000, 500 }, { 81, nil, "item", 2, 300, 100, 3333, 150 } },
			plan = { n = 0, c = 0, p = 0, optimal = true, all = false, picks = {} } },
		},
		-- Sixty auctions and two commodities, 2g: exact (checked against a knapsack over every unit).
		{ listings = { { 70000, nil, 1, 552 }, { 70001, nil, 1, 1003 }, { 70002, nil, 1, 169 }, { 70003, nil, 1, 1349 }, { 70004, nil, 1, 367 }, { 70005, nil, 1, 1626 }, { 70006, nil, 1, 1464 }, { 70007, nil, 1, 419 }, { 70008, nil, 1, 1556 }, { 70009, nil, 1, 2952 }, { 70010, nil, 1, 602 }, { 70011, nil, 1, 541 }, { 70012, nil, 1, 536 }, { 70013, nil, 1, 3873 }, { 70014, nil, 1, 553 }, { 70015, nil, 1, 953 }, { 70016, nil, 1, 4014 }, { 70017, nil, 1, 606 }, { 70018, nil, 1, 3635 }, { 70019, nil, 1, 923 }, { 70020, nil, 1, 846 }, { 70021, nil, 1, 2538 }, { 70022, nil, 1, 1794 }, { 70023, nil, 1, 2111 }, { 70024, nil, 1, 795 }, { 70025, nil, 1, 1548 }, { 70026, nil, 1, 1516 }, { 70027, nil, 1, 2419 }, { 70028, nil, 1, 728 }, { 70029, nil, 1, 2127 }, { 70030, nil, 1, 483 }, { 70031, nil, 1, 1621 }, { 70032, nil, 1, 1205 }, { 70033, nil, 1, 1276 }, { 70034, nil, 1, 480 }, { 70035, nil, 1, 2595 }, { 70036, nil, 1, 1990 }, { 70037, nil, 1, 4070 }, { 70038, nil, 1, 1476 }, { 70039, nil, 1, 1196 }, { 70040, nil, 1, 2433 }, { 70041, nil, 1, 599 }, { 70042, nil, 1, 1174 }, { 70043, nil, 1, 1459 }, { 70044, nil, 1, 1741 }, { 70045, nil, 1, 1631 }, { 70046, nil, 1, 2914 }, { 70047, nil, 1, 695 }, { 70048, nil, 1, 1357 }, { 70049, nil, 1, 1605 }, { 70050, nil, 1, 695 }, { 70051, nil, 1, 2792 }, { 70052, nil, 1, 3533 }, { 70053, nil, 1, 3908 }, { 70054, nil, 1, 1939 }, { 70055, nil, 1, 1286 }, { 70056, nil, 1, 2451 }, { 70057, nil, 1, 1584 }, { 70058, nil, 1, 1568 }, { 70059, nil, 1, 1531 }, { 71000, nil, 39, 585 }, { 71000, nil, 20, 300 }, { 71000, nil, 49, 784 }, { 71000, nil, 6, 162 }, { 71000, nil, 16, 496 }, { 71000, nil, 51, 1581 }, { 71001, nil, 20, 820 }, { 71001, nil, 38, 3078 }, { 71001, nil, 35, 1295 }, { 71001, nil, 17, 663 }, { 71001, nil, 15, 525 }, { 71001, nil, 35, 2240 } }, prices = { ["70000|"] = 803, ["70001|"] = 2852, ["70002|"] = 361, ["70003|"] = 1401, ["70004|"] = 716, ["70005|"] = 4593, ["70006|"] = 4543, ["70007|"] = 1013, ["70008|"] = 4735, ["70009|"] = 4289, ["70010|"] = 1559, ["70011|"] = 1444, ["70012|"] = 1581, ["70013|"] = 4330, ["70014|"] = 556, ["70015|"] = 1819, ["70016|"] = 4703, ["70017|"] = 953, ["70018|"] = 3761, ["70019|"] = 1811, ["70020|"] = 2455, ["70021|"] = 2539, ["70022|"] = 3148, ["70023|"] = 2804, ["70024|"] = 1472, ["70025|"] = 1690, ["70026|"] = 3357, ["70027|"] = 4489, ["70028|"] = 1203, ["70029|"] = 2916, ["70030|"] = 524, ["70031|"] = 1740, ["70032|"] = 2830, ["70033|"] = 3019, ["70034|"] = 1553, ["70035|"] = 4226, ["70036|"] = 3035, ["70037|"] = 4886, ["70038|"] = 2194, ["70039|"] = 1927, ["70040|"] = 4853, ["70041|"] = 792, ["70042|"] = 2181, ["70043|"] = 2137, ["70044|"] = 3431, ["70045|"] = 3934, ["70046|"] = 3854, ["70047|"] = 2019, ["70048|"] = 2462, ["70049|"] = 3205, ["70050|"] = 1375, ["70051|"] = 3778, ["70052|"] = 3672, ["70053|"] = 4761, ["70054|"] = 2287, ["70055|"] = 2537, ["70056|"] = 3041, ["70057|"] = 3608, ["70058|"] = 2846, ["70059|"] = 2191, ["71000|"] = 40, ["71001|"] = 95 }, commodity = { [71000] = true, [71001] = true }, stack = { [71000] = 20, [71001] = 20 }, budget = 20000,
			expect = { groups = { { 71001, nil, "commodity", 160, 8621, 6579, 7631, 35 }, { 71000, nil, "commodity", 181, 3908, 3332, 8526, 15 }, { 70008, nil, "item", 1, 1556, 3179, 20430, 1556 }, { 70006, nil, "item", 1, 1464, 3079, 21031, 1464 }, { 70005, nil, "item", 1, 1626, 2967, 18247, 1626 }, { 70040, nil, "item", 1, 2433, 2420, 9946, 2433 }, { 70045, nil, "item", 1, 1631, 2303, 14120, 1631 }, { 70027, nil, "item", 1, 2419, 2070, 8557, 2419 }, { 70057, nil, "item", 1, 1584, 2024, 12777, 1584 }, { 70001, nil, "item", 1, 1003, 1849, 18434, 1003 }, { 70026, nil, "item", 1, 1516, 1841, 12143, 1516 }, { 70033, nil, "item", 1, 1276, 1743, 13659, 1276 }, { 70044, nil, "item", 1, 1741, 1690, 9707, 1741 }, { 70035, nil, "item", 1, 2595, 1631, 6285, 2595 }, { 70032, nil, "item", 1, 1205, 1625, 13485, 1205 }, { 70020, nil, "item", 1, 846, 1609, 19018, 846 }, { 70049, nil, "item", 1, 1605, 1600, 9968, 1605 }, { 70022, nil, "item", 1, 1794, 1354, 7547, 1794 }, { 70009, nil, "item", 1, 2952, 1337, 4529, 2952 }, { 70047, nil, "item", 1, 695, 1324, 19050, 695 }, { 70058, nil, "item", 1, 1568, 1278, 8150, 1568 }, { 70055, nil, "item", 1, 1286, 1251, 9727, 1286 }, { 70048, nil, "item", 1, 1357, 1105, 8142, 1357 }, { 70034, nil, "item", 1, 480, 1073, 22354, 480 }, { 70012, nil, "item", 1, 536, 1045, 19496, 536 }, { 70036, nil, "item", 1, 1990, 1045, 5251, 1990 }, { 70042, nil, "item", 1, 1174, 1007, 8577, 1174 }, { 70051, nil, "item", 1, 2792, 986, 3531, 2792 }, { 70010, nil, "item", 1, 602, 957, 15897, 602 }, { 70046, nil, "item", 1, 2914, 940, 3225, 2914 }, { 70011, nil, "item", 1, 541, 903, 16691, 541 }, { 70019, nil, "item", 1, 923, 888, 9620, 923 }, { 70015, nil, "item", 1, 953, 866, 9087, 953 }, { 70053, nil, "item", 1, 3908, 853, 2182, 3908 }, { 70037, nil, "item", 1, 4070, 816, 2004, 4070 }, { 70029, nil, "item", 1, 2127, 789, 3709, 2127 }, { 70039, nil, "item", 1, 1196, 731, 6112, 1196 }, { 70038, nil, "item", 1, 1476, 718, 4864, 1476 }, { 70023, nil, "item", 1, 2111, 693, 3282, 2111 }, { 70016, nil, "item", 1, 4014, 689, 1716, 4014 }, { 70050, nil, "item", 1, 695, 680, 9784, 695 }, { 70043, nil, "item", 1, 1459, 678, 4647, 1459 }, { 70024, nil, "item", 1, 795, 677, 8515, 795 }, { 70059, nil, "item", 1, 1531, 660, 4310, 1531 }, { 70007, nil, "item", 1, 419, 594, 14176, 419 }, { 70056, nil, "item", 1, 2451, 590, 2407, 2451 }, { 70028, nil, "item", 1, 728, 475, 6524, 728 }, { 70013, nil, "item", 1, 3873, 457, 1179, 3873 }, { 70004, nil, "item", 1, 367, 349, 9509, 367 }, { 70054, nil, "item", 1, 1939, 348, 1794, 1939 }, { 70017, nil, "item", 1, 606, 347, 5726, 606 }, { 70000, nil, "item", 1, 552, 251, 4547, 552 }, { 70041, nil, "item", 1, 599, 193, 3222, 599 }, { 70002, nil, "item", 1, 169, 192, 11360, 169 }, { 70025, nil, "item", 1, 1548, 142, 917, 1548 }, { 70052, nil, "item", 1, 3533, 139, 393, 3533 }, { 70018, nil, "item", 1, 3635, 126, 346, 3635 }, { 70031, nil, "item", 1, 1621, 119, 734, 1621 }, { 70003, nil, "item", 1, 1349, 52, 385, 1349 }, { 70030, nil, "item", 1, 483, 41, 848, 483 }, { 70014, nil, "item", 1, 553, 3, 54, 553 }, { 70021, nil, "item", 1, 2538, 1, 3, 2538 } },
			plan = { n = 198, c = 19994, p = 33299, optimal = true, all = false, picks = { { 71001, nil, 77, 2893, 4422 }, { 71000, nil, 106, 1637, 2603 }, { 70008, nil, 1, 1556, 3179 }, { 70006, nil, 1, 1464, 3079 }, { 70005, nil, 1, 1626, 2967 }, { 70045, nil, 1, 1631, 2303 }, { 70057, nil, 1, 1584, 2024 }, { 70001, nil, 1, 1003, 1849 }, { 70033, nil, 1, 1276, 1743 }, { 70032, nil, 1, 1205, 1625 }, { 70020, nil, 1, 846, 1609 }, { 70047, nil, 1, 695, 1324 }, { 70034, nil, 1, 480, 1073 }, { 70012, nil, 1, 536, 1045 }, { 70010, nil, 1, 602, 957 }, { 70011, nil, 1, 541, 903 }, { 70007, nil, 1, 419, 594 } } } },
		},
		-- The same, 6g.
		{ listings = { { 70000, nil, 1, 552 }, { 70001, nil, 1, 1003 }, { 70002, nil, 1, 169 }, { 70003, nil, 1, 1349 }, { 70004, nil, 1, 367 }, { 70005, nil, 1, 1626 }, { 70006, nil, 1, 1464 }, { 70007, nil, 1, 419 }, { 70008, nil, 1, 1556 }, { 70009, nil, 1, 2952 }, { 70010, nil, 1, 602 }, { 70011, nil, 1, 541 }, { 70012, nil, 1, 536 }, { 70013, nil, 1, 3873 }, { 70014, nil, 1, 553 }, { 70015, nil, 1, 953 }, { 70016, nil, 1, 4014 }, { 70017, nil, 1, 606 }, { 70018, nil, 1, 3635 }, { 70019, nil, 1, 923 }, { 70020, nil, 1, 846 }, { 70021, nil, 1, 2538 }, { 70022, nil, 1, 1794 }, { 70023, nil, 1, 2111 }, { 70024, nil, 1, 795 }, { 70025, nil, 1, 1548 }, { 70026, nil, 1, 1516 }, { 70027, nil, 1, 2419 }, { 70028, nil, 1, 728 }, { 70029, nil, 1, 2127 }, { 70030, nil, 1, 483 }, { 70031, nil, 1, 1621 }, { 70032, nil, 1, 1205 }, { 70033, nil, 1, 1276 }, { 70034, nil, 1, 480 }, { 70035, nil, 1, 2595 }, { 70036, nil, 1, 1990 }, { 70037, nil, 1, 4070 }, { 70038, nil, 1, 1476 }, { 70039, nil, 1, 1196 }, { 70040, nil, 1, 2433 }, { 70041, nil, 1, 599 }, { 70042, nil, 1, 1174 }, { 70043, nil, 1, 1459 }, { 70044, nil, 1, 1741 }, { 70045, nil, 1, 1631 }, { 70046, nil, 1, 2914 }, { 70047, nil, 1, 695 }, { 70048, nil, 1, 1357 }, { 70049, nil, 1, 1605 }, { 70050, nil, 1, 695 }, { 70051, nil, 1, 2792 }, { 70052, nil, 1, 3533 }, { 70053, nil, 1, 3908 }, { 70054, nil, 1, 1939 }, { 70055, nil, 1, 1286 }, { 70056, nil, 1, 2451 }, { 70057, nil, 1, 1584 }, { 70058, nil, 1, 1568 }, { 70059, nil, 1, 1531 }, { 71000, nil, 39, 585 }, { 71000, nil, 20, 300 }, { 71000, nil, 49, 784 }, { 71000, nil, 6, 162 }, { 71000, nil, 16, 496 }, { 71000, nil, 51, 1581 }, { 71001, nil, 20, 820 }, { 71001, nil, 38, 3078 }, { 71001, nil, 35, 1295 }, { 71001, nil, 17, 663 }, { 71001, nil, 15, 525 }, { 71001, nil, 35, 2240 } }, prices = { ["70000|"] = 803, ["70001|"] = 2852, ["70002|"] = 361, ["70003|"] = 1401, ["70004|"] = 716, ["70005|"] = 4593, ["70006|"] = 4543, ["70007|"] = 1013, ["70008|"] = 4735, ["70009|"] = 4289, ["70010|"] = 1559, ["70011|"] = 1444, ["70012|"] = 1581, ["70013|"] = 4330, ["70014|"] = 556, ["70015|"] = 1819, ["70016|"] = 4703, ["70017|"] = 953, ["70018|"] = 3761, ["70019|"] = 1811, ["70020|"] = 2455, ["70021|"] = 2539, ["70022|"] = 3148, ["70023|"] = 2804, ["70024|"] = 1472, ["70025|"] = 1690, ["70026|"] = 3357, ["70027|"] = 4489, ["70028|"] = 1203, ["70029|"] = 2916, ["70030|"] = 524, ["70031|"] = 1740, ["70032|"] = 2830, ["70033|"] = 3019, ["70034|"] = 1553, ["70035|"] = 4226, ["70036|"] = 3035, ["70037|"] = 4886, ["70038|"] = 2194, ["70039|"] = 1927, ["70040|"] = 4853, ["70041|"] = 792, ["70042|"] = 2181, ["70043|"] = 2137, ["70044|"] = 3431, ["70045|"] = 3934, ["70046|"] = 3854, ["70047|"] = 2019, ["70048|"] = 2462, ["70049|"] = 3205, ["70050|"] = 1375, ["70051|"] = 3778, ["70052|"] = 3672, ["70053|"] = 4761, ["70054|"] = 2287, ["70055|"] = 2537, ["70056|"] = 3041, ["70057|"] = 3608, ["70058|"] = 2846, ["70059|"] = 2191, ["71000|"] = 40, ["71001|"] = 95 }, commodity = { [71000] = true, [71001] = true }, stack = { [71000] = 20, [71001] = 20 }, budget = 60000,
			expect = { groups = { { 71001, nil, "commodity", 160, 8621, 6579, 7631, 35 }, { 71000, nil, "commodity", 181, 3908, 3332, 8526, 15 }, { 70008, nil, "item", 1, 1556, 3179, 20430, 1556 }, { 70006, nil, "item", 1, 1464, 3079, 21031, 1464 }, { 70005, nil, "item", 1, 1626, 2967, 18247, 1626 }, { 70040, nil, "item", 1, 2433, 2420, 9946, 2433 }, { 70045, nil, "item", 1, 1631, 2303, 14120, 1631 }, { 70027, nil, "item", 1, 2419, 2070, 8557, 2419 }, { 70057, nil, "item", 1, 1584, 2024, 12777, 1584 }, { 70001, nil, "item", 1, 1003, 1849, 18434, 1003 }, { 70026, nil, "item", 1, 1516, 1841, 12143, 1516 }, { 70033, nil, "item", 1, 1276, 1743, 13659, 1276 }, { 70044, nil, "item", 1, 1741, 1690, 9707, 1741 }, { 70035, nil, "item", 1, 2595, 1631, 6285, 2595 }, { 70032, nil, "item", 1, 1205, 1625, 13485, 1205 }, { 70020, nil, "item", 1, 846, 1609, 19018, 846 }, { 70049, nil, "item", 1, 1605, 1600, 9968, 1605 }, { 70022, nil, "item", 1, 1794, 1354, 7547, 1794 }, { 70009, nil, "item", 1, 2952, 1337, 4529, 2952 }, { 70047, nil, "item", 1, 695, 1324, 19050, 695 }, { 70058, nil, "item", 1, 1568, 1278, 8150, 1568 }, { 70055, nil, "item", 1, 1286, 1251, 9727, 1286 }, { 70048, nil, "item", 1, 1357, 1105, 8142, 1357 }, { 70034, nil, "item", 1, 480, 1073, 22354, 480 }, { 70012, nil, "item", 1, 536, 1045, 19496, 536 }, { 70036, nil, "item", 1, 1990, 1045, 5251, 1990 }, { 70042, nil, "item", 1, 1174, 1007, 8577, 1174 }, { 70051, nil, "item", 1, 2792, 986, 3531, 2792 }, { 70010, nil, "item", 1, 602, 957, 15897, 602 }, { 70046, nil, "item", 1, 2914, 940, 3225, 2914 }, { 70011, nil, "item", 1, 541, 903, 16691, 541 }, { 70019, nil, "item", 1, 923, 888, 9620, 923 }, { 70015, nil, "item", 1, 953, 866, 9087, 953 }, { 70053, nil, "item", 1, 3908, 853, 2182, 3908 }, { 70037, nil, "item", 1, 4070, 816, 2004, 4070 }, { 70029, nil, "item", 1, 2127, 789, 3709, 2127 }, { 70039, nil, "item", 1, 1196, 731, 6112, 1196 }, { 70038, nil, "item", 1, 1476, 718, 4864, 1476 }, { 70023, nil, "item", 1, 2111, 693, 3282, 2111 }, { 70016, nil, "item", 1, 4014, 689, 1716, 4014 }, { 70050, nil, "item", 1, 695, 680, 9784, 695 }, { 70043, nil, "item", 1, 1459, 678, 4647, 1459 }, { 70024, nil, "item", 1, 795, 677, 8515, 795 }, { 70059, nil, "item", 1, 1531, 660, 4310, 1531 }, { 70007, nil, "item", 1, 419, 594, 14176, 419 }, { 70056, nil, "item", 1, 2451, 590, 2407, 2451 }, { 70028, nil, "item", 1, 728, 475, 6524, 728 }, { 70013, nil, "item", 1, 3873, 457, 1179, 3873 }, { 70004, nil, "item", 1, 367, 349, 9509, 367 }, { 70054, nil, "item", 1, 1939, 348, 1794, 1939 }, { 70017, nil, "item", 1, 606, 347, 5726, 606 }, { 70000, nil, "item", 1, 552, 251, 4547, 552 }, { 70041, nil, "item", 1, 599, 193, 3222, 599 }, { 70002, nil, "item", 1, 169, 192, 11360, 169 }, { 70025, nil, "item", 1, 1548, 142, 917, 1548 }, { 70052, nil, "item", 1, 3533, 139, 393, 3533 }, { 70018, nil, "item", 1, 3635, 126, 346, 3635 }, { 70031, nil, "item", 1, 1621, 119, 734, 1621 }, { 70003, nil, "item", 1, 1349, 52, 385, 1349 }, { 70030, nil, "item", 1, 483, 41, 848, 483 }, { 70014, nil, "item", 1, 553, 3, 54, 553 }, { 70021, nil, "item", 1, 2538, 1, 3, 2538 } },
			plan = { n = 270, c = 59993, p = 62584, optimal = true, all = false, picks = { { 71001, nil, 119, 5351, 5954 }, { 71000, nil, 110, 1723, 2677 }, { 70008, nil, 1, 1556, 3179 }, { 70006, nil, 1, 1464, 3079 }, { 70005, nil, 1, 1626, 2967 }, { 70040, nil, 1, 2433, 2420 }, { 70045, nil, 1, 1631, 2303 }, { 70027, nil, 1, 2419, 2070 }, { 70057, nil, 1, 1584, 2024 }, { 70001, nil, 1, 1003, 1849 }, { 70026, nil, 1, 1516, 1841 }, { 70033, nil, 1, 1276, 1743 }, { 70044, nil, 1, 1741, 1690 }, { 70035, nil, 1, 2595, 1631 }, { 70032, nil, 1, 1205, 1625 }, { 70020, nil, 1, 846, 1609 }, { 70049, nil, 1, 1605, 1600 }, { 70022, nil, 1, 1794, 1354 }, { 70009, nil, 1, 2952, 1337 }, { 70047, nil, 1, 695, 1324 }, { 70058, nil, 1, 1568, 1278 }, { 70055, nil, 1, 1286, 1251 }, { 70048, nil, 1, 1357, 1105 }, { 70034, nil, 1, 480, 1073 }, { 70012, nil, 1, 536, 1045 }, { 70036, nil, 1, 1990, 1045 }, { 70042, nil, 1, 1174, 1007 }, { 70010, nil, 1, 602, 957 }, { 70011, nil, 1, 541, 903 }, { 70019, nil, 1, 923, 888 }, { 70015, nil, 1, 953, 866 }, { 70029, nil, 1, 2127, 789 }, { 70039, nil, 1, 1196, 731 }, { 70038, nil, 1, 1476, 718 }, { 70050, nil, 1, 695, 680 }, { 70043, nil, 1, 1459, 678 }, { 70024, nil, 1, 795, 677 }, { 70059, nil, 1, 1531, 660 }, { 70007, nil, 1, 419, 594 }, { 70028, nil, 1, 728, 475 }, { 70004, nil, 1, 367, 349 }, { 70017, nil, 1, 606, 347 }, { 70002, nil, 1, 169, 192 } } } },
		},
		-- The same, 2g, the search stopped after 40 steps: the best found, said not to be the most.
		{ listings = { { 70000, nil, 1, 552 }, { 70001, nil, 1, 1003 }, { 70002, nil, 1, 169 }, { 70003, nil, 1, 1349 }, { 70004, nil, 1, 367 }, { 70005, nil, 1, 1626 }, { 70006, nil, 1, 1464 }, { 70007, nil, 1, 419 }, { 70008, nil, 1, 1556 }, { 70009, nil, 1, 2952 }, { 70010, nil, 1, 602 }, { 70011, nil, 1, 541 }, { 70012, nil, 1, 536 }, { 70013, nil, 1, 3873 }, { 70014, nil, 1, 553 }, { 70015, nil, 1, 953 }, { 70016, nil, 1, 4014 }, { 70017, nil, 1, 606 }, { 70018, nil, 1, 3635 }, { 70019, nil, 1, 923 }, { 70020, nil, 1, 846 }, { 70021, nil, 1, 2538 }, { 70022, nil, 1, 1794 }, { 70023, nil, 1, 2111 }, { 70024, nil, 1, 795 }, { 70025, nil, 1, 1548 }, { 70026, nil, 1, 1516 }, { 70027, nil, 1, 2419 }, { 70028, nil, 1, 728 }, { 70029, nil, 1, 2127 }, { 70030, nil, 1, 483 }, { 70031, nil, 1, 1621 }, { 70032, nil, 1, 1205 }, { 70033, nil, 1, 1276 }, { 70034, nil, 1, 480 }, { 70035, nil, 1, 2595 }, { 70036, nil, 1, 1990 }, { 70037, nil, 1, 4070 }, { 70038, nil, 1, 1476 }, { 70039, nil, 1, 1196 }, { 70040, nil, 1, 2433 }, { 70041, nil, 1, 599 }, { 70042, nil, 1, 1174 }, { 70043, nil, 1, 1459 }, { 70044, nil, 1, 1741 }, { 70045, nil, 1, 1631 }, { 70046, nil, 1, 2914 }, { 70047, nil, 1, 695 }, { 70048, nil, 1, 1357 }, { 70049, nil, 1, 1605 }, { 70050, nil, 1, 695 }, { 70051, nil, 1, 2792 }, { 70052, nil, 1, 3533 }, { 70053, nil, 1, 3908 }, { 70054, nil, 1, 1939 }, { 70055, nil, 1, 1286 }, { 70056, nil, 1, 2451 }, { 70057, nil, 1, 1584 }, { 70058, nil, 1, 1568 }, { 70059, nil, 1, 1531 }, { 71000, nil, 39, 585 }, { 71000, nil, 20, 300 }, { 71000, nil, 49, 784 }, { 71000, nil, 6, 162 }, { 71000, nil, 16, 496 }, { 71000, nil, 51, 1581 }, { 71001, nil, 20, 820 }, { 71001, nil, 38, 3078 }, { 71001, nil, 35, 1295 }, { 71001, nil, 17, 663 }, { 71001, nil, 15, 525 }, { 71001, nil, 35, 2240 } }, prices = { ["70000|"] = 803, ["70001|"] = 2852, ["70002|"] = 361, ["70003|"] = 1401, ["70004|"] = 716, ["70005|"] = 4593, ["70006|"] = 4543, ["70007|"] = 1013, ["70008|"] = 4735, ["70009|"] = 4289, ["70010|"] = 1559, ["70011|"] = 1444, ["70012|"] = 1581, ["70013|"] = 4330, ["70014|"] = 556, ["70015|"] = 1819, ["70016|"] = 4703, ["70017|"] = 953, ["70018|"] = 3761, ["70019|"] = 1811, ["70020|"] = 2455, ["70021|"] = 2539, ["70022|"] = 3148, ["70023|"] = 2804, ["70024|"] = 1472, ["70025|"] = 1690, ["70026|"] = 3357, ["70027|"] = 4489, ["70028|"] = 1203, ["70029|"] = 2916, ["70030|"] = 524, ["70031|"] = 1740, ["70032|"] = 2830, ["70033|"] = 3019, ["70034|"] = 1553, ["70035|"] = 4226, ["70036|"] = 3035, ["70037|"] = 4886, ["70038|"] = 2194, ["70039|"] = 1927, ["70040|"] = 4853, ["70041|"] = 792, ["70042|"] = 2181, ["70043|"] = 2137, ["70044|"] = 3431, ["70045|"] = 3934, ["70046|"] = 3854, ["70047|"] = 2019, ["70048|"] = 2462, ["70049|"] = 3205, ["70050|"] = 1375, ["70051|"] = 3778, ["70052|"] = 3672, ["70053|"] = 4761, ["70054|"] = 2287, ["70055|"] = 2537, ["70056|"] = 3041, ["70057|"] = 3608, ["70058|"] = 2846, ["70059|"] = 2191, ["71000|"] = 40, ["71001|"] = 95 }, commodity = { [71000] = true, [71001] = true }, stack = { [71000] = 20, [71001] = 20 }, budget = 20000, nodes = 40,
			expect = { groups = { { 71001, nil, "commodity", 160, 8621, 6579, 7631, 35 }, { 71000, nil, "commodity", 181, 3908, 3332, 8526, 15 }, { 70008, nil, "item", 1, 1556, 3179, 20430, 1556 }, { 70006, nil, "item", 1, 1464, 3079, 21031, 1464 }, { 70005, nil, "item", 1, 1626, 2967, 18247, 1626 }, { 70040, nil, "item", 1, 2433, 2420, 9946, 2433 }, { 70045, nil, "item", 1, 1631, 2303, 14120, 1631 }, { 70027, nil, "item", 1, 2419, 2070, 8557, 2419 }, { 70057, nil, "item", 1, 1584, 2024, 12777, 1584 }, { 70001, nil, "item", 1, 1003, 1849, 18434, 1003 }, { 70026, nil, "item", 1, 1516, 1841, 12143, 1516 }, { 70033, nil, "item", 1, 1276, 1743, 13659, 1276 }, { 70044, nil, "item", 1, 1741, 1690, 9707, 1741 }, { 70035, nil, "item", 1, 2595, 1631, 6285, 2595 }, { 70032, nil, "item", 1, 1205, 1625, 13485, 1205 }, { 70020, nil, "item", 1, 846, 1609, 19018, 846 }, { 70049, nil, "item", 1, 1605, 1600, 9968, 1605 }, { 70022, nil, "item", 1, 1794, 1354, 7547, 1794 }, { 70009, nil, "item", 1, 2952, 1337, 4529, 2952 }, { 70047, nil, "item", 1, 695, 1324, 19050, 695 }, { 70058, nil, "item", 1, 1568, 1278, 8150, 1568 }, { 70055, nil, "item", 1, 1286, 1251, 9727, 1286 }, { 70048, nil, "item", 1, 1357, 1105, 8142, 1357 }, { 70034, nil, "item", 1, 480, 1073, 22354, 480 }, { 70012, nil, "item", 1, 536, 1045, 19496, 536 }, { 70036, nil, "item", 1, 1990, 1045, 5251, 1990 }, { 70042, nil, "item", 1, 1174, 1007, 8577, 1174 }, { 70051, nil, "item", 1, 2792, 986, 3531, 2792 }, { 70010, nil, "item", 1, 602, 957, 15897, 602 }, { 70046, nil, "item", 1, 2914, 940, 3225, 2914 }, { 70011, nil, "item", 1, 541, 903, 16691, 541 }, { 70019, nil, "item", 1, 923, 888, 9620, 923 }, { 70015, nil, "item", 1, 953, 866, 9087, 953 }, { 70053, nil, "item", 1, 3908, 853, 2182, 3908 }, { 70037, nil, "item", 1, 4070, 816, 2004, 4070 }, { 70029, nil, "item", 1, 2127, 789, 3709, 2127 }, { 70039, nil, "item", 1, 1196, 731, 6112, 1196 }, { 70038, nil, "item", 1, 1476, 718, 4864, 1476 }, { 70023, nil, "item", 1, 2111, 693, 3282, 2111 }, { 70016, nil, "item", 1, 4014, 689, 1716, 4014 }, { 70050, nil, "item", 1, 695, 680, 9784, 695 }, { 70043, nil, "item", 1, 1459, 678, 4647, 1459 }, { 70024, nil, "item", 1, 795, 677, 8515, 795 }, { 70059, nil, "item", 1, 1531, 660, 4310, 1531 }, { 70007, nil, "item", 1, 419, 594, 14176, 419 }, { 70056, nil, "item", 1, 2451, 590, 2407, 2451 }, { 70028, nil, "item", 1, 728, 475, 6524, 728 }, { 70013, nil, "item", 1, 3873, 457, 1179, 3873 }, { 70004, nil, "item", 1, 367, 349, 9509, 367 }, { 70054, nil, "item", 1, 1939, 348, 1794, 1939 }, { 70017, nil, "item", 1, 606, 347, 5726, 606 }, { 70000, nil, "item", 1, 552, 251, 4547, 552 }, { 70041, nil, "item", 1, 599, 193, 3222, 599 }, { 70002, nil, "item", 1, 169, 192, 11360, 169 }, { 70025, nil, "item", 1, 1548, 142, 917, 1548 }, { 70052, nil, "item", 1, 3533, 139, 393, 3533 }, { 70018, nil, "item", 1, 3635, 126, 346, 3635 }, { 70031, nil, "item", 1, 1621, 119, 734, 1621 }, { 70003, nil, "item", 1, 1349, 52, 385, 1349 }, { 70030, nil, "item", 1, 483, 41, 848, 483 }, { 70014, nil, "item", 1, 553, 3, 54, 553 }, { 70021, nil, "item", 1, 2538, 1, 3, 2538 } },
			plan = { n = 217, c = 19989, p = 32867, optimal = false, all = false, picks = { { 71001, nil, 90, 3495, 5055 }, { 71000, nil, 111, 1750, 2690 }, { 70008, nil, 1, 1556, 3179 }, { 70006, nil, 1, 1464, 3079 }, { 70005, nil, 1, 1626, 2967 }, { 70045, nil, 1, 1631, 2303 }, { 70001, nil, 1, 1003, 1849 }, { 70033, nil, 1, 1276, 1743 }, { 70032, nil, 1, 1205, 1625 }, { 70020, nil, 1, 846, 1609 }, { 70047, nil, 1, 695, 1324 }, { 70034, nil, 1, 480, 1073 }, { 70012, nil, 1, 536, 1045 }, { 70010, nil, 1, 602, 957 }, { 70011, nil, 1, 541, 903 }, { 70050, nil, 1, 695, 680 }, { 70007, nil, 1, 419, 594 }, { 70002, nil, 1, 169, 192 } } } },
		},
	},
	-- The price level after a hotfix that moved prices overnight
	-- (data/hotfixes.json; addon/AzerothCapital/HotfixData.lua): an item it
	-- moved counts only its days from the day after the hotfix (the day itself
	-- mixes the two levels), and has no usual price until three of them; the
	-- player reads why while the week still reaches back before it.
	-- capital-core hotfix.rs `Regimes` and `note_text` with stats.rs
	-- `median_of_days`, History.lua `H.LevelFrom`, `H.Usual` and `H.LevelNote`.
	-- `today` and the days: UTC days since 1970-01-01 (20804 is 17 December
	-- 2026); `days`: { day, market value } within the last week; `class` and
	-- `subclass`: the game's numbers, nil when unknown; `region` nil: unknown;
	-- `from`: the first day counted, nil when no hotfix moved the item;
	-- `usual` nil: none; `it`, `en` nil: no line.
	regime = {
		-- Dreamfoil two days after the herbs doubled: two days of the new level.
		{ item = 13463, class = 7, subclass = 9, region = "eu", today = 20806,
			days = { { 20800, 7600 }, { 20801, 7700 }, { 20802, 7750 }, { 20803, 7400 }, { 20804, 7400 }, { 20805, 5000 }, { 20806, 3800 } },
			from = 20805, en = "New price level since 17 Dec (game update: twice the herbs per node)", it = "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: erbe raddoppiate per nodo)" },
		-- A day later: three days, their median.
		{ item = 13463, class = 7, subclass = 9, region = "eu", today = 20807,
			days = { { 20801, 7700 }, { 20802, 7750 }, { 20803, 7400 }, { 20804, 7400 }, { 20805, 5000 }, { 20806, 3800 }, { 20807, 3700 } },
			from = 20805, usual = 3800, en = "New price level since 17 Dec (game update: twice the herbs per node)", it = "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: erbe raddoppiate per nodo)" },
		-- Between the two hotfixes: fewer needed per flask since the 11th.
		{ item = 13463, class = 7, subclass = 9, region = "eu", today = 20803,
			days = { { 20797, 7500 }, { 20798, 7550 }, { 20799, 7600 }, { 20800, 7700 }, { 20801, 7750 }, { 20802, 7400 }, { 20803, 7650 } },
			from = 20799, usual = 7650, en = "New price level since 11 Dec (game update: fewer needed per flask)", it = "Nuovo livello di prezzo dall'11 dic (aggiornamento del gioco: ne servono meno per fiaschetta)" },
		-- On the hotfix's day: nothing counts yet.
		{ item = 13463, class = 7, subclass = 9, region = "us", today = 20804,
			days = { { 20798, 7500 }, { 20799, 7600 }, { 20800, 7700 }, { 20801, 7750 }, { 20802, 7400 }, { 20803, 7650 }, { 20804, 7300 } },
			from = 20805, en = "New price level since 17 Dec (game update: twice the herbs per node)", it = "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: erbe raddoppiate per nodo)" },
		-- A region unknown: every hotfix counts.
		{ item = 13463, class = 7, subclass = 9, today = 20807,
			days = { { 20801, 7700 }, { 20802, 7750 }, { 20803, 7400 }, { 20804, 7400 }, { 20805, 5000 }, { 20806, 3800 }, { 20807, 3700 } },
			from = 20805, usual = 3800, en = "New price level since 17 Dec (game update: twice the herbs per node)", it = "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: erbe raddoppiate per nodo)" },
		-- Wildvine: a herb, but it comes from creatures, not nodes.
		{ item = 8153, class = 7, subclass = 9, region = "eu", today = 20806,
			days = { { 20800, 1000 }, { 20801, 1010 }, { 20802, 990 }, { 20803, 1005 }, { 20804, 1000 }, { 20805, 1240 }, { 20806, 1250 } },
			usual = 1005 },
		-- Black Lotus: scarce, not doubled, but now a bonus in the high-level herbs.
		{ item = 13468, class = 7, subclass = 9, region = "eu", today = 20807,
			days = { { 20801, 170000 }, { 20802, 175000 }, { 20803, 178000 }, { 20804, 176000 }, { 20805, 123000 }, { 20806, 98000 }, { 20807, 99000 } },
			from = 20805, usual = 99000, en = "New price level since 17 Dec (game update: bonus Black Lotus in high-level herbs)", it = "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: Loto Nero in più dalle erbe di alto livello)" },
		-- Flask of the Titans: listed on the 11th and on the 17th (made from the herbs); the latest counts.
		{ item = 13510, class = 0, subclass = 3, region = "eu", today = 20806,
			days = { { 20800, 340000 }, { 20801, 342000 }, { 20802, 349000 }, { 20803, 338000 }, { 20804, 337000 }, { 20805, 246000 }, { 20806, 199000 } },
			from = 20805, en = "New price level since 17 Dec (game update: its herbs doubled per node)", it = "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: le sue erbe raddoppiate per nodo)" },
		-- Malleable Essence of Nature: the 11th's, a week on (no line any more).
		{ item = 274030, class = 7, subclass = 12, region = "eu", today = 20806,
			days = { { 20800, 50000 }, { 20801, 52000 }, { 20802, 51000 }, { 20803, 49000 }, { 20804, 35000 }, { 20805, 36000 }, { 20806, 34000 } },
			from = 20799, usual = 49000 },
		-- A mana potion: creatures drop them twice as often.
		{ item = 2455, class = 0, subclass = 1, region = "kr", today = 20807,
			days = { { 20801, 30 }, { 20802, 31 }, { 20803, 29 }, { 20804, 30 }, { 20805, 31 }, { 20806, 29 }, { 20807, 28 } },
			from = 20805, usual = 29, en = "New price level since 17 Dec (game update: mana potions drop twice as often)", it = "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: pozioni di mana lasciate il doppio)" },
		-- A herb whose class is not known and that no hotfix lists: as before.
		{ item = 785, region = "eu", today = 20806,
			days = { { 20800, 40 }, { 20801, 41 }, { 20802, 39 }, { 20803, 42 }, { 20804, 40 }, { 20805, 22 }, { 20806, 21 } },
			usual = 40 },
		-- Thorium Bar: no hotfix moved it.
		{ item = 12359, class = 7, subclass = 7, region = "eu", today = 20806,
			days = { { 20800, 1446 }, { 20801, 1450 }, { 20802, 1440 }, { 20803, 1460 }, { 20804, 1455 }, { 20805, 1448 }, { 20806, 1452 } },
			usual = 1450 },
	},
	-- A market reset (capital-core anomaly.rs `reset`, Anomaly.lua `A.Rule`
	-- and `A.Text`): the usual price (nil: none), whether a hotfix moved the
	-- item lately, its book's cheapest levels { price, units } and units on
	-- sale, whether it sells in stacks (nil: unknown), the latest scan's time,
	-- the last scan with the old market (`normal`), when the wall was first
	-- seen (`since`, kept), units sold at the new level and the seconds
	-- they were seen over. Expected: nothing (no `state`), or the state, the
	-- wall, its units, since when (`from`), the units a day and the most at
	-- once, the line in both languages.
	reset = {
		-- Fire Oil at eu-rp-alliance, 19 December 2026: the whole book a player read, five hours after 237 units stood at 29c. Asked only.
		{ usual = 29, levels = { { 1811, 112 }, { 1911, 187 }, { 1999, 30 }, { 2000, 56 } }, total = 385, commodity = true, now = 1797656400, normal = 1797638400, state = "asked", wall = 1811, units = 385, from = 1797656400, cap = 1, per_day = 0, it = "Mercato ripreso: tutta l'offerta da 18s 11c, di solito 29c. Nessuna vendita vista al nuovo prezzo.", en = "Market reset: the whole offer from 18s 11c, usually 29c. No sale seen at the new price." },
		-- The same at 04:26: the 112 at 18s 11c gone, the wall from 19s 11c.
		{ usual = 29, levels = { { 1911, 187 }, { 1999, 30 }, { 2000, 76 } }, total = 293, commodity = true, now = 1797656400, normal = 1797638400, state = "asked", wall = 1911, units = 293, from = 1797656400, cap = 1, per_day = 0, it = "Mercato ripreso: tutta l'offerta da 19s 11c, di solito 29c. Nessuna vendita vista al nuovo prezzo.", en = "Market reset: the whole offer from 19s 11c, usually 29c. No sale seen at the new price." },
		-- Kept since the wall appeared: 24 gone from it in six hours. Selling, a quarter of them at once (the hours are not stretched to a day).
		{ usual = 29, levels = { { 1911, 187 }, { 1999, 30 }, { 2000, 76 } }, total = 293, commodity = true, now = 1797656400, since = 1797634800, sold = 24, secs = 21600, state = "selling", wall = 1911, units = 293, from = 1797634800, cap = 6, per_day = 24, it = "Mercato ripreso: tutta l'offerta da 19s 11c, di solito 29c. Venduti 24 al nuovo prezzo in 6 h.", en = "Market reset: the whole offer from 19s 11c, usually 29c. 24 sold at the new price in 6 h." },
		-- Three days on: 300 sold, 100 a day.
		{ usual = 29, levels = { { 1911, 187 }, { 1999, 30 }, { 2000, 76 } }, total = 293, commodity = true, now = 1797656400, since = 1797397200, sold = 300, secs = 259200, state = "selling", wall = 1911, units = 293, from = 1797397200, cap = 25, per_day = 100, it = "Mercato ripreso: tutta l'offerta da 19s 11c, di solito 29c. Venduti 300 al nuovo prezzo in 3 giorni.", en = "Market reset: the whole offer from 19s 11c, usually 29c. 300 sold at the new price in 3 days." },
		-- A week to the second: still said.
		{ usual = 29, levels = { { 1911, 187 }, { 1999, 30 }, { 2000, 76 } }, total = 293, commodity = true, now = 1797656400, since = 1797051600, state = "asked", wall = 1911, units = 293, from = 1797051600, cap = 1, per_day = 0, it = "Mercato ripreso: tutta l'offerta da 19s 11c, di solito 29c. Nessuna vendita vista al nuovo prezzo.", en = "Market reset: the whole offer from 19s 11c, usually 29c. No sale seen at the new price." },
		-- A second more: the new normal.
		{ usual = 29, levels = { { 1911, 187 }, { 1999, 30 }, { 2000, 76 } }, total = 293, commodity = true, now = 1797656400, since = 1797051599, },
		-- A hotfix moved its level lately: never a reset.
		{ usual = 29, moved = true, levels = { { 1811, 112 }, { 1911, 187 }, { 1999, 30 }, { 2000, 56 } }, total = 385, commodity = true, now = 1797656400, normal = 1797638400, },
		-- No usual price.
		{ levels = { { 1811, 112 }, { 1911, 187 }, { 1999, 30 }, { 2000, 56 } }, total = 385, commodity = true, now = 1797656400, normal = 1797638400, },
		-- Under three times the usual price.
		{ usual = 29, levels = { { 80, 385 } }, total = 385, commodity = true, now = 1797656400, normal = 1797638400, },
		-- Crumbs: 2c at 40c, under 50c above the usual price.
		{ usual = 2, levels = { { 40, 385 } }, total = 385, commodity = true, now = 1797656400, normal = 1797638400, },
		-- Thirty units still under twice the usual price.
		{ usual = 29, levels = { { 50, 30 }, { 1811, 385 } }, total = 415, commodity = true, now = 1797656400, normal = 1797638400, },
		-- A rare item: its one listing far above the usual price.
		{ usual = 5000, levels = { { 90000, 1 } }, total = 1, commodity = false, now = 1797656400, normal = 1797638400, },
		-- Nineteen units: one seller's lot, not the market.
		{ usual = 29, levels = { { 1811, 19 } }, total = 19, commodity = true, now = 1797656400, normal = 1797638400, },
		-- The old market last seen 48 hours and a second ago: not new.
		{ usual = 29, levels = { { 1811, 112 }, { 1911, 187 }, { 1999, 30 }, { 2000, 56 } }, total = 385, commodity = true, now = 1797656400, normal = 1797483599, },
		-- Never seen at the old market.
		{ usual = 29, levels = { { 1811, 112 }, { 1911, 187 }, { 1999, 30 }, { 2000, 56 } }, total = 385, commodity = true, now = 1797656400, },
		-- One unit at 70c (between twice and three times 29c) under the wall: bait, skipped.
		{ usual = 29, levels = { { 70, 1 }, { 1811, 384 } }, total = 385, commodity = true, now = 1797656400, normal = 1797638400, state = "asked", wall = 1811, units = 384, from = 1797656400, cap = 1, per_day = 0, it = "Mercato ripreso: tutta l'offerta da 18s 11c, di solito 29c. Nessuna vendita vista al nuovo prezzo.", en = "Market reset: the whole offer from 18s 11c, usually 29c. No sale seen at the new price." },
		-- Gear (sold one by one): 21 % under the real price is no bait.
		{ usual = 300, levels = { { 950, 1 }, { 1200, 40 } }, total = 41, commodity = false, now = 1797656400, normal = 1797652800, state = "asked", wall = 950, units = 41, from = 1797656400, cap = 1, per_day = 0, it = "Mercato ripreso: tutta l'offerta da 9s 50c, di solito 3s. Nessuna vendita vista al nuovo prezzo.", en = "Market reset: the whole offer from 9s 50c, usually 3s. No sale seen at the new price." },
		-- The same book of goods in stacks: 21 % under is bait (its unit still counts at the new level).
		{ usual = 300, levels = { { 950, 1 }, { 1200, 40 } }, total = 41, commodity = true, now = 1797656400, normal = 1797652800, state = "asked", wall = 1200, units = 41, from = 1797656400, cap = 1, per_day = 0, it = "Mercato ripreso: tutta l'offerta da 12s, di solito 3s. Nessuna vendita vista al nuovo prezzo.", en = "Market reset: the whole offer from 12s, usually 3s. No sale seen at the new price." },
		-- Only the cheapest levels kept: the other units count at the new level.
		{ usual = 29, levels = { { 1811, 5 }, { 1900, 5 } }, total = 385, now = 1797656400, normal = 1797638400, state = "asked", wall = 1811, units = 385, from = 1797656400, cap = 1, per_day = 0, it = "Mercato ripreso: tutta l'offerta da 18s 11c, di solito 29c. Nessuna vendita vista al nuovo prezzo.", en = "Market reset: the whole offer from 18s 11c, usually 29c. No sale seen at the new price." },
		-- Every threshold met to the copper and the unit: three times 25c is 75c, 50c above it, 20 units.
		{ usual = 25, levels = { { 75, 20 } }, total = 20, commodity = true, now = 1797656400, normal = 1797483600, state = "asked", wall = 75, units = 20, from = 1797656400, cap = 1, per_day = 0, it = "Mercato ripreso: tutta l'offerta da 75c, di solito 25c. Nessuna vendita vista al nuovo prezzo.", en = "Market reset: the whole offer from 75c, usually 25c. No sale seen at the new price." },
		-- A unit of gold: 1g 20s 45c is said as the game says it.
		{ usual = 3000, levels = { { 12045, 60 } }, total = 60, commodity = true, now = 1797656400, since = 1797649200, sold = 3, secs = 7200, state = "selling", wall = 12045, units = 60, from = 1797649200, cap = 1, per_day = 3, it = "Mercato ripreso: tutta l'offerta da 1g 20s, di solito 30s. Venduti 3 al nuovo prezzo in 2 h.", en = "Market reset: the whole offer from 1g 20s, usually 30s. 3 sold at the new price in 2 h." },
	},
	-- The player's own sales beside a reset: units and the net a unit.
	reset_own = {
		{ units = 87, net = 42, it = "Le tue vendite: 87 a 42c nette l'una.", en = "Your own sales: 87 at 42c net each." },
		{ units = 3, net = 12045, it = "Le tue vendite: 3 a 1g 20s nette l'una.", en = "Your own sales: 3 at 1g 20s net each." },
	},
	-- Personal rates: the player's own cases (the addon's lines, `cases`)
	-- against what the market says now (`sale`, `gold`, `revenue`, `hours`,
	-- `gold_hour`), for a kind of advice (`strategy`) and an item (`key`),
	-- at 1797465600. capital-core learn.rs `personal` and `adjust`, the
	-- engine's learn.rs `reason_text` (read by its tests); Learn.lua
	-- `L.Personal`, `L.Adjust` and `L.Text` (addon/tests/test_parity.lua).
	-- `p_*`: the personal sell-through, price factor, time factor and gold
	-- an hour (nil where the measure does not apply), `u_*` whether the
	-- player's cases moved it; the reason (`code`, `n`, `pct`, `rgold`,
	-- `item`); the kind's cases (`kind_cases`) and skips; the market's
	-- figures moved (`a_*`, `moved`); the reason's words (`it`, `en`).
	personal = {
		-- Three auctions of an item expired: the chance falls, the reason says so.
		{ strategy = "sell", key = "2447", sale = 0.8, gold = 5000, p_sale = 0.533333333333, u_sale = true, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "expired", n = 3, pct = 0, rgold = 0, item = true, kind_cases = 3, skipped = 0, a_gold = 5000, a_sale = 0.533333333333, a_expected = 2666.666666666667, moved = true, it = "perché le tue ultime 3 aste di questo oggetto sono scadute", en = "because your last 3 auctions of this item expired",
		  cases = { "sell:2447:1797462000:e:5000::1440:600:", "sell:2447:1797458400:e:5000::1440:600:", "sell:2447:1797454800:e:5000::1440:600:" } },
		-- Five sold within a day.
		{ strategy = "craft", key = "7076", sale = 0.5, gold = 1000, revenue = 3000, p_sale = 0.727272727273, u_sale = true, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "sold_within_day", n = 5, pct = 0, rgold = 0, item = true, kind_cases = 5, skipped = 0, a_gold = 1000, a_sale = 0.727272727273, a_expected = 727.272727272727, moved = true, it = "perché le tue ultime 5 aste di questo oggetto sono state vendute entro un giorno", en = "because your last 5 auctions of this item sold within a day",
		  cases = { "craft:7076:1797447600:s:::600::", "craft:7076:1797429600:s:::500::", "craft:7076:1797411600:s:::400::", "craft:7076:1797393600:s:::300::", "craft:7076:1797375600:s:::200::" } },
		-- An item with one case rests on its kind's five (80 %: the Italian article elided).
		{ strategy = "craft", key = "200", sale = 0.5, gold = 1000, p_sale = 0.636363636364, u_sale = true, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "share", n = 5, pct = 80, rgold = 0, item = false, kind_cases = 5, skipped = 0, a_gold = 1000, a_sale = 0.636363636364, a_expected = 636.363636363636, moved = true, it = "perché l'80% delle tue ultime 5 aste di oggetti creati da te è stato venduto", en = "because 80% of your last 5 auctions of goods you crafted sold",
		  cases = { "craft:100:1797462000:s:::60::", "craft:100:1797458400:s:::60::", "craft:100:1797454800:s:::60::", "craft:100:1797451200:s:::60::", "craft:200:1797462000:e:::::" } },
		-- Sold, slower than a day.
		{ strategy = "craft", key = "7076", sale = 0.5, p_sale = 0.7, u_sale = true, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "sold", n = 4, pct = 0, rgold = 0, item = true, kind_cases = 4, skipped = 0, a_sale = 0.7, moved = true, it = "perché le tue ultime 4 aste di questo oggetto sono state vendute", en = "because your last 4 auctions of this item sold",
		  cases = { "craft:7076:1797357600:s:::2000::", "craft:7076:1797249600:s:::2000::", "craft:7076:1797141600:s:::2000::", "craft:7076:1797033600:s:::2000::" } },
		-- Mixed: the share, a cancellation left out.
		{ strategy = "deal", key = "8846", sale = 0.9, gold = 2000, p_sale = 0.671428571429, u_sale = true, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "share", n = 8, pct = 50, rgold = 0, item = true, kind_cases = 9, skipped = 0, a_gold = 2000, a_sale = 0.671428571429, a_expected = 1342.857142857143, moved = true, it = "perché il 50% delle tue ultime 8 aste di questo oggetto è stato venduto", en = "because 50% of your last 8 auctions of this item sold",
		  cases = { "deal:8846:1797462000:e:::::", "deal:8846:1797458400:s:::100::", "deal:8846:1797454800:e:::::", "deal:8846:1797451200:s:::100::", "deal:8846:1797447600:e:::::", "deal:8846:1797444000:s:::100::", "deal:8846:1797440400:e:::::", "deal:8846:1797436800:s:::100::", "deal:8846:1797465600:c:::::" } },
		-- Two cases: few, the market holds.
		{ strategy = "sell", key = "2447", sale = 0.8, gold = 5000, p_sale = 0.8, u_sale = false, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "few", n = 2, pct = 0, rgold = 0, item = false, kind_cases = 2, skipped = 0, a_gold = 5000, a_sale = 0.8, a_expected = 4000, moved = false, it = "ancora pochi tuoi risultati (2): vale la stima del mercato", en = "still few results of yours (2): the market's estimate holds",
		  cases = { "sell:2447:1797462000:e:::::", "sell:2447:1797458400:e:::::" } },
		-- No case at all.
		{ strategy = "craft", key = "7076", sale = 0.8, gold = 1000, p_sale = 0.8, u_sale = false, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "none", n = 0, pct = 0, rgold = 0, item = false, kind_cases = 0, skipped = 0, a_gold = 1000, a_sale = 0.8, a_expected = 800, moved = false, it = "nessun tuo risultato ancora: vale la stima del mercato", en = "no results of yours yet: the market's estimate holds",
		  cases = {} },
		-- In line with the market.
		{ strategy = "sell", key = "1", sale = 0.5, gold = 100, p_sale = 0.5, u_sale = true, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "in_line", n = 10, pct = 0, rgold = 0, item = false, kind_cases = 10, skipped = 0, a_gold = 100, a_sale = 0.5, a_expected = 50, moved = false, it = "i tuoi ultimi 10 risultati sono in linea con la stima del mercato", en = "your last 10 results are in line with the market's estimate",
		  cases = { "sell:1:1797357600:e:::::", "sell:1:1797249600:s:::2000::", "sell:1:1797141600:e:::::", "sell:1:1797033600:s:::2000::", "sell:1:1796925600:e:::::", "sell:1:1796817600:s:::2000::", "sell:1:1796709600:e:::::", "sell:1:1796601600:s:::2000::", "sell:1:1796493600:e:::::", "sell:1:1796385600:s:::2000::" } },
		-- Sales fetched less than expected: the gold moves on the sale it rests on.
		{ strategy = "craft", key = "1", sale = 1, gold = 2000, revenue = 10000, p_sale = 1, u_sale = true, p_price = 0.9, u_price = true, p_hours = 1, u_hours = false, code = "price_less", n = 10, pct = 20, rgold = 0, item = true, kind_cases = 10, skipped = 0, a_gold = 1000, a_sale = 1, a_expected = 1000, moved = true, it = "perché le tue ultime 10 vendite di questo oggetto hanno reso il 20% in meno del previsto", en = "because your last 10 sales of this item fetched 20% less than expected",
		  cases = { "craft:1:1797462000:s:10000:8000:30::", "craft:1:1797458400:s:10000:8000:30::", "craft:1:1797454800:s:10000:8000:30::", "craft:1:1797451200:s:10000:8000:30::", "craft:1:1797447600:s:10000:8000:30::", "craft:1:1797444000:s:10000:8000:30::", "craft:1:1797440400:s:10000:8000:30::", "craft:1:1797436800:s:10000:8000:30::", "craft:1:1797433200:s:10000:8000:30::", "craft:1:1797429600:s:10000:8000:30::" } },
		-- Vendor flips made more.
		{ strategy = "vendor", sale = 1, gold = 1000, p_price = 1.15, u_price = true, code = "price_more", n = 10, pct = 30, rgold = 0, item = false, kind_cases = 10, skipped = 0, a_gold = 1150, a_sale = 1, a_expected = 1150, moved = true, it = "perché i tuoi ultimi 10 affari col mercante hanno reso il 30% in più del previsto", en = "because your last 10 vendor flips made 30% more than expected",
		  cases = { "vendor:4306:1797462000:d:1000:1300:::", "vendor:4306:1797458400:d:1000:1300:::", "vendor:4306:1797454800:d:1000:1300:::", "vendor:4306:1797451200:d:1000:1300:::", "vendor:4306:1797447600:d:1000:1300:::", "vendor:4306:1797444000:d:1000:1300:::", "vendor:4306:1797440400:d:1000:1300:::", "vendor:4306:1797436800:d:1000:1300:::", "vendor:4306:1797433200:d:1000:1300:::", "vendor:4306:1797429600:d:1000:1300:::" } },
		-- Services brought less.
		{ strategy = "service", key = "13890", gold = 5000, p_price = 0.933333333333, u_price = true, code = "price_less", n = 5, pct = 20, rgold = 0, item = true, kind_cases = 5, skipped = 0, a_gold = 4667, a_expected = 2333.5, moved = true, it = "perché i tuoi ultimi 5 servizi di incantamento hanno reso il 20% in meno del previsto", en = "because your last 5 enchanting services brought 20% less than expected",
		  cases = { "service:13890:1797462000:d:5000:4000:::", "service:13890:1797458400:d:5000:4000:::", "service:13890:1797454800:d:5000:4000:::", "service:13890:1797451200:d:5000:4000:::", "service:13890:1797447600:d:5000:4000:::" } },
		-- Disenchants gave more.
		{ strategy = "disenchant", key = "990101", sale = 1, gold = 2000, p_price = 1.085714285714, u_price = true, code = "price_more", n = 4, pct = 30, rgold = 0, item = true, kind_cases = 4, skipped = 0, a_gold = 2171, a_sale = 1, a_expected = 2171, moved = true, it = "perché i tuoi ultimi 4 disincantamenti hanno reso il 30% in più del previsto", en = "because your last 4 disenchants gave 30% more than expected",
		  cases = { "disenchant:990101:1797462000:d:2000:2600:::", "disenchant:990101:1797458400:d:2000:2600:::", "disenchant:990101:1797454800:d:2000:2600:::", "disenchant:990101:1797451200:d:2000:2600:::" } },
		-- Farming: gold an hour weighed by hours.
		{ strategy = "farm", key = "c1234", sale = 1, gold = 20000, gold_hour = 40000, p_gold_hour = 88000, u_gold_hour = true, code = "gold_hour", n = 3, pct = 0, rgold = 120000, item = true, kind_cases = 3, skipped = 0, a_gold = 44000, a_sale = 1, a_gold_hour = 88000, a_expected = 44000, moved = true, it = "perché nelle tue ultime 3 sessioni hai fatto 12g l'ora", en = "because your last 3 sessions made 12g an hour",
		  cases = { "farm:c1234:1797462000:d::60000:30::", "farm:c1234:1797458400:d::60000:30::", "farm:c1234:1797454800:d::60000:30::" } },
		-- Gathering without a market figure: the player's own.
		{ strategy = "gather", p_gold_hour = 36000, u_gold_hour = true, code = "gold_hour", n = 3, pct = 0, rgold = 36000, item = false, kind_cases = 3, skipped = 0, a_gold_hour = 36000, moved = true, it = "perché nelle tue ultime 3 sessioni hai fatto 3g 60s l'ora", en = "because your last 3 sessions made 3g 60s an hour",
		  cases = { "gather:h2447:1797462000:d::12000:20::", "gather:h2447:1797458400:d::12000:20::", "gather:h2447:1797454800:d::12000:20::" } },
		-- Sold in a quarter of the time expected.
		{ strategy = "resale", key = "4470", sale = 1, gold = 800, hours = 8, p_sale = 1, u_sale = true, p_price = 1, u_price = false, p_hours = 0.5, u_hours = true, code = "hours_less", n = 5, pct = 75, rgold = 0, item = true, kind_cases = 5, skipped = 0, a_gold = 800, a_sale = 1, a_hours = 4, a_expected = 800, moved = true, it = "perché le tue ultime 5 vendite di questo oggetto sono arrivate il 75% prima del previsto", en = "because your last 5 sales of this item came 75% sooner than expected",
		  cases = { "resale:4470:1797357600:s:::100:400:", "resale:4470:1797249600:s:::100:400:", "resale:4470:1797141600:s:::100:400:", "resale:4470:1797033600:s:::100:400:", "resale:4470:1796925600:s:::100:400:" } },
		-- The market says it loses gold: nothing moves.
		{ strategy = "craft", key = "9", sale = 0.2, gold = -500, revenue = 1000, p_sale = 0.563636363636, u_sale = true, p_price = 1.666666666667, u_price = true, p_hours = 1, u_hours = false, code = "loses", n = 0, pct = 0, rgold = 0, item = false, kind_cases = 5, skipped = 0, a_gold = -500, a_sale = 0.2, a_expected = -100, moved = false, it = "", en = "",
		  cases = { "craft:9:1797462000:s:100:300:30::", "craft:9:1797458400:s:100:300:30::", "craft:9:1797454800:s:100:300:30::", "craft:9:1797451200:s:100:300:30::", "craft:9:1797447600:s:100:300:30::" } },
		-- 8 % less (the Italian article elided).
		{ strategy = "vendor", key = "4306", sale = 1, gold = 1000, p_price = 0.946666666667, u_price = true, code = "price_less", n = 20, pct = 8, rgold = 0, item = true, kind_cases = 20, skipped = 0, a_gold = 947, a_sale = 1, a_expected = 947, moved = true, it = "perché i tuoi ultimi 20 affari col mercante hanno reso l'8% in meno del previsto", en = "because your last 20 vendor flips made 8% less than expected",
		  cases = { "vendor:4306:1797462000:d:1000:920:::", "vendor:4306:1797458400:d:1000:920:::", "vendor:4306:1797454800:d:1000:920:::", "vendor:4306:1797451200:d:1000:920:::", "vendor:4306:1797447600:d:1000:920:::", "vendor:4306:1797444000:d:1000:920:::", "vendor:4306:1797440400:d:1000:920:::", "vendor:4306:1797436800:d:1000:920:::", "vendor:4306:1797433200:d:1000:920:::", "vendor:4306:1797429600:d:1000:920:::", "vendor:4306:1797426000:d:1000:920:::", "vendor:4306:1797422400:d:1000:920:::", "vendor:4306:1797418800:d:1000:920:::", "vendor:4306:1797415200:d:1000:920:::", "vendor:4306:1797411600:d:1000:920:::", "vendor:4306:1797408000:d:1000:920:::", "vendor:4306:1797404400:d:1000:920:::", "vendor:4306:1797400800:d:1000:920:::", "vendor:4306:1797397200:d:1000:920:::", "vendor:4306:1797393600:d:1000:920:::" } },
		-- The kind's cases, no item asked.
		{ strategy = "sell", sale = 0.6, gold = 300, p_sale = 0.76, u_sale = true, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "sold_within_day", n = 4, pct = 0, rgold = 0, item = false, kind_cases = 4, skipped = 0, a_gold = 300, a_sale = 0.76, a_expected = 228, moved = true, it = "perché le tue ultime 4 aste di oggetti trovati o raccolti sono state vendute entro un giorno", en = "because your last 4 auctions of goods you looted or gathered sold within a day",
		  cases = { "sell:1001:1797462000:s:::300::", "sell:1002:1797458400:s:::300::", "sell:1003:1797454800:s:::300::", "sell:1004:1797451200:s:::300::" } },
		-- Three expired, but the chance rises: the share (62.5 rounds to 63).
		{ strategy = "sell", key = "5", sale = 0.2, gold = 300, p_sale = 0.442857142857, u_sale = true, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "share", n = 8, pct = 63, rgold = 0, item = true, kind_cases = 8, skipped = 0, a_gold = 300, a_sale = 0.442857142857, a_expected = 132.857142857143, moved = true, it = "perché il 63% delle tue ultime 8 aste di questo oggetto è stato venduto", en = "because 63% of your last 8 auctions of this item sold",
		  cases = { "sell:5:1797462000:e:::::", "sell:5:1797458400:e:::::", "sell:5:1797454800:e:::::", "sell:5:1797451200:s:::3000::", "sell:5:1797447600:s:::3000::", "sell:5:1797444000:s:::3000::", "sell:5:1797440400:s:::3000::", "sell:5:1797436800:s:::3000::" } },
		-- Skips are counted apart.
		{ strategy = "deal", key = "8846", sale = 0.5, gold = 100, p_sale = 0.5, u_sale = false, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "none", n = 0, pct = 0, rgold = 0, item = false, kind_cases = 0, skipped = 2, a_gold = 100, a_sale = 0.5, a_expected = 50, moved = false, it = "nessun tuo risultato ancora: vale la stima del mercato", en = "no results of yours yet: the market's estimate holds",
		  cases = { "deal:8846:1797462000:k:::::", "deal:8846:1797357600:k:::::" } },
		-- Too old and from the future: left out.
		{ strategy = "sell", key = "2447", sale = 0.8, gold = 100, p_sale = 0.8, u_sale = false, p_price = 1, u_price = false, p_hours = 1, u_hours = false, code = "few", n = 1, pct = 0, rgold = 0, item = false, kind_cases = 1, skipped = 0, a_gold = 100, a_sale = 0.8, a_expected = 80, moved = false, it = "ancora pochi tuoi risultati (1): vale la stima del mercato", en = "still few results of yours (1): the market's estimate holds",
		  cases = { "sell:2447:1762819200:e:::::", "sell:2447:1797638400:e:::::", "sell:2447:1797462000:e:::::" } },
		-- Time to sell longer than expected, sales at the price.
		{ strategy = "resale", sale = 1, gold = 500, hours = 2, p_sale = 1, u_sale = true, p_price = 1, u_price = true, p_hours = 1.82857909998, u_hours = true, code = "hours_more", n = 3, pct = 400, rgold = 0, item = false, kind_cases = 3, skipped = 0, a_gold = 500, a_sale = 1, a_hours = 3.657158199959, a_expected = 500, moved = true, it = "perché le tue ultime 3 vendite di merce del mercante sono arrivate il 400% più tardi del previsto", en = "because your last 3 sales of goods bought from a merchant came 400% later than expected",
		  cases = { "resale:4470:1797462000:s:1000:1000:600:120:", "resale:4470:1797458400:s:1000:1000:600:120:", "resale:4470:1797454800:s:1000:1000:600:120:" } },
	},
	-- Near ties broken (learn.rs `break_ties` and `upper_rate`, Learn.lua
	-- `L.BreakTies` and `L.UpperRate`): rows in ranking order (`rate`
	-- copper an hour, `gold` the market's, `sale`, `cases`), each row's
	-- upper rate, the new order (1 is the first row).
	tie_break = {
		-- Level rows: the less known first; a loser keeps its place, nothing earning goes under it.
		{ rows = { { rate = 1000, gold = 500, sale = 0.9, cases = 50 }, { rate = 990, gold = 400, sale = 0.5, cases = 0 }, { rate = 985, gold = -10, sale = 0.1, cases = 0 }, { rate = 980, gold = 300, sale = 0.2, cases = 0 } }, upper = { 1044.151078569, 1364.184828279, 2101.885017742, 1720.810367098 }, order = { 2, 1, 3, 4 } },
		-- The third is not level with the first.
		{ rows = { { rate = 1000, gold = 500, sale = 0.8, cases = 80 }, { rate = 960, gold = 500, sale = 0.8, cases = 0 }, { rate = 900, gold = 500, sale = 0.8, cases = 0 } }, upper = { 1053.605626742, 1141.422947044, 1070.084012854 }, order = { 2, 1, 3 } },
		-- Equal evidence: the ranking's order.
		{ rows = { { rate = 960, gold = 500, sale = 0.8, cases = 0 }, { rate = 960, gold = 500, sale = 0.8, cases = 0 } }, upper = { 1141.422947044, 1141.422947044 }, order = { 1, 2 } },
		-- A row with no rate first, then a level pair.
		{ rows = { { rate = 0, gold = 100, sale = 0.5, cases = 0 }, { rate = 1000, gold = 500, sale = 0.5, cases = 0 }, { rate = 990, gold = 500, sale = 0.5, cases = 30 } }, upper = { 0, 1377.964473009, 1152.754997432 }, order = { 1, 2, 3 } },
		-- A sure sale and an unknown one: no upper bound, the ranking's order.
		{ rows = { { rate = 500, gold = 100, sale = 1, cases = 0 }, { rate = 499, gold = 100, cases = 0 } }, upper = { 500, 499 }, order = { 1, 2 } },
		-- The less known far below: no change.
		{ rows = { { rate = 2000, gold = 500, sale = 0.9, cases = 90 }, { rate = 1000, gold = 500, sale = 0.2, cases = 0 } }, upper = { 2067.689744342, 1755.928946018 }, order = { 1, 2 } },
		-- A long level run.
		{ rows = { { rate = 1000, gold = 1, sale = 0.95, cases = 10 }, { rate = 999, gold = 1, sale = 0.6, cases = 10 }, { rate = 998, gold = 1, sale = 0.3, cases = 10 }, { rate = 960, gold = 1, sale = 0.3, cases = 0 } }, upper = { 1052.631578947, 1196.831479087, 1367.738328244, 1514.256258422 }, order = { 4, 3, 2, 1 } },
	},
	-- The record's lines (learn.rs `OwnCase::decode` and `encode`,
	-- Learn.lua `L.Decode` and `L.Encode`): `ok` read, and written back
	-- the same; else left out. And the strategy of a ranked row's or a plan
	-- line's kind (`Strategy::of_kind`, `L.StrategyOf`; nil: none).
	learn_lines = {
		{ line = "craft:12360:1797465600:s:30000:27000:300:720:42", ok = true },
		{ line = "sell:2447:1797465600:e:5000::1440:600:", ok = true },
		{ line = "farm:c1234:1797465600:d::45000:30::", ok = true },
		{ line = "service:13890:1797465600:d:5000:-200:::", ok = true },
		{ line = "deal:8846:1797465600:k:::::", ok = true },
		{ line = "disenchant:990101:1797465600:c:1:1:0:0:1", ok = true },
		{ line = "bank:1:1797465600:s:::::", ok = false }, -- no such kind
		{ line = "sell:1:1797465600:z:::::", ok = false }, -- no such end
		{ line = "sell:a-b:1797465600:s:::::", ok = false }, -- a key of letters and digits only
		{ line = "sell::1797465600:s:::::", ok = false },
		{ line = "sell:1:0:s:::::", ok = false }, -- no time
		{ line = "sell:1:1797465600:s:x::::", ok = false },
		{ line = "sell:1:1797465600:s::::-5:", ok = false }, -- minutes under 0
		{ line = "sell:1:1797465600:s:::::0", ok = false }, -- an advice number from 1
		{ line = "sell:1:1797465600:s:::576001::", ok = false }, -- over 400 days of minutes
		{ line = "sell:1:1797465600:s:1000000000001:::::", ok = false }, -- a field too many
		{ line = "sell:1:1797465600:s:1000000000001::::", ok = false }, -- gold out of bounds
		{ line = "sell:1:1797465600:s::::::", ok = false },
		{ line = "sell:1234567890123456789012345:1797465600:s:::::", ok = false }, -- a key over 24
	},
	learn_kinds = {
		{ kind = "sell", strategy = "sell" }, { kind = "craft", strategy = "craft" }, { kind = "cooldown", strategy = "craft" },
		{ kind = "deal", strategy = "deal" }, { kind = "flip", strategy = "deal" }, { kind = "carry", strategy = "deal" },
		{ kind = "resale", strategy = "resale" }, { kind = "restock", strategy = "resale" }, { kind = "vendor", strategy = "vendor" },
		{ kind = "farm", strategy = "farm" }, { kind = "gather", strategy = "gather" }, { kind = "service", strategy = "service" },
		{ kind = "disenchant", strategy = "disenchant" }, { kind = "path" }, { kind = "nothing" },
	},
	-- «Obiettivo da zero» / "Goal from nothing": capital-core ladder.rs and
	-- Goal.lua answer alike, the same numbers and the same draws. The sets
	-- of activities the cases use: { hourly = true, key, kind, per (gold an
	-- hour, copper; nil: not measured), cap (minutes a day at it), after
	-- (gold an hour past it), days (until its gold is back), market (the
	-- share the market moves), needs (a profession it lacks), counted (the
	-- kills its pace rests on: `pace_doubt`) } is
	-- `Activity::hourly` / `G.Hourly` with those fields set; { batch = true,
	-- key, kind, rep, gold, minutes, capital, unit, days, market, needs } is
	-- `Activity::batch` / `G.Batch`. Gold in copper; floats to 1e-6.
	goal_sets = {
		-- Level 10, 25, 45: a farm spot at a measured pace (its market cap at
		-- 90 minutes), a herb node, a merchant resale, a craft, a bargain.
		l10 = {
			{ hourly = true, key = "farm:c1", kind = "farm", per = 8000, cap = 90, after = 3200, days = 1 },
			{ hourly = true, key = "farm:o1", kind = "gather", per = 6400, needs = "herbalism" },
			{ batch = true, key = "resale:1", kind = "resale", rep = "daily", gold = 24000, minutes = 12, capital = 100000, unit = 5000 },
		},
		l25 = {
			{ hourly = true, key = "farm:c1", kind = "farm", per = 25000, cap = 90, after = 10000, days = 1 },
			{ hourly = true, key = "farm:o1", kind = "gather", per = 20000, needs = "herbalism" },
			{ batch = true, key = "resale:1", kind = "resale", rep = "daily", gold = 75000, minutes = 12, capital = 100000, unit = 5000 },
			{ batch = true, key = "craft:2", kind = "craft", rep = "daily", gold = 100000, minutes = 10, capital = 600000, unit = 60000, days = 2, needs = "tailoring" },
			{ batch = true, key = "flip:3", kind = "flip", rep = "once", gold = 80000, minutes = 5, capital = 1500000, unit = 1500000, days = 2 },
		},
		l45 = {
			{ hourly = true, key = "farm:c1", kind = "farm", per = 60000, cap = 90, after = 24000, days = 1, market = 0.6 },
			{ hourly = true, key = "farm:o1", kind = "gather", per = 48000 },
			{ batch = true, key = "resale:1", kind = "resale", rep = "daily", gold = 120000, minutes = 12, capital = 100000, unit = 5000 },
			{ batch = true, key = "craft:2", kind = "craft", rep = "daily", gold = 240000, minutes = 10, capital = 600000, unit = 60000, days = 2 },
			{ batch = true, key = "flip:3", kind = "flip", rep = "once", gold = 80000, minutes = 5, capital = 1500000, unit = 1500000, days = 2 },
			{ batch = true, key = "junk", kind = "junk", rep = "once", gold = 20000, minutes = 3, capital = 0, unit = 0, market = 0 },
		},
		-- Nothing to farm measured yet.
		u25 = {
			{ hourly = true, key = "farm:c1", kind = "farm", days = 1 },
			{ hourly = true, key = "farm:c2", kind = "farm", days = 1 },
			{ batch = true, key = "resale:1", kind = "resale", rep = "daily", gold = 75000, minutes = 12, capital = 100000, unit = 5000 },
		},
		farm45 = {
			{ hourly = true, key = "farm:c1", kind = "farm", per = 60000, cap = 90, after = 24000, days = 1 },
		},
		-- The same spot, its pace known from twelve kills (ten minutes) and
		-- from three hundred and fifty (five hours).
		farm45_12 = {
			{ hourly = true, key = "farm:c1", kind = "farm", per = 60000, cap = 90, after = 24000, days = 1, counted = 12 },
		},
		farm45_350 = {
			{ hourly = true, key = "farm:c1", kind = "farm", per = 60000, cap = 90, after = 24000, days = 1, counted = 350 },
		},
		-- The same with goods to sell at the auction house.
		held25 = {
			{ hourly = true, key = "farm:c1", kind = "farm", days = 1 },
			{ batch = true, key = "sell", kind = "sell", rep = "once", gold = 20000, minutes = 5, capital = 0, unit = 0, days = 1 },
		},
		-- Many purchases at different margins, sizes and days to sell.
		many = {
			{ hourly = true, key = "farm:c1", kind = "farm", per = 30000, days = 1 },
			{ batch = true, key = "resale:1", kind = "resale", rep = "daily", gold = 9000, minutes = 6, capital = 10000, unit = 500 },
			{ batch = true, key = "resale:2", kind = "resale", rep = "daily", gold = 40000, minutes = 14, capital = 120000, unit = 4000 },
			{ batch = true, key = "craft:3", kind = "craft", rep = "daily", gold = 60000, minutes = 5, capital = 260000, unit = 26000, days = 3 },
			{ batch = true, key = "flip:4", kind = "flip", rep = "once", gold = 90000, minutes = 4, capital = 700000, unit = 100000, days = 1 },
			{ batch = true, key = "vendor:5", kind = "vendor", rep = "once", gold = 6000, minutes = 3, capital = 80000, unit = 2000, days = 0, market = 0 },
			{ batch = true, key = "carry:6", kind = "carry", rep = "once", gold = 50000, minutes = 20, capital = 90000, unit = 30000, days = 2 },
		},
		thin = {
			{ batch = true, key = "resale:1", kind = "resale", rep = "daily", gold = 4000, minutes = 5, capital = 100000, unit = 10000 },
		},
		-- Level 25 with a slow sale: its gold back after 200 days, past the
		-- days followed (never back within them).
		slow25 = {
			{ hourly = true, key = "farm:c1", kind = "farm", per = 25000, cap = 90, after = 10000, days = 1 },
			{ batch = true, key = "resale:1", kind = "resale", rep = "daily", gold = 75000, minutes = 12, capital = 100000, unit = 5000 },
			{ batch = true, key = "sell:9", kind = "sell", rep = "once", gold = 500000, minutes = 5, capital = 0, unit = 0, days = 200 },
		},
	},
	-- A day's plan (`plan_day`, `G.PlanDay`): the blocks in order, each
	-- { key, minutes, gold, capital }. `left`: the days to the deadline.
	goal_day = {
		{ set = "l25", cash = 1, reserve = 0.25, minutes = 150, first = true, expect = { { "farm:c1", 150.0, 47500.0, 0.0 } } }, -- 1 copper: what needs no gold
		{ set = "l25", cash = 1, reserve = 0.25, minutes = 150, first = true, with = "herbalism", expect = { { "farm:c1", 90.0, 37500.0, 0.0 }, { "farm:o1", 60.0, 20000.0, 0.0 } } }, -- herbalism taken up
		{ set = "l45", cash = 30000, reserve = 0.25, minutes = 120, first = true, expect = { { "resale:1", 2.6999999999999997, 26999.999999999996, 22499.999999999996 }, { "junk", 3.0, 20000.0, 0.0 }, { "farm:c1", 90.0, 90000.0, 0.0 }, { "farm:o1", 24.299999999999997, 19439.999999999996, 0.0 } } }, -- 3 g: the resale in part
		{ set = "l45", cash = 114001, reserve = 0.25, minutes = 120, first = false, left = 29, expect = { { "resale:1", 10.260000000000002, 102600.00000000001, 85500.00000000001 }, { "farm:c1", 90.0, 90000.0, 0.0 }, { "farm:o1", 19.739999999999995, 15791.999999999996, 0.0 } } }, -- the return on the gold decides
		{ set = "l45", cash = 2000000, reserve = 0.25, minutes = 120, first = true, expect = { { "craft:2", 10.0, 240000.0, 600000.0 }, { "resale:1", 12.0, 120000.0, 100000.0 }, { "junk", 3.0, 20000.0, 0.0 }, { "farm:c1", 95.0, 92000.0, 0.0 } } }, -- every rung
		{ set = "l45", cash = 2000000, reserve = 0, minutes = 120, first = true, left = 2, expect = { { "resale:1", 12.0, 120000.0, 100000.0 }, { "junk", 3.0, 20000.0, 0.0 }, { "farm:c1", 90.0, 90000.0, 0.0 }, { "farm:o1", 15.0, 12000.0, 0.0 } } }, -- nothing back after the deadline
		{ set = "l45", cash = 2000000, reserve = 0.25, minutes = 120, first = false, expect = { { "craft:2", 10.0, 240000.0, 600000.0 }, { "resale:1", 12.0, 120000.0, 100000.0 }, { "farm:c1", 98.0, 93200.0, 0.0 } } }, -- the one-offs gone
		{ set = "l10", cash = 0, reserve = 0.25, minutes = 180, first = true, expect = { { "farm:c1", 180.0, 16800.0, 0.0 } } }, -- past the cap
		{ set = "farm45", cash = 1, reserve = 0, minutes = 5, first = true, expect = {} }, -- too short to start
		{ set = "many", cash = 200000, reserve = 0, minutes = 45, first = true, expect = { { "resale:1", 6.0, 9000.0, 10000.0 }, { "resale:2", 14.0, 40000.0, 120000.0 }, { "carry:6", 15.555555555555555, 38888.88888888889, 70000.0 } } }, -- little gold, little time: the return once the time is paid
		{ set = "many", cash = 900000, reserve = 0.25, minutes = 20, first = true, expect = { { "flip:4", 3.8571428571428568, 86785.71428571428, 674999.9999999999 }, { "farm:c1", 16.142857142857142, 8071.428571428571, 0.0 } } },
		{ set = "many", cash = 90000000, reserve = 0.25, minutes = 45, first = true, expect = { { "flip:4", 4.0, 90000.0, 700000.0 }, { "craft:3", 5.0, 60000.0, 260000.0 }, { "resale:2", 14.0, 40000.0, 120000.0 }, { "carry:6", 20.0, 50000.0, 90000.0 }, { "vendor:5", 2.0, 4000.0, 53333.333333333336 } } }, -- gold for everything: the gold an hour
		{ set = "thin", cash = 1000000, reserve = 0, minutes = 45, first = true, expect = {} }, -- a margin thinner than what lots lose: not bought
	},
	-- The mean path (`ladder`, `G.Ladder`) and the Monte Carlo (`odds`,
	-- `G.Simulate`) of a goal: `target` copper in `days`, `minutes` a day
	-- (`played` of them already today: today has the rest),
	-- `share` of days played, the `reserve`, what is `realised` of the plan,
	-- the day's spread `sd`; `paths` paths, the seed `seed_of(target, days,
	-- 0)`. With `up`, the levers (`levers`, `G.Levers`) and the best.
	goal_odds = {
		{ set = "l25", cash = 1, target = 1000000, days = 7, minutes = 45, paths = 200, expect = { measurable = true, p = 0.0, tenths = 0, likely = 26, median = 17, n = 26, mean_day = 17, today = 18750.0, stages = { { 0, 0 }, { 1, 1 } } } },
		{ set = "l25", cash = 1, target = 1000000, days = 30, minutes = 45, paths = 200, expect = { measurable = true, p = 0.895, tenths = 9, likely = 26, median = 16, n = 30, mean_day = 16, today = 18750.0, stages = { { 0, 0 }, { 1, 1 } } } },
		{ set = "l10", cash = 1, target = 1000000, days = 7, minutes = 20, paths = 100, expect = { measurable = true, p = 0.0, tenths = 0, likely = nil, median = 72, n = 120, mean_day = 66, today = 2666.6666666666665, stages = { { 0, 0 }, { 1, 2 } } } }, -- out of reach
		{ set = "l25", cash = 1, target = 1000000, days = 14, minutes = 45, paths = 200, share = 0.7, reserve = 0.25, realised = 0.8, sd = 0.3, up = "long", up_minutes = 90, expect = { measurable = true, p = 0.07, tenths = 1, likely = 45, median = 30, n = 45, mean_day = 29, today = 15000.0, stages = { { 0, 0 }, { 1, 1 } }, levers = { { "more_time", "", 1, 36 }, { "one_more_day", "", 1, 39 }, { "profession", "tailoring", 1, 44 }, { "no_reserve", "", 1, 44 }, { "profession", "herbalism", 1, 45 } }, best = "more_time" } },
		{ set = "l45", cash = 50000, target = 5000000, days = 30, minutes = 90, paths = 200, reserve = 0.25, expect = { measurable = true, p = 0.86, tenths = 9, likely = 27, median = 19, n = 30, mean_day = 18, today = 147500.0, stages = { { 0, 0 }, { 1, 0 }, { 2, 2 } } } },
		{ set = "u25", cash = 1, target = 1000000, days = 7, minutes = 45, paths = 200, expect = { measurable = false, p = 0.0, tenths = 0, likely = nil, median = nil, n = 0, mean_day = nil, today = 0.0, stages = {} } }, -- nothing measured
		{ set = "l45", cash = 1000000, target = 1000000, days = 7, minutes = 45, paths = 200, expect = { measurable = true, p = 1.0, tenths = 10, likely = 0, median = 0, n = 1, mean_day = 0, today = 62000.0, stages = { { 0, 0 } } } }, -- there already
		{ set = "slow25", cash = 1, target = 1000000, days = 14, minutes = 45, paths = 200, expect = { measurable = true, p = 0.34, tenths = 3, likely = 25, median = 18, n = 25, mean_day = 17, today = 516666.6666666667, stages = { { 0, 0 }, { 1, 1 } } } }, -- a sale's gold back after the days followed: never
		{ set = "l25", cash = 1, target = 1000000, days = 7, minutes = 45, played = 45, paths = 200, expect = { measurable = true, p = 0.0, tenths = 0, likely = 28, median = 18, n = 28, mean_day = 18, today = 18750.0, stages = { { 0, 1 }, { 1, 2 } } } }, -- today's time played: a day later
		{ set = "l45", cash = 50000, target = 5000000, days = 30, minutes = 90, played = 60, paths = 200, reserve = 0.25, expect = { measurable = true, p = 0.835, tenths = 8, likely = 29, median = 19, n = 30, mean_day = 18, today = 147500.0, stages = { { 0, 0 }, { 1, 0 }, { 2, 2 } } } }, -- half an hour left today
		{ set = "l45", cash = 600000, target = 1000000, days = 14, minutes = 60, on_sale = 500000, paths = 200, expect = { measurable = true, p = 1.0, tenths = 10, likely = 3, median = 2, n = 14, mean_day = 2, today = 77000.0, stages = { { 0, 0 } } } }, -- the target on sale: nothing more bought
		{ set = "l45", cash = 600000, target = 1000000, days = 7, minutes = 60, on_sale = 200000, paths = 200, expect = { measurable = true, p = 1.0, tenths = 10, likely = 4, median = 3, n = 7, mean_day = 3, today = 376666.6666666667, stages = { { 0, 0 }, { 1, 0 }, { 2, 0 } } } }, -- some of it on sale
		{ set = "many", cash = 200000, target = 2500000, days = 14, minutes = 45, paths = 200, reserve = 0.25, expect = { measurable = true, p = 0.02, tenths = 0, likely = 60, median = 32, n = 60, mean_day = 32, today = 62625.0, stages = { { 0, 0 }, { 1, 0 }, { 2, 1 } } } },
		{ set = "thin", cash = 1000000, target = 2000000, days = 7, minutes = 45, paths = 50, expect = { measurable = false, p = 0.0, tenths = 0, likely = nil, median = nil, n = 0, mean_day = nil, today = 0.0, stages = {} } }, -- trades alone, nothing farmed: no odds
		{ set = "farm45", cash = 1, target = 700000, days = 14, minutes = 60, paths = 200, expect = { measurable = true, p = 0.555, tenths = 6, likely = 20, median = 14, n = 20, mean_day = 14, today = 60000.0, stages = { { 0, 0 } } } }, -- a pace taken as said
		{ set = "farm45_350", cash = 1, target = 700000, days = 14, minutes = 60, paths = 200, expect = { measurable = true, p = 0.575, tenths = 6, likely = 19, median = 13, n = 19, mean_day = 14, today = 60000.0, stages = { { 0, 0 } } } }, -- five hours measured
		{ set = "farm45_12", cash = 1, target = 700000, days = 14, minutes = 60, paths = 200, expect = { measurable = true, p = 0.59, tenths = 6, likely = 20, median = 13, n = 20, mean_day = 14, today = 60000.0, stages = { { 0, 0 } } } }, -- ten minutes: less sure
		{ set = "farm45_12", cash = 1, target = 700000, days = 14, minutes = 60, active = 0.85, paths = 200, expect = { measurable = true, p = 0.45, tenths = 5, likely = 23, median = 15, n = 23, mean_day = 16, today = 51000.0, stages = { { 0, 0 } } } }, -- and 15 minutes in a hundred not farming
		{ set = "farm45_12", cash = 1, target = 1100000, days = 14, minutes = 120, active = 0.85, realised = 0.9, share = 0.8, paths = 200, expect = { measurable = true, p = 0.33, tenths = 3, likely = 32, median = 18, n = 32, mean_day = 18, today = 85320.0, stages = { { 0, 0 } } } },
	},
	-- The share of the minutes really farmed (`active_share`,
	-- `G.ActiveShare`): the sessions' active seconds and those from their
	-- first event to their last.
	goal_active = {
		{ active = 0, span = 0, expect = 0.92 }, -- no session yet
		{ active = 600, span = 600, expect = 0.9399999999999999 },
		{ active = 600, span = 900, expect = 0.8355555555555556 },
		{ active = 18000, span = 18000, expect = 0.9927272727272727 }, -- five hours without a pause
		{ active = 18000, span = 24000, expect = 0.761860465116279 },
		{ active = 700, span = 600, expect = 0.9424 }, -- the first event's share: never over the active ones
	},
	-- The goal that is likely when the one chosen is not (`longer`,
	-- `G.Longer`; `smaller_amounts`, `G.SmallerAmounts`): the goal of
	-- `goal_odds`' fields, its odds worked out first; `preset` its deadline
	-- preset, `salt` today's day (the seed of a goal set today). `none`: no
	-- goal is offered; else its `days`, `target`, the chance `p` by its
	-- deadline and its `likely` day. `amounts`: the smaller amounts looked
	-- at, the largest first.
	goal_longer = {
		{ set = "l25", cash = 1, target = 1000000, days = 7, preset = 7, salt = 20441, minutes = 45, paths = 200, expect = { days = 30, target = 1000000, p = 0.9, likely = 24, amounts = { 500000, 250000, 100000 } } }, -- a week out of reach: a month
		{ set = "l25", cash = 1, target = 1000000, days = 14, preset = 14, salt = 20441, minutes = 45, paths = 200, expect = { days = 30, target = 1000000, p = 0.9, likely = 24, amounts = { 500000, 250000, 100000 } } },
		{ set = "l10", cash = 1, target = 1000000, days = 7, preset = 7, salt = 20441, minutes = 20, paths = 100, expect = { days = 30, target = 100000, p = 0.84, likely = 26, amounts = { 500000, 250000, 100000 } } }, -- no deadline does: 25 g in a month
		{ set = "l25", cash = 1, target = 2500000, days = 30, preset = 30, salt = 20441, minutes = 45, paths = 200, expect = { days = 30, target = 1000000, p = 0.9, likely = 24, amounts = { 1000000, 500000, 250000, 100000 } } }, -- a month already
		{ set = "l25", cash = 1, target = 1000000, days = 7, preset = 7, salt = 20441, minutes = 45, played = 45, share = 0.7, reserve = 0.25, paths = 200, expect = { days = 30, target = 500000, p = 0.935, likely = 21, amounts = { 500000, 250000, 100000 } } },
		{ set = "l45", cash = 50000, target = 5000000, days = 30, preset = 30, salt = 20441, minutes = 90, paths = 200, reserve = 0.25, expect = { none = true, amounts = { 2500000, 1000000, 500000, 250000, 100000 } } }, -- likely already
		{ set = "u25", cash = 1, target = 1000000, days = 7, preset = 7, salt = 20441, minutes = 45, paths = 200, expect = { none = true, amounts = { 500000, 250000, 100000 } } }, -- nothing measured
		{ set = "l10", cash = 3000000, target = 1000000, days = 7, preset = 7, salt = 20441, minutes = 20, paths = 100, expect = { none = true, amounts = {} } }, -- there already
		{ set = "l10", cash = 1, target = 1000000, days = 3, preset = 7, salt = 20441, minutes = 90, paths = 100, expect = { days = 30, target = 250000, p = 0.92, likely = 19, amounts = { 500000, 250000, 100000 } } }, -- three days left of a week
		{ set = "l25", cash = 1, target = 1000000, days = 7, preset = 7, salt = 20441, minutes = 90, paths = 200, expect = { days = 30, target = 1000000, p = 0.955, likely = 18, amounts = { 500000, 250000, 100000 } } },
		{ set = "l45", cash = 1, target = 2500000, days = 7, preset = 7, salt = 20441, minutes = 45, paths = 200, expect = { days = 30, target = 2500000, p = 0.975, likely = 18, amounts = { 1000000, 500000, 250000, 100000 } } },
		{ set = "l45", cash = 1, target = 5000000, days = 7, preset = 7, salt = 20441, minutes = 45, paths = 200, expect = { days = 30, target = 2500000, p = 0.975, likely = 18, amounts = { 2500000, 1000000, 500000, 250000, 100000 } } },
	},
	-- The next steps (`next_steps`, `G.NextSteps`) of a day's plan (or of the
	-- mean path's today when `ladder`), with the chip and the minutes done;
	-- `here`: the place at hand where the character stands.
	goal_steps = {
		{ set = "l45", cash = 2000000, reserve = 0.25, minutes = 120, chip = "long", progress = 0, n = 3, expect = { { place = "merchant", keys = "junk,resale:1", minutes = 9.0, gold = 20000.0, capital = 100000.0, measure = false }, { place = "auction", keys = "resale:1,craft:2", minutes = 9.333333333333334, gold = 120000.0, capital = 600000.0, measure = false }, { place = "craft", keys = "craft:2", minutes = 3.3333333333333335, gold = 0.0, capital = 0.0, measure = false } } },
		{ set = "l45", cash = 2000000, reserve = 0.25, minutes = 180, chip = "usual", progress = 0, n = 6, expect = { { place = "merchant", keys = "junk,resale:1", minutes = 9.0, gold = 20000.0, capital = 100000.0, measure = false }, { place = "auction", keys = "resale:1,craft:2", minutes = 9.333333333333334, gold = 120000.0, capital = 600000.0, measure = false }, { place = "craft", keys = "craft:2", minutes = 3.3333333333333335, gold = 0.0, capital = 0.0, measure = false }, { place = "auction", keys = "craft:2", minutes = 3.3333333333333335, gold = 240000.0, capital = 0.0, measure = false }, { place = "farm", keys = "farm:c1", minutes = 30.0, gold = 30000.0, capital = 0.0, measure = false }, { place = "merchant", keys = "farm:c1", minutes = 0.0, gold = 0.0, capital = 0.0, measure = false } } },
		{ set = "farm45", cash = 1, reserve = 0, minutes = 90, chip = "short", progress = 0, n = 3, expect = { { place = "farm", keys = "farm:c1", minutes = 20.0, gold = 20000.0, capital = 0.0, measure = false }, { place = "merchant", keys = "farm:c1", minutes = 0.0, gold = 0.0, capital = 0.0, measure = false }, { place = "farm", keys = "farm:c1", minutes = 20.0, gold = 20000.0, capital = 0.0, measure = false } } },
		{ set = "farm45", cash = 1, reserve = 0, minutes = 90, chip = "long", progress = 10, n = 5, expect = { { place = "farm", keys = "farm:c1", minutes = 35.0, gold = 35000.0, capital = 0.0, measure = false }, { place = "merchant", keys = "farm:c1", minutes = 0.0, gold = 0.0, capital = 0.0, measure = false }, { place = "farm", keys = "farm:c1", minutes = 45.0, gold = 45000.0, capital = 0.0, measure = false }, { place = "merchant", keys = "farm:c1", minutes = 0.0, gold = 0.0, capital = 0.0, measure = false }, { place = "farm", keys = "farm:c1", minutes = 10.0, gold = 10000.0, capital = 0.0, measure = false } } },
		{ set = "u25", cash = 1, reserve = 0, minutes = 45, chip = "usual", progress = 0, n = 3, ladder = true, target = 1000000, days = 7, expect = { { place = "farm", keys = "farm:c1", minutes = 10.0, gold = nil, capital = 0.0, measure = true } } },
		{ set = "held25", cash = 1, reserve = 0, minutes = 45, chip = "usual", progress = 0, n = 3, ladder = true, target = 1000000, days = 7, expect = { { place = "farm", keys = "farm:c1", minutes = 10.0, gold = nil, capital = 0.0, measure = true }, { place = "auction", keys = "sell", minutes = 5.0, gold = 20000.0, capital = 0.0, measure = false } } }, -- in the field: the measure first
		{ set = "held25", cash = 1, reserve = 0, minutes = 45, chip = "usual", progress = 0, n = 3, ladder = true, target = 1000000, days = 7, here = "auction", expect = { { place = "auction", keys = "sell", minutes = 5.0, gold = 20000.0, capital = 0.0, measure = false }, { place = "farm", keys = "farm:c1", minutes = 10.0, gold = nil, capital = 0.0, measure = true } } }, -- at the auction house: what sells there first
	},
	-- What the checkpoints say (`realisation`, `G.Realisation`): each
	-- { at, minutes, gold, planned (nil: no plan), pm (planned minutes) }.
	goal_realised = {
		{ cps = {}, expect = { factor = 1.0, observed = nil, sessions = 0, pace = nil, spread = 0.22, time_ratio = nil, minutes = 0.0 } },
		{ cps = { { at = 1000, minutes = 60, gold = 5000, planned = 10000, pm = 45 } }, expect = { factor = 0.9375, observed = 0.5, sessions = 1, pace = 5000.0, spread = 0.22, time_ratio = 1.3333333333333333, minutes = 60.0 } },
		{ cps = { { at = 1000, minutes = 60, gold = 5000, planned = 10000, pm = 45 }, { at = 2000, minutes = 30, gold = 9000, planned = 4000, pm = 45 }, { at = 3000, minutes = 4, gold = 100000, planned = 100, pm = 45 }, { at = 4000, minutes = 90, gold = -2000, planned = 12000, pm = 45 } }, expect = { factor = 0.8384615384615384, observed = 0.46153846153846156, sessions = 3, pace = 4000.0, spread = 0.5634186960057554, time_ratio = 1.3333333333333333, minutes = 180.0 } },
		{ cps = { { at = 1000, minutes = 30, gold = 3000, pm = 45 }, { at = 2000, minutes = 20, gold = 1500, pm = 20 } }, expect = { factor = 1.0, observed = nil, sessions = 0, pace = 5400.0, spread = 0.22, time_ratio = 0.7692307692307693, minutes = 50.0 } },
		{ cps = { { at = 1, minutes = 60, gold = 60000, planned = 10000, pm = 90 } }, expect = { factor = 1.25, observed = 3.0, sessions = 1, pace = 60000.0, spread = 0.22, time_ratio = 0.6666666666666666, minutes = 60.0 } }, -- far above the plan: three times at most
	},
	-- A farm spot as an activity (`farm_activity`, `G.FarmActivity`).
	goal_farm = {
		{ pace = 120, per_kill = 912, cap_kills = 16, after_cap = 815, expect = { per = 109440.0, cap = 8.0, after = 97800.0, market = 0.10635964912280702, days = 1, basis = "measured_here" } },
		{ pace = 46, per_kill = 1036, cap_kills = 50, after_cap = 74, expect = { per = 47656.0, cap = 65.21739130434783, after = 3404.0, market = 0.9285714285714286, days = 1, basis = "measured_here" } },
		{ per_kill = 500, expect = { per = nil, cap = nil, after = 0.0, market = 1.0, days = 1, basis = "unmeasured" } }, -- not measured
		{ pace = 60, per_kill = 300, cap_kills = 10, after_cap = 300, expect = { per = 18000.0, cap = 10.0, after = 18000.0, market = 0.0, days = 0, basis = "measured_here" } }, -- a merchant's worth: the market does not move it
		{ pace = 72, per_kill = 500, counted = 12, expect = { per = 36000.0, cap = nil, after = 0.0, market = 1.0, days = 1, basis = "measured_here", doubt = 0.3674234614174767 } }, -- ten minutes: sure within a third or so
		{ pace = 72, per_kill = 500, counted = 360, expect = { per = 36000.0, cap = nil, after = 0.0, market = 1.0, days = 1, basis = "measured_here", doubt = 0.11902380714238084 } },
		{ pace = 30, per_kill = 0, cap_kills = 5, after_cap = 0, expect = { per = 0.0, cap = 10.0, after = 0.0, market = 1.0, days = 1, basis = "measured_here" } },
	},
	-- The time chips' minutes (`chip_minutes`, `G.ChipMinutes`), the share
	-- of days played and the next round amount.
	goal_chip = {
		{ chip = "short", days = {}, expect = { minutes = 20.0, own = false } },
		{ chip = "usual", days = { 30, 30, 30, 30, 30, 30 }, expect = { minutes = 45.0, own = false } },
		{ chip = "short", days = { 60, 120, 90, 30, 180, 0, 150, 240 }, expect = { minutes = 75.0, own = true } },
		{ chip = "usual", days = { 60, 120, 90, 30, 180, 0, 150, 240 }, expect = { minutes = 120.0, own = true } },
		{ chip = "long", days = { 60, 120, 90, 30, 180, 0, 150, 240 }, expect = { minutes = 165.0, own = true } },
		{ known = 5, played = 5, expect = { share = nil } },
		{ known = 10, played = 7, expect = { share = 0.7 } },
		{ known = 35, played = 40, expect = { share = 1.0 } },
		{ gold = 1, expect = { round = 100000 } },
		{ gold = 100000, expect = { round = 250000 } },
		{ gold = 370000, expect = { round = 500000 } },
		{ gold = 1200000, expect = { round = 2500000 } },
		{ gold = 99999999, expect = { round = 100000000 } },
	},
	-- A price against its usual one (capital-core moves.rs `moved`, Why.lua
	-- `W.Moved`): the units on sale beside those of the days before, and of
	-- ten such prices how many are at least half way back in two days.
	moved = {
		{ value = 13000, usual = 10000, on_sale = 480, before = { 250, 240, 260, 255, 245 }, sold = 12, expect = { away = true, usually = 250, offer = "more", back = 8 } },
		{ value = 12999, usual = 10000, on_sale = 480, before = { 250, 240, 260, 255, 245 }, sold = 12, expect = { away = true, usually = 250, offer = "more", back = 7 } },
		{ value = 13000, usual = 10000, on_sale = 250, before = { 250, 240, 260 }, sold = 5, expect = { away = true, usually = 250, offer = "same", back = 7 } },
		{ value = 14000, usual = 10000, on_sale = 100, before = { 250, 240, 260 }, sold = 12, expect = { away = true, usually = 250, offer = "fewer", back = 6 } },
		{ value = 11500, usual = 10000, on_sale = 150, before = { 250, 250, 240, 260 }, sold = 12, expect = { away = true, usually = 250, offer = "fewer", back = 5 } }, -- 0.6 times: fewer
		{ value = 11500, usual = 10000, on_sale = 151, before = { 250, 250, 240, 260 }, sold = 12, expect = { away = true, usually = 250, offer = "same", back = 6 } },
		{ value = 8000, usual = 10000, on_sale = 400, before = { 240, 260, 230, 270 }, sold = 12, expect = { away = true, usually = 250, offer = "more", back = 3 } }, -- 1.6 times: more
		{ value = 8000, usual = 10000, on_sale = 399, before = { 240, 260, 230, 270 }, sold = 12, expect = { away = true, usually = 250, offer = "same", back = 4 } },
		{ value = 8000, usual = 10000, on_sale = 90, before = { 240, 260, 230, 270 }, sold = 12, expect = { away = true, usually = 250, offer = "fewer", back = 6 } },
		{ value = 6900, usual = 10000, on_sale = 90, before = { 240, 260, 230, 270 }, sold = 12, expect = { away = true, usually = 250, offer = "fewer", back = 5 } },
		{ value = 6900, usual = 10000, on_sale = 260, before = { 240, 260, 230, 270 }, sold = 12, expect = { away = true, usually = 250, offer = "same", back = 4 } },
		{ value = 6900, usual = 10000, on_sale = 900, before = { 240, 260, 230, 270 }, sold = 12, expect = { away = true, usually = 250, offer = "more", back = 2 } },
		{ value = 10900, usual = 10000, on_sale = 900, before = { 240, 260, 230 }, sold = 12, expect = { away = false, usually = 240, offer = "more" } }, -- at its usual price
		{ value = 4, usual = 3, on_sale = 900, before = { 240, 260, 230 }, sold = 12, expect = { away = false, usually = 240, offer = "more" } }, -- a copper is no move
		{ value = 20000, usual = 10000, on_sale = 260, before = { 240, 260, 230 }, sold = 4.9, expect = { away = true, usually = 240, offer = "same" } }, -- it hardly sells
		{ value = 20000, usual = 10000, on_sale = 260, before = { 240, 260, 230 }, expect = { away = true, usually = 240, offer = "same" } },
		{ value = 20000, usual = 10000, on_sale = 40, before = { 19, 19, 19 }, sold = 12, expect = { away = true, usually = 19, offer = "more" } }, -- a handful on sale
		{ value = 20000, usual = 10000, on_sale = 260, before = { 240, 260 }, sold = 12, expect = { away = true } }, -- two days before
		{ value = 0, usual = 10000, on_sale = 260, before = { 240, 260, 230 }, sold = 12 },
		{ value = 10000, usual = 0, on_sale = 260, before = { 240, 260, 230 }, sold = 12 },
	},
	-- Of a hundred bargains, those that did not pay: with much more on sale
	-- than usual, and the others (moves.rs `CROWDED_FAIL`, `W.CROWDED`).
	crowded_fail = { 12, 4 },
	-- Of ten bargains that count on a price coming back, or on a rise staying
	-- up, those that paid (trading.rs `AHEAD_PAID`, `W.AHEAD`).
	ahead_paid = { 8, 9 },
	-- The price of a unit under which a line brings nothing (`break_even`
	-- in today.rs, `W.Even`): `cut` in per cent.
	line_even = {
		{ price = 10000, gain = 19000, units = 10, cut = 5, even = 8000 },
		{ price = 10000, gain = 19000, units = 10, cut = 15, even = 7765 },
		{ price = 10000, gain = 0, units = 10, cut = 5 },
		{ price = 10000, gain = 95000, units = 10, cut = 5 },
		{ price = 10000, gain = 100, units = 0, cut = 5 },
		{ price = 3, gain = 1, units = 100, cut = 5 },
		{ price = 7190, gain = 33000, units = 15, cut = 5, even = 4875 },
	},
	-- The price expected in three days from today's and the usual one, for
	-- the bargains' order: pricing.rs `toward_usual`, History.lua
	-- `H.InThreeDays`.
	in_three_days = {
		{ today = 1000, usual = 1000, price = 1000 },
		{ today = 500, usual = 1000, price = 785 },
		{ today = 2000, usual = 1000, price = 1275 },
		{ today = 1, usual = 1, price = 1 },
		{ today = 3, usual = 100000, price = 2612 },
		{ today = 100000, usual = 3, price = 115 },
		{ today = 7462, usual = 20, price = 159 },
		{ today = 0, usual = 500, price = 1 },
		{ today = 500, usual = 0, price = 500 },
		{ today = 1234567, usual = 7654321, price = 4041750 },
	},
	-- What a line is worth to a purse (all in copper), in ten-thousandths,
	-- for the bargains' order: trading.rs `purse_worth`, History.lua
	-- `H.PurseWorth`.
	purse_worth = {
		{ gain = 5000, cost = 10000, purse = 100000, worth = 4286 }, -- 10g: 5s on 1g and a sixtieth of the purse
		{ gain = 500, cost = 100, purse = 100000, worth = 2830 },
		{ gain = 5000, cost = 10000, purse = 10000000, worth = 283 }, -- 1,000g: the gold earned counts
		{ gain = 500, cost = 100, purse = 10000000, worth = 30 },
		{ gain = 500, cost = 1000, purse = 0, worth = 5000 }, -- no gold: the return alone
		{ gain = 100, cost = 0, purse = 0, worth = 1000000 },
		{ gain = -50, cost = 100, purse = 0, worth = -5000 },
	},
	-- The chance a bargain seen `hours` ago is still there, for an item with
	-- one on `days` of the last seven, in thousandths: trading.rs
	-- `still_there`, Spots.lua `P.StillThere`.
	still_there = {
		{ hours = 0, days = 0, there = 1000 },
		{ hours = 1, days = 7, there = 758 },
		{ hours = 1, days = 5, there = 574 },
		{ hours = 5, days = 6, there = 574 },
		{ hours = 5, days = 0, there = 330 },
		{ hours = 13, days = 7, there = 478 },
		{ hours = 13, days = 2, there = 229 },
		{ hours = -2, days = 7, there = 1000 },
	},
	-- The level of who buys, from what sells: `sales` = { level, units a
	-- day }, …; units of each range (1–9 … 50–59, 60) and the median.
	-- demand.rs `profile`, Levels.lua `V.Profile`.
	level_profile = {
		{ sales = { { 22, 10 }, { 25, 30 }, { 35, 20 }, { 1, 100 } }, units = { 0, 0, 40, 20, 0, 0, 0 }, median = 25 },
		{ sales = { { 60, 5 }, { 58, 5 }, { 9, 1 } }, units = { 1, 0, 0, 0, 0, 5, 5 }, median = 58 },
		{ sales = { { 1, 100 } }, units = { 0, 0, 0, 0, 0, 0, 0 } },
	},
	-- Where the ranges go: `before` `days` earlier, `ahead` days on; shares
	-- and the factor of all the sales in ten-thousandths, the median in
	-- hundredths. demand.rs `forecast`, Levels.lua `V.Forecast`. `grow`: what
	-- buyers of a level will take more or less, in ten-thousandths (none:
	-- nothing to compare). demand.rs `level_outlook`, Levels.lua `V.Growth`.
	level_forecast = {
		{ now = { 0, 0, 60, 40, 0, 0, 0 }, median = 27.5, before = { 0, 0, 80, 20, 0, 0, 0 }, was = 24, days = 7, ahead = 14, later = { 0, 0, 2967, 7033, 0, 0, 0 }, total = 10000, to = 3450, grow = { { 25, -5055 }, { 28, 0 }, { 35, 7582 }, { 55 } } },
		{ now = { 0, 0, 0, 0, 0, 50, 70 }, median = 60, before = { 0, 0, 0, 0, 0, 55, 45 }, was = 57, days = 7, ahead = 14, later = { 0, 0, 0, 0, 0, 1961, 8039 }, total = 14400, to = 6000, grow = { { 50, -3222 }, { 58, 4400 }, { 60, 9844 } } },
		{ now = { 0, 0, 0, 0, 0, 50, 70 }, median = 60, later = { 0, 0, 0, 0, 0, 4167, 5833 }, total = 10000, grow = { { 58 } } },
		{ now = { 0, 0, 0, 0, 0, 10, 0 }, median = 55, before = { 0, 0, 0, 0, 0, 100, 0 }, was = 55, days = 3, ahead = 14, later = { 0, 0, 0, 0, 0, 10000, 0 }, total = 5000, to = 5500 },
	},
	-- The gold of your sales not collected, the mailbox last read at 1000000
	-- and the time 1007200: the letters there then, how auctions ended, and
	-- { sales, gold, gold at most }. Auctions.lua `A.Waiting`, export.rs
	-- `waiting_sales` (capital-savedvars) with character.rs `waiting`.
	waiting = {
		{ expect = { 0, 0, 0 } },
		{ letters = { n = 3, gold = 1200 }, expect = { 3, 1200, 1200 } },
		{ letters = { n = 1, gold = 500 }, ends = { "7:118:0:s:1000060:y", "8:118:1:s:1000070:y" }, expect = { 3, 1445, 3250 } },
		{ ends = { "8:118:1:s:1000060:y", "8:118:1:s:1000070:m" }, expect = { 0, 0, 0 } },
		{ ends = { "7:118:0:s:999400:y", "7:118:4:s:999500:m", "7:118:0:s:1000060:y" }, expect = { 1, 95, 1900 } },
		{ ends = { "0:119:1:s:1000060:y", "0:119:1:s:1000070:y", "0:119:1:s:1000080:m" }, expect = { 1, 190, 190 } },
		{ ends = { "8:118:1:s:996300:y" }, expect = { 0, 0, 0 } }, -- read over an hour after
	},
	waiting_posts = { "7:118:20:100:992800:24:60::::f", "8:118:1:1000:992800:24:60::::n", "0:119:5:200:992800:24:60::::f" },
}
