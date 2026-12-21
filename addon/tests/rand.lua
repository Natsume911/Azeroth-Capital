-- A small seeded random generator for the randomized tests (the Park and
-- Miller "minimal standard" generator: every step exact in Lua 5.1's
-- numbers). The same seed draws the same cases on every run and every
-- machine; a failing case names its seed and number, and
-- INVARIANT_SEED=<n> draws other cases.
--
--   local R = dofile("rand.lua")
--   local r = R.new(42)
--   r:int(1, 6), r:float(), r:chance(0.3), r:pick({ "a", "b" })

local R = {}
R.__index = R

local M = 2147483647

function R.new(seed)
	local s = math.floor(tonumber(seed) or 1) % (M - 1)
	if s <= 0 then s = s + M - 1 end
	return setmetatable({ s = s, seed = seed }, R)
end

-- The seed a test starts from: its own, moved by INVARIANT_SEED when set.
function R.seed(own)
	local extra = tonumber(os.getenv and os.getenv("INVARIANT_SEED") or nil)
	return extra and (own * 7919 + extra) or own
end

function R:next()
	self.s = (self.s * 16807) % M
	return self.s
end

-- In [0, 1).
function R:float()
	return (self:next() - 1) / (M - 1)
end

-- A whole number from a to b, both included.
function R:int(a, b)
	return a + math.floor(self:float() * (b - a + 1))
end

-- A number from a to b (b excluded).
function R:range(a, b)
	return a + self:float() * (b - a)
end

function R:chance(p)
	return self:float() < p
end

function R:pick(list)
	return list[self:int(1, #list)]
end

-- `f(self)` with chance `p`, else nil.
function R:maybe(p, f)
	if self:chance(p) then return f(self) end
	return nil
end

-- Runs `cases` cases of the property `f(r, i)` (nil when the case holds,
-- else what broke) from `seed`; stops at the first that breaks. Errors in
-- the code under test count as broken. Returns nil, or the message with
-- the seed and the case.
function R.check(name, seed, cases, f)
	local r = R.new(R.seed(seed))
	for i = 1, cases do
		local ok, err = pcall(f, r, i)
		if not ok then return string.format("%s: case %d of seed %s raised: %s", name, i, tostring(r.seed), tostring(err)) end
		if err then return string.format("%s: case %d of seed %s: %s", name, i, tostring(r.seed), tostring(err)) end
	end
	return nil
end

return R
