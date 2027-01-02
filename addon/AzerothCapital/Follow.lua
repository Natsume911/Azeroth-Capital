-- Azeroth Capital — «Seguimi» / "Follow me": what the player starts stays on
-- screen until it is finished, one step at a time, with one button.
--
-- Two things can be followed, by a click of the player's:
--   * a profession on its way to 300 («Portami a 300»: the bar over the
--     game's profession window, the profession's card, /ac follow);
--   * the recipes whose materials the player asked to buy («Compra i
--     materiali» in the profession window), through to their sale.
-- The recipes come first: a profession followed waits for them and goes on
-- after.
--
-- The step is worked out from what is true now, never from a script: what
-- the bags, the bank and the mailbox hold, the gold less the reserve, the
-- skill, the window that is open. So a step done another way is simply no
-- longer there. In order: the profession never opened, the rank to learn,
-- the recipe to learn; where the player stands (the mailbox, a merchant, the
-- bank, the auction house, the profession window), then: craft when the
-- bags hold it all, else the bank, the auction house, the mailbox, a
-- merchant, and the crafts there are. With gold short: what to sell first;
-- with nothing to sell, the guide's best way to earn, and the line under it
-- says what is missing.
--
-- It is the first of the guide's steps (Session.lua S.Card), so Today, the
-- bar on screen (Hud.lua: shown while something is followed) and the Next
-- step key all say and do the same. It buys, crafts, posts and learns
-- nothing by itself: each is the player's click, as everywhere.
--
--   F.Path(slug)     follow a profession
--   F.Craft(set)     follow a recipe (NativeCraft.lua K.Set's)
--   F.Take(list)     follow the recipes the player starts buying for
--   F.Drop(spell)    a recipe no longer followed
--   F.Stop()         stop: the recipes, else the profession
--   F.Get()          what is followed now ("path" or "craft"), and its record
--   F.IsPath(slug)   a profession is (that one)
--   F.Task(tasks)    the step, as one of the guide's tasks; nil when it waits
--   F.BarText()      its line on the bar and how far it is (0 to 1)
--   F.Rec()          what the auction house's strip buys for it
--   F.VendorLines()  what it buys from a merchant
--   F.BankNeeds(add) what it takes from the bank

local _, ns = ...

local F = {}
ns.Follow = F
local function T(it, en) return ns.T(it, en) end
local function num(v) return tonumber(v) or 0 end
local function crafts(n) return n .. " " .. (n == 1 and T("creazione", "craft") or T("creazioni", "crafts")) end

-- The recipes followed at once, at most: asked one by one, and with those
-- the shopping list buys for (F.Take).
F.RECIPES = 8
F.TAKEN = 24
-- A followed recipe nobody touched for this long is let go at the login.
F.DAYS = 7

-- --------------------------------------------------------- what is followed

local function store()
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return nil end
	if type(c.follow) ~= "table" then return nil, c end
	return c.follow, c
end

local function recipes(s)
	return type(s) == "table" and type(s.craft) == "table" and type(s.craft.r) == "table" and s.craft.r or {}
end

local function inBags(id) return (C_Item and C_Item.GetItemCount and num(C_Item.GetItemCount(id, false))) or 0 end
local function inBank(id) return math.max(0, ((C_Item and C_Item.GetItemCount and num(C_Item.GetItemCount(id, true))) or 0) - inBags(id)) end

local function record(spell)
	local C, A = ns.CraftQueue, ns.Artisans
	local r = C and C.Record and C.Record(spell) or A and A.Record and A.Record(spell)
	if type(r) ~= "table" then
		r = ns.db and type(ns.db.schematics) == "table" and ns.db.schematics[spell]
	end
	return type(r) == "table" and r or nil
end

-- The profession of the character with this key: its record.
local function profession(slug)
	local c = ns.Char and ns.Char()
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		if ns.ProfessionSlug(p.name) == slug then return p end
	end
	return nil
end

function F.Get()
	local s = store()
	if not s then return nil end
	if #recipes(s) > 0 then return "craft", s.craft end
	if F.IsPath() then return "path", s.path end
	return nil
end

-- Whether a profession is followed (that one), its recipes waiting or not.
-- (One the character no longer has is not.)
function F.IsPath(slug)
	local s = store()
	local p = s and type(s.path) == "table" and s.path.p or nil
	return type(p) == "string" and (slug == nil or p == slug) and profession(p) ~= nil
end
-- The profession's key, or nil.
function F.Slug()
	return F.IsPath() and store().path.p or nil
end
-- Whether the profession is what is followed now (no recipe before it).
local function pathNow() return F.Get() == "path" end

local function changed()
	ns.Touch()
	if ns.Meter then ns.Meter.Went() end
	local U = ns.Hud
	if U and U.Update then
		-- (A bar closed by hand comes back for what was just started.)
		U.away = nil
		if ns.Debounce then ns.Debounce("hud", 0.1, U.Both) else ns.Safe(U.Both) end
	end
	-- The auction house's strip, when it was on what was followed.
	local A = ns.NativeAuction
	if A and A.recipe and (A.recipe.follow or A.recipe.followed) then A.recipe = F.Rec() end
	for _, w in ipairs({ ns.Terminal or false, A or false }) do
		if w and w.Refresh then ns.Safe(w.Refresh) end
	end
	local K = ns.NativeCraft
	if K and K.RefreshBar then ns.Safe(K.RefreshBar) end
end

-- Follows a profession to 300. Whether it does (nil: the character has no
-- such profession, or it rises by gathering alone).
function F.Path(slug)
	local s, c = store()
	local p = slug and profession(slug)
	if not (c and p) or not F.CanPath(slug) then return nil end
	if not s then s = {} c.follow = s end
	local L = ns.Leveling
	if L and L.Off and L.Off(slug) and L.SetOff then L.SetOff(slug, false) end
	local skill = L and L.Current and select(3, L.Current(slug)) or nil
	s.path = { p = slug, at = ns.Now(), from = num(skill or p.rank) }
	changed()
	return true
end

-- Whether a profession can be followed: it has a path of recipes to 300, or
-- would have one once opened, and is not at its end.
local GATHERED = { herbalism = true, skinning = true, fishing = true, mining = true }
function F.CanPath(slug)
	local p = slug and not GATHERED[slug] and profession(slug)
	return p and num(p.rank) < 300 or false
end

-- Follows a recipe the player asked the materials of (`r`: NativeCraft.lua
-- K.Set's: spell, name, crafts, from, opts). One already followed takes the
-- new count. The stretch of a profession that is followed is not a recipe
-- of its own: the profession has it. `quiet`: F.Take's, one of several.
function F.Craft(r, quiet)
	local s, c = store()
	if not (c and type(r) == "table" and tonumber(r.spell) and num(r.crafts) > 0) then return nil end
	if r.from == "path" and F.IsPath() then
		local step = F.PathStep()
		if step and step.spell == r.spell then
			changed()
			return true
		end
	end
	if not s then s = {} c.follow = s end
	local list = recipes(s)
	local opts = type(r.opts) == "table" and r.opts or {}
	-- (`h`: what the bags held of its product before: that is the player's own,
	-- and is not what there is to post at the end.)
	local out = num((record(r.spell) or {}).out)
	local e = { s = tonumber(r.spell), n = math.floor(num(r.crafts)), made = 0, from = r.from, t = ns.Plain(r.name or ""), c = opts.ceilings, v = opts.vendor, at = ns.Now(), h = out > 0 and inBags(out) or nil }
	for k, x in ipairs(list) do
		if x.s == e.s then
			e.h, e.b = x.h, x.b
			-- (Bought for again with the first ones all made: these after
			-- them, all to sell together.)
			if quiet then e.n, e.made = num(x.made) + e.n, num(x.made) end
			list[k] = e
			if not quiet then changed() end
			return true
		end
	end
	-- (Those already made and sold make room.)
	if #list > 0 and (F.State() or {}).done then list = {} end
	if #list >= (quiet and F.TAKEN or F.RECIPES) then
		if quiet then return nil end
		ns.Flash(string.format(T("Seguo già %d ricette: questa non sta nella barra sullo schermo.", "%d recipes are followed already: this one is not on the bar on screen."), #list))
		return nil
	end
	list[#list + 1] = e
	local d = ns.AppData and ns.AppData()
	s.craft = { r = list, at = type(s.craft) == "table" and s.craft.at or ns.Now(), plan = type(s.craft) == "table" and s.craft.plan or d and tostring(ns.AppBasis(d) or d.generated) or nil }
	if not quiet then changed() end
	return true
end

-- The recipes whose materials the player starts buying (Basket.lua): each is
-- followed from here to its sale, so that what comes after the shopping is
-- on screen too. One followed already stays as it is.
function F.Take(list)
	local s, any = store(), false
	if #recipes(s) > 0 and (F.State() or {}).done then
		s.craft = nil
		ns.Touch()
	end
	for _, r in ipairs(list) do
		if num(F.Left(r.spell)) == 0 and F.Craft(r, true) then any = true end
	end
	if any then changed() end
	return any
end

-- Something was bought for a recipe followed: of a craft of the plan, what is
-- bought is from then on made, whatever the next plan says (F.Renew).
function F.Begun(spell)
	for _, x in ipairs(recipes(store())) do if x.s == spell and not x.b then x.b = true ns.HeldMoved() end end
end

function F.Drop(spell)
	local s = store()
	local list = recipes(s)
	for k, x in ipairs(list) do
		if x.s == spell then
			table.remove(list, k)
			if #list == 0 then s.craft = nil end
			changed()
			return true
		end
	end
	return false
end

-- Stops what is followed now: the recipes, and the profession goes on; else
-- the profession.
function F.Stop()
	local s, c = store()
	if not s then return false end
	if #recipes(s) > 0 then s.craft = nil else s.path = nil end
	if not (s.craft or s.path) then c.follow = nil end
	changed()
	return true
end

-- The button of a profession: what it says, what it does, its hover.
function F.Label(slug)
	return F.IsPath(slug) and T("Smetti di seguire", "Stop following") or T("Portami a 300", "Take me to 300")
end
function F.Toggle(slug)
	if not F.IsPath(slug) then return F.Path(slug) end
	local s, c = store()
	s.path = nil
	if not s.craft then c.follow = nil end
	changed()
	return true
end
function F.Tip(slug)
	if F.IsPath(slug) then
		return { F.Label(slug), T("I suoi passi non stanno più nella barra sullo schermo; il percorso resta qui e in Oggi.", "Its steps leave the bar on screen; the path stays here and in Today.") }
	end
	return { F.Label(slug), T("Un passo alla volta nella barra sullo schermo: cosa comprare, dove andare, cosa creare. Resta lì finché non sei a 300 o non la fermi. Compri e crei sempre tu, con un clic.",
		"One step at a time in the bar on screen: what to buy, where to go, what to craft. It stays there until you are at 300 or you stop it. You always buy and craft yourself, with a click.") }
end

-- --------------------------------------------------------------- the counts

local function knows(spell)
	local c = ns.Char and ns.Char()
	return type(c) == "table" and type(c.recipes) == "table" and c.recipes[spell] ~= nil
end
local function craftable(spell)
	local C = ns.CraftQueue
	return knows(spell) and num(C and C.Craftable and C.Craftable(spell)) or 0
end
-- The units a craft makes on average.
local function yieldOf(s)
	local least = math.max(1, num(s.min))
	return (least + math.max(least, num(s.max))) / 2
end
-- The recipe the character knows that makes an item: { spell, name, yield }.
local function maker(item)
	local best
	for spell in pairs(ns.Char().recipes or {}) do
		local s = ns.db.schematics and ns.db.schematics[spell]
		if type(s) == "table" and tonumber(s.out) == item and (not best or craftable(spell) > craftable(best.spell)) then
			best = { spell = spell, name = ns.Plain(s.name or ""), yield = yieldOf(s), prof = s.prof }
		end
	end
	return best
end

-- The essences of `need` that the other one of their tier, held, gives (the
-- addon buys the cheaper of the two): Leveling.lua L.FromHeld's { [the one
-- needed] = { i (the one held), n, made } }.
local function others(need)
	local L, D, P = ns.Leveling, ns.Disenchant, ns.Planner
	local have = L and L.FromHeld and D and D.EssencePair and P and P.Have and P.Have()
	if not have then return {} end
	local short, uses = {}, {}
	for id, n in pairs(need) do
		uses[#uses + 1] = { id, n }
		if D.EssencePair(id) and n > have(id) then short[id] = n - have(id) end
	end
	return next(short) ~= nil and L.FromHeld({ steps = { { m = uses } } }, short, true) or {}
end
-- Of them, the one to split or combine now: `st.split` = { i (the essence
-- held), item (the one it gives), n (units to use now), made (what they
-- give) } once it is in the bags; else what holds it is what to take first.
local function convert(st)
	for id, h in pairs(others(st.need)) do
		local greater = h.made > h.n
		local n = math.min(h.n, inBags(h.i))
		if not greater then n = n - n % 3 end
		if n > 0 then
			st.split = { i = h.i, item = id, n = n, made = greater and n * 3 or n / 3, greater = greater }
		else
			st.need[h.i] = num(st.need[h.i]) + h.n
		end
	end
end

-- `need`: { [itemID] = units the bags should hold }. What of it is in the
-- bank and what waits at the mailbox (`have`: Planner.lua P.Have's count).
local function elsewhere(need)
	local have = ns.Planner and ns.Planner.Have and ns.Planner.Have() or inBags
	local bank, mail = 0, 0
	for id, n in pairs(need) do
		local short = n - inBags(id)
		if short > 0 then
			local b = math.min(short, inBank(id))
			bank = bank + b
			mail = mail + math.min(short - b, math.max(0, have(id) - inBags(id) - inBank(id)))
		end
	end
	return bank, mail
end

-- The gold there is to spend: what the plan's shopping would take too, when
-- it is this the player chose to do.
local function budget()
	local S = ns.Sets
	if S and S.Budget then return num((S.Budget())) end
	return GetMoney and GetMoney() or 0
end

-- ----------------------------------------------------------- how it stands

function F.PathStep(slug)
	local s = store()
	slug = slug or s and type(s.path) == "table" and s.path.p
	local L, C = ns.Leveling, ns.CraftQueue
	if not (slug and L and C and C.PathStep) then return nil end
	local path, _, skill, max, name = L.Current(slug)
	if not path then return nil end
	return C.PathStep(name, skill, max), path, skill, max, name
end

-- Why a path with no step goes no further for now: the level a rank asks
-- (second value: true), no recipe that gives points.
local function stopText(slug, skill, max)
	local P = ns.Planner
	local rank = skill >= max and P and P.StopRank and P.StopRank(slug, skill) or nil
	if rank then return string.format(T("il rango %s chiede il livello %d", "the %s rank asks for level %d"), P.RankName(rank.key), rank.level), true end
	return T("nessuna ricetta che conosco dà punti ora", "no recipe I know of gives points now"), false
end

-- Why a profession has nothing to follow now; nil when it has a step (to
-- open it and to see its trainer are two) or is at its end.
function F.NoStep(slug)
	local step, path, skill, max = F.PathStep(slug)
	if step or not path or path.closed or skill >= (tonumber(path.target) or 300) then return nil end
	local why, rank = stopText(slug, skill, max)
	return (rank or not path.visit) and why or nil
end

-- A profession: { label, name (the game's), skill, max, target, open (to
-- open first), done, rank, learn, spell, recipe, crafts (of the stretch),
-- ready (those the bags allow), to (the skill it ends at), lines (to buy at
-- the auction house now), vendor, fit (the crafts the gold and the goods held
-- make), sub (a material to make first), need, bank, mail, short }.
local function pathState(p)
	local L = ns.Leveling
	local own = profession(p.p)
	local st = { k = "path", slug = p.p, label = ns.Plain((ns.ProfessionLabel and ns.ProfessionLabel(p.p)) or p.p), from = num(p.from), lines = {}, vendor = {}, need = {}, target = 300 }
	if not own then
		st.gone = true
		return st
	end
	st.skill, st.max, st.name = num(own.rank), num(own.max), own.name
	local step, path, skill, max, name = F.PathStep()
	if path then st.skill, st.max, st.name, st.target = skill, max, name, tonumber(path.target) or 300 end
	local purse = GetMoney and num(GetMoney()) or 0
	if step and step.rank then
		st.rank = step.rank
		-- (The app's path names no fee: what the trainer's window asked.)
		local x, Tr = step.rank.step or {}, ns.Trainer
		local fee = num(tonumber(x.fee) or Tr and Tr.RankFee and Tr.RankFee(p.p, { key = x.rank, cap = x.b, level = x.lv, from = x.fs }, st.max)) - purse
		if fee > 0 then st.lesson, st.short, st.sell = true, fee, L.SellFirst(path, {}, fee) end
		return st
	end
	if not path or path.closed then
		st.open = true
		return st
	end
	if not step then
		-- Its end; or as far as it goes for now: a trainer never read, the
		-- level a rank asks, no recipe that gives points.
		local why, rank = stopText(p.p, st.skill, st.max)
		if st.skill >= st.target then
			st.done = true
		elseif path.visit and not rank then
			st.visit = true
		else
			st.stop = why
		end
		return st
	end
	st.spell, st.recipe, st.crafts, st.enchant = step.spell, step.name, step.crafts, step.enchant
	st.ready = step.known and num(step.ready) or 0
	st.to = step.row and num(step.row.to) or nil
	st.tool = step.tool
	if not step.known and step.learn then
		st.learn, st.row = step.learn, step.row
	elseif step.part and st.ready == 0 then
		-- (The recipe of a material it makes on the way.)
		st.learn, st.row = step.part.learn, step.part
	end
	st.around = path.around
	local s = { path = path, slug = p.p, rows = step.rows, step = L.StepRows(step.rows), prof = name }
	-- (The stretches after it in the same trip: `now` its own lines among
	-- them, `reach` the skill they all go to, `ahead` how many they are.)
	local buys = L.StepBuys(s, budget(), true)
	st.lines, st.vendor, st.fit, st.note, st.unpriced = buys.lines, buys.vendor, buys.crafts, buys.note, buys.unpriced
	st.now, st.ahead, st.reach, st.asks = buys.now, buys.ahead, buys.to, buys.asks
	-- What the whole stretch asks over the gold there is to spend: what is
	-- sold to go on is sold for all of it, not for one craft at a time.
	local gap = math.max(0, num(buys.asks) - math.max(0, budget()))
	local cap = L.PathCapital(p.p)
	-- (`lesson`: the recipe itself is what the gold does not pay.)
	local l = st.learn
	local lesson = l and l.how ~= "auction" and num(l.have) == 0 and num(l.cost) - purse or 0
	st.lesson = lesson > 0
	if cap and cap.short then
		st.short, st.capital = math.max(cap.missing, lesson), cap.text
	elseif st.lesson then
		st.short = lesson
	elseif st.ready == 0 and num(st.fit) == 0 and num(buys.missing) > 0 then
		st.short = buys.missing
	end
	if st.short then
		-- Anything held that covers it; else what the profession made, which
		-- is to be sold anyway.
		st.sell = L.SellFirst(path, {}, math.max(gap, st.short))
		if not (st.sell and st.sell.total >= st.short) then st.sell = L.SellFirst(path, {}, st.short, true) end
	elseif gap > 0 and st.ready == 0 and #st.lines > 0 and not st.learn and num(st.fit) < num(buys.asked) then
		-- The gold pays a part of it: what the profession made is sold before
		-- the shopping, when that pays a good part more.
		local sell = L.SellFirst(path, {}, gap, true)
		local more = sell and math.floor(math.min(gap, sell.total) / (buys.asks / buys.asked)) or 0
		if more >= math.max(1, num(st.fit) * L.TOP_UP) then st.sell, st.more = sell, more end
	end
	-- What the bags should hold: a craft's reagents for the stretch; of a
	-- material made on the way, its own reagents for those still to make.
	local many = math.max(1, num(st.crafts))
	local x = step.row and step.row.step
	local rows = type(x) == "table" and type(x.m) == "table" and x.m or {}
	local planned = type(x) == "table" and math.max(1, num(x.x)) or 1
	local scale = {}
	for _, m in ipairs(rows) do
		local n = math.ceil(num(m[2]) / planned * many * (scale[num(m[8])] or 1) - 1e-9)
		st.need[m[1]] = num(st.need[m[1]]) + n
		if m[7] == "craft" then
			local lack = math.max(0, n - inBags(m[1]))
			scale[m[1]] = n > 0 and lack / n or 0
			local by = lack > 0 and maker(m[1])
			if by then
				local make = math.min(math.ceil(lack / by.yield), craftable(by.spell))
				-- (The deepest first: it is what the one above is made of.)
				if make > 0 then st.sub = { spell = by.spell, name = by.name, n = make, prof = by.prof or name, item = m[1] } end
			end
		end
	end
	if #rows == 0 then
		local r = step.spell and record(step.spell)
		for _, g in ipairs(r and type(r.r) == "table" and r.r or {}) do st.need[g[1]] = math.max(1, num(g[2])) * many end
	end
	-- (The recipe itself, bought and not in the bags yet.)
	if l and l.item then st.need[l.item] = 1 end
	convert(st)
	st.bank, st.mail = elsewhere(st.need)
	return st
end

-- The plan's line of a recipe whose materials its window never showed here.
local function planned(spell)
	for _, c in ipairs(ns.AppData() and ns.Lists().crafts or {}) do if tonumber(c.spell) == spell then return c end end
	return nil
end
-- What the crafts still to make of the recipes followed take of an item,
-- held or not (Native.lua N.Spare: never offered for sale meanwhile).
local function keeps()
	local need, todo = {}, {}
	local kind, f = F.Get()
	for _, x in ipairs(kind == "craft" and f.r or {}) do
		local left = math.max(0, num(x.n) - num(x.made))
		local sch = left > 0 and record(x.s)
		if left > 0 then todo[#todo + 1] = { spell = x.s, n = left, line = not (sch and sch.r) and x.from == "plan" and planned(x.s) or nil } end
	end
	if #todo > 0 and ns.Sets and ns.Sets.TakesAll then ns.Sets.TakesAll(todo, nil, need) end
	-- (Bought as the other essence of its tier: that one, until it is split.)
	for _, h in pairs(others(need)) do need[h.i] = num(need[h.i]) + h.n end
	return need
end
function F.Keeps(item) return num(ns.Memo("follow:keeps", keeps, true)[item]) end

-- The recipes: { r = { { spell, name, left, made, n, ready, prof } }, made,
-- total, set (Sets.lua's), lines, vendor, fit, need, bank, mail, sell (the
-- products to post: { i, n, name }), done }.
local function craftState(f)
	local A = ns.NativeAuction
	local st = { k = "craft", r = {}, made = 0, total = 0, lines = {}, vendor = {}, need = {}, bank = 0, mail = 0 }
	local recs = {}
	local todo = {}
	for _, x in ipairs(f.r) do
		local left = math.max(0, num(x.n) - num(x.made))
		local sch = record(x.s)
		local _, waits, again = ns.Home.Cooldown(x.s)
		st.made, st.total = st.made + num(x.n) - left, st.total + num(x.n)
		local e = { spell = x.s, name = x.t ~= "" and x.t or sch and ns.Plain(sch.name or "") or ("#" .. x.s), left = left, made = num(x.made), n = num(x.n), from = x.from,
			ready = (left > 0 and not waits) and math.min(left, craftable(x.s)) or 0, prof = sch and sch.prof, out = sch and num(sch.out) > 0 and num(sch.out) or nil,
			known = knows(x.s), again = waits and again or nil, yield = sch and yieldOf(sch) or 1, had = num(x.h) }
		st.r[#st.r + 1] = e
		if left > 0 then
			recs[#recs + 1] = { spell = x.s, crafts = left, from = x.from, begun = x.b, name = e.name, opts = { ceilings = x.c, vendor = x.v } }
			todo[#todo + 1] = { spell = x.s, n = left, e = e, line = not (sch and sch.r) and x.from == "plan" and planned(x.s) or nil }
		end
	end
	-- (A material it makes itself: those held, and what the others are made
	-- of. Sets.lua S.TakesAll.)
	for k, r in ipairs(ns.Sets.TakesAll(todo, nil, st.need)) do todo[k].e.first = r.first end
	if #recs == 0 then
		-- All made: what they made, to post, where the auction house is what
		-- pays for it.
		local C = ns.CraftQueue
		for _, e in ipairs(st.r) do
			local n = e.out and e.from ~= "path" and math.min(inBags(e.out) - e.had, math.ceil(e.made * e.yield)) or 0
			local v = n > 0 and C and C.Value and C.Value(e.spell)
			if n > 0 and not (A and A.Kept and A.Kept(e.out)) and (not v or v.outlet == nil or v.outlet == "auction") and not st.sell then
				st.sell = { i = e.out, n = n, name = e.name }
			end
		end
		st.done = not st.sell or nil
		return st
	end
	st.rec = #recs > 1 and { recipes = recs } or recs[1]
	st.rec.followed = true
	local set = A and A.RecipeSet and A.RecipeSet(st.rec) or nil
	st.set, st.fit = set, set and set.fit or 0
	for _, e in ipairs(set and set.lines or {}) do
		if num(e.need) > 0 and num(e.max) > 0 then st.lines[#st.lines + 1] = e end
	end
	for _, e in ipairs(set and set.merchant or {}) do
		if num(e.need) > 0 then st.vendor[#st.vendor + 1] = { i = e.i, n = e.need, name = e.name, max = e.max } end
	end
	convert(st)
	st.bank, st.mail = elsewhere(st.need)
	return st
end

-- The crafts what is held of a recipe's materials makes (a merchant's left
-- out: they are there any time).
local function heldFor(spell)
	local sch, held, k = record(spell), ns.Sets.Holdings(true), nil
	for _, g in ipairs(type(sch) == "table" and type(sch.r) == "table" and sch.r or {}) do
		if num(g[2]) > 0 and not (ns.VendorBuyPrice and ns.VendorBuyPrice(g[1])) then k = math.min(k or math.huge, math.floor(held(g[1]) / g[2])) end
	end
	return k or 0
end

-- The app's plan is a new one: the crafts followed from the old one go by
-- it, more or fewer, and one no longer in it is let go. What is bought
-- already is made (F.Begun). (Once the bags are known: `awake`.)
local awake = false
ns.On("BAG_UPDATE_DELAYED", function() awake = true end)
function F.Renew(f)
	local d = ns.AppData()
	local lists = d and ns.Lists()
	local stamp = d and tostring(ns.AppBasis(d) or d.generated)
	if not (awake and stamp) or f.plan == stamp then return end
	local who = type(lists.plan) == "table" and lists.plan.who
	local guid = UnitGUID and UnitGUID("player")
	if type(who) == "string" and who ~= "" and guid and who ~= guid then return end
	local old = f.plan
	f.plan = stamp
	-- (Followed under this plan, or before it was noted which.)
	if not old then return end
	local now = {}
	for _, k in ipairs(type(lists.crafts) == "table" and lists.crafts or {}) do
		local spell = type(k) == "table" and tonumber(k.spell)
		if spell then now[spell] = num(now[spell]) + num(ns.Session.CraftLeft(spell, k.n)) end
	end
	for k = #f.r, 1, -1 do
		local x = f.r[k]
		local left = math.max(0, num(x.n) - num(x.made))
		if x.from == "plan" and left > 0 then
			local to = num(now[x.s])
			if x.b then to = math.max(to, math.min(left, heldFor(x.s))) end
			if to > 0 or num(x.made) > 0 then x.n = num(x.made) + to else table.remove(f.r, k) end
		end
	end
	if #f.r == 0 then
		local s, c = store()
		s.craft = nil
		if not s.path then c.follow = nil end
	end
	ns.HeldMoved()
end

-- What is followed, as it stands now (kept while nothing it reads moves).
function F.State()
	local kind, f = F.Get()
	if kind == "craft" then
		F.Renew(f)
		kind, f = F.Get()
	end
	if not kind then return nil end
	local key = "follow:" .. kind .. ":" .. tostring(kind == "path" and f.p or f.at)
	return ns.Memo(key, function() return kind == "path" and pathState(f) or craftState(f) end)
end

-- The profession as it stands, its recipes waiting for others or not.
function F.PathState()
	if not F.IsPath() then return nil end
	local p = store().path
	return ns.Memo("follow:path:" .. tostring(p.p), function() return pathState(p) end)
end

-- The recipes are made and wait for the auction house: what the bags, the
-- bank, the mailbox or a merchant give the profession that is followed too
-- is made on the way there. Its state, or nil.
local function meanwhile(st)
	local S = ns.Session
	if not (st and st.k == "craft" and st.sell) or S and S.at == "auction" then return nil end
	local p = F.PathState()
	if not p or p.done or p.gone or p.stop then return nil end
	return (num(p.ready) > 0 or p.sub or num(p.bank) > 0 or num(p.mail) > 0 or num(p.fit) > 0 and #p.lines == 0 and #p.vendor > 0) and p or nil
end

-- Whether something of these lines is worth a trip to the auction house: all
-- of them looked for in vain just now (Basket.lua B.Tried) are not.
local function fresh(lines)
	local Ba = ns.Basket
	for _, e in ipairs(lines) do if not (Ba and Ba.Tried(e.i)) then return true end end
	return false
end

-- Whether the recipes followed have something to buy at the auction house now:
-- until then the profession after them waits (Basket.lua).
function F.ToBuy()
	local st = F.State()
	return st ~= nil and st.k == "craft" and fresh(st.lines)
end

-- The recipes can go no further for now (a material nobody sells, a cooldown,
-- the gold): the profession followed after them goes on meanwhile. Its state,
-- or nil. (Asked again while it is worked out, by the bank's list that the
-- recipes' own step reads (F.BankNeeds): not known yet. `asking` is the
-- frame's clock: an error leaves it behind for one frame at most.)
local asking
local function instead(st)
	if not (st and st.k == "craft" and not st.done and F.IsPath()) or asking == ns.Clock() then return nil end
	return ns.Memo("follow:instead", function()
		asking = ns.Clock()
		local p = not meanwhile(st) and not F.Crafts(st) and F.PathState()
		p = p and not (p.done or p.gone or p.stop) and F.Steps(p) and p or false
		asking = nil
		return p
	end) or nil
end

-- Whether the bags allow something of it now: what is made takes a free slot,
-- which nothing bought or collected is to fill (Errands.lua).
function F.Ready()
	local st = F.State()
	st = st and (meanwhile(st) or instead(st)) or st
	if not st then return false end
	if num(st.ready) > 0 or st.sub then return true end
	for _, e in ipairs(st.r or {}) do
		if num(e.ready) > 0 then return true end
		for _, p in ipairs(e.first or {}) do if math.min(p.n, p.craftable) > 0 then return true end end
	end
	return false
end

-- ----------------------------------------------------------------- the step

-- The lines to buy in a few words: «19 Peacebloom, 12 Silverleaf e altri 2».
local function goods(lines, limit)
	local parts = {}
	for k, e in ipairs(lines) do
		if k > (limit or 2) then
			parts[#parts] = parts[#parts] .. string.format(T(" e altri %d", " and %d more"), #lines - k + 1)
			break
		end
		parts[#parts + 1] = string.format("%d %s", num(e.need or e.n), ns.Plain(tostring(e.name or ("#" .. tostring(e.i)))))
	end
	return table.concat(parts, ", ")
end

local function openWindow(name)
	return ns.CraftQueue and ns.CraftQueue.open and ns.Home and ns.Home.Crafting and ns.Home.Crafting(name)
end

-- Where to buy an item from a merchant: the nearest that sells it as much
-- as it takes, met or known to the catalogue (World.lua), never in the other
-- faction's land. nil when none is known.
function F.Merchant(item)
	local W, P, S = ns.World, ns.Places, ns.Session
	local met = S and S.PlaceFor and S.PlaceFor("merchant", item)
	if not (W and W.Merchants and P and P.Nearest) then return met end
	if not W.Loaded() and ns.Home and ns.Home.WantWorld then ns.Home.WantWorld() end
	local mine = (UnitFactionGroup and UnitFactionGroup("player")) or ""
	local list = {}
	for _, m in ipairs(W.Merchants(item)) do
		if m.holds and not m.limit and m.place and num(m.place.map) > 0 and P.Usable(m.place, mine) then list[#list + 1] = m.place end
	end
	return P.Nearest(list) or met
end

-- Who and where, in a few words: «Trainer A, Elwynn Forest».
local function placeText(p)
	return p and p.n and ns.Plain(tostring(p.n)) .. (p.z and (", " .. ns.Plain(tostring(p.z))) or "") or nil
end

-- Something to craft, as the guide's task: at its window its batch (an
-- enchantment, cast on an item of the player's, is picked in the list), else
-- the window to open.
local function craftTask(e, suffix, detail)
	local at = openWindow(e.prof)
	local t = { key = "craft", follow = true, place = "craft", spell = e.spell, n = e.n, prof = e.prof, kind = "follow", name = e.name, item = e.item, here = (at and not e.enchant) or nil,
		title = string.format(T("Crea %d %s%s", "Craft %d %s%s"), e.n, e.name, suffix or ""), detail = detail }
	if at and e.enchant then
		t.button = { kind = "action", label = T("Scegli la ricetta", "Pick the recipe"), short = T("Scegli", "Pick"), run = function() return ns.NativeCraft.Pick(e.spell) end }
	end
	return t
end

-- The button that uses an item of the bags, by the player's own click (a
-- secure button: Home.lua H.Arm). None at a merchant's, the bank, the
-- mailbox or the auction house, where a click on an item does other things:
-- the step says so (`shut`).
local function shut()
	local at = ns.Session and ns.Session.at
	return at and at ~= "craft" and T("Chiudi questa finestra: poi basta un clic qui", "Close this window: then one click here does it") or nil
end
local function useButton(item, label, short)
	if shut() then return { kind = "none" } end
	return { kind = "open", item = item, label = label, short = short }
end

-- What the step's purchases cost, and what for.
local function spend(st)
	local S, lines = ns.Session, {}
	if not (S and S.SpendWords) then return nil end
	for k, e in ipairs(st.lines) do
		-- (A path's lines have their ceiling alone: at what they go for now.)
		local min, market = ns.GetPrice(e.i)
		lines[k] = { uses = e.uses, cost = tonumber(e.cost) or num(e.need or e.n) * num(min or market or e.max) }
	end
	-- (Its count is in the bar's line: the average, the materials a few more.)
	return S.SpendWords(lines, st.k == "path" and { { fit = st.recipe and st.fit, what = st.recipe } } or nil)
end

-- At the mailbox, with what is waited for only in another player's letter
-- (or one to pay on delivery): that one the player opens.
local function byHand()
	local S, E = ns.Session, ns.Errands
	if not (S and S.at == "mail" and E and E.MailCount() == 0 and select(2, E.PlayerLetters())) then return nil end
	return { key = "mailgo", follow = true, place = "mail", button = { kind = "none" },
		title = T("Apri tu la lettera: dentro c'è quello che serve", "Open the letter yourself: what you need is inside") }
end

-- The steps both kinds share, once what is theirs alone is out of the way.
-- `makes`: what the bags allow now ({ spell, n, name, prof, item, enchant }),
-- in order; `whole`: they are all there is to make.
local function gather(st, tasks, makes, whole, suffix)
	local S, E, V = ns.Session, ns.Errands, ns.Vendor
	local at = S and S.at
	-- The last free slot is for what is made of the materials there already.
	if makes[1] and V and V.FreeSlots and V.FreeSlots() == 1 then return craftTask(makes[1], suffix, makes[1].detail) end
	-- Where the player stands, first.
	if at == "mail" and E and (E.mailRunning or E.MailCount() > 0) then
		for _, t in ipairs(tasks or {}) do
			if t.key == "mail" then return { key = "mail", follow = true, place = "mail", here = true, title = t.title } end
		end
	elseif at == "merchant" and E and E.Buys() then
		return { key = "merchant", follow = true, place = "merchant", here = true, title = string.format(T("Compra %s da un mercante", "Buy %s from a merchant"), goods(E.VendorList())) }
	elseif at == "bank" and E and (E.bankRunning or #E.InBank() > 0) then
		local hand = E.ByHand(E.InBank())
		return { key = "bank", follow = true, place = "bank", here = true, title = hand or T("Prendi i materiali dalla banca", "Take the materials from the bank"), button = hand and { kind = "none" } or nil }
	end
	for _, e in ipairs(makes) do
		if at == "craft" and openWindow(e.prof) then return craftTask(e, suffix, e.detail) end
	end
	at = S and S.Where()
	local cost, alts = spend(st), ns.Alts and ns.Alts.StepText(st.lines) or nil
	-- What the shopping list has just looked for in vain (nobody sells it, or
	-- too dear: Basket.lua B.Tried) sends nobody back there: on with what
	-- there is, and only then that.
	local fresh, Ba = {}, ns.Basket
	for _, e in ipairs(st.lines) do if not (Ba and Ba.Tried(e.i)) then fresh[#fresh + 1] = e end end
	local vain = #fresh == 0
	local buy = #st.lines > 0 and { key = "buy", follow = true, place = "auction", what = "materials", count = vain and #st.lines or #fresh, item = (fresh[1] or st.lines[1]).i,
		title = string.format(T("Compra all'asta %s", "Buy at the auction house: %s"), goods(vain and st.lines or fresh)),
		detail = (cost and cost .. (alts and " · " .. alts or "") or alts or st.note or "") .. (num(st.ahead) > 0 and st.reach and string.format(T(" · basta fino a %d", " · lasts to %d"), st.reach) or ""),
		tip = cost and st.note or nil } or nil
	if buy and buy.detail == "" then buy.detail = nil end
	if at == "auction" then
		if buy and not vain then return buy end
		-- Nothing left to buy: what is ready to post, while the player is here.
		for _, t in ipairs(tasks or {}) do
			-- (Not what only the bank holds.)
			if t.key == "sell" and not t.costs and num(t.count) > num(t.bank) then return t end
		end
	end
	if whole and makes[1] then return craftTask(makes[1], suffix, makes[1].detail) end
	-- (What the next stretches ask alone is no reason to go there.)
	if st.now == 0 then buy = nil end
	if num(st.fit) > 0 or #makes > 0 then
		if num(st.bank) > 0 then return { key = "bank", follow = true, place = "bank", title = T("Prendi i materiali dalla banca", "Take the materials from the bank") } end
		if buy and not vain then return buy end
		if num(st.mail) > 0 then return byHand() or { key = "mailgo", follow = true, place = "mail", title = T("Ritira i materiali dalla posta", "Collect the materials at the mailbox") } end
		if #st.vendor > 0 then
			local e = st.vendor[1]
			local spot = F.Merchant(e.i)
			return { key = "merchant", follow = true, place = "merchant", item = e.i, spot = spot, detail = placeText(spot),
				title = string.format(T("Compra %s da un mercante", "Buy %s from a merchant"), goods(st.vendor)) }
		end
	elseif buy and not vain and st.learn then
		return buy
	end
	if st.split then
		-- (A click on it each: one essence at a time is the game's own.)
		local e = st.split
		local name, gives = ns.Items.Name(e.i) or ("#" .. e.i), ns.Items.Name(e.item) or ("#" .. e.item)
		return { key = "split", follow = true, item = e.i, title = string.format(e.greater and T("Dividi %d %s", "Split %d %s") or T("Unisci %d %s", "Combine %d %s"), e.n, name),
			detail = shut() or string.format(T("ne vengono %d %s: un clic alla volta", "they give %d %s: one click at a time"), e.made, gives),
			button = useButton(e.i, e.greater and T("Dividi", "Split") or T("Unisci", "Combine")) }
	end
	if makes[1] then return craftTask(makes[1], suffix, makes[1].detail) end
	-- (All of it looked for in vain: F.Waits says what, and the guide goes on
	-- with something else.)
	return nil
end

-- What to sell to pay the next step, or to pay more of it at once: one
-- good at a time.
local function sellFirst(st)
	local x = st.sell and type(st.sell.lines) == "table" and st.sell.lines[1]
	if not x then return nil end
	local merchant = num(x.merchant) > num(x.auction)
	local S = ns.Session
	-- (Any merchant buys it: the nearest met, not one who sells it.)
	local t = { key = "sell", follow = true, place = merchant and "merchant" or "auction", item = x.i, count = x.n, spot = merchant and S and S.PlaceFor and S.PlaceFor("merchant") or nil,
		title = string.format(T("Vendi prima %s", "Sell first %s"), ns.Leveling.SellLineText(x)),
		detail = st.short and string.format(T("mancano %s per il prossimo passo", "%s short of the next step"), ns.Coins(st.short))
			or ns.Words(T("così l'oro paga %d creazioni invece di %d", "so your gold pays %d crafts instead of %d"), num(st.fit) + st.more, num(st.fit)) }
	if merchant then
		if S and S.Where() == "merchant" then t.button = ns.Errands.SellButton({ [x.i] = x.n }) end
	elseif S and S.Where() == "auction" then
		t.button = ns.NativeAuction.SellButton(x.i, x.n)
	end
	return t
end

local function stopButton(label, after)
	return { kind = "action", label = label, run = function()
		F.Stop()
		if after then after() end
		return true
	end }
end
-- Finished: the next thing worth doing is Today's first line.
local function onward()
	return stopButton(T("Prossima mossa", "Next move"), function()
		if not F.Get() and ns.Terminal and ns.Terminal.ShowTab then ns.Terminal.ShowTab("today") end
	end)
end

-- A material no price is known of: read at the auction house, unless a scan
-- just made there has none of it (nobody sells it: F.Waits says so).
local function readPrice(item, name)
	local Sc = ns.Scan
	local scan = Sc and Sc.ForHouse and Sc.ForHouse(Sc.Market())
	if scan and ns.Now() - num(scan.at) < 2 * 3600 then return nil end
	return { key = "prices", follow = true, place = "auction", item = item, title = string.format(T("Leggi il prezzo di %s alla casa d'aste", "Read the price of %s at the auction house"), ns.Plain(tostring(name or ""))) }
end

-- At the trainer's window: the one click of its panel (Trainer.lua), as the
-- step `title`; nil elsewhere, or with nothing to learn there now.
local function lessons(st, title)
	local Tr = ns.Trainer
	if not (Tr and Tr.Here()) then return nil end
	local list, total, over = Tr.Lessons()
	if #list == 0 then return nil end
	return { key = "learn", follow = true, place = "trainer", prof = st.name, title = title,
		detail = over and ns.Errands.FromReserve(over) or #list > 1 and string.format(T("%d ricette del percorso, %s", "%d recipes of the path, %s"), #list, ns.Coins(total)) or nil,
		button = { kind = "action", label = #list > 1 and T("Impara tutte", "Learn them all") or T("Impara", "Learn"), short = T("Impara", "Learn"), run = function() return Tr.LearnAll() > 0 end } }
end

local function pathTask(st, tasks)
	local L = ns.Leveling
	if st.gone then return nil end
	if st.done then
		return { key = "followed", follow = true, title = string.format(T("Sei arrivato: %s %d", "You are there: %s %d"), st.label, st.skill),
			detail = st.skill > st.from and string.format(T("Eri partito da %d", "You started at %d"), st.from) or nil, button = onward() }
	end
	-- A lesson the gold does not pay yet: what there is to sell comes first,
	-- and with nothing to sell the step says what is missing.
	local first = st.lesson and sellFirst(st)
	if first then return first end
	local missing = st.lesson and string.format(T("mancano %s per il prossimo passo", "%s short of the next step"), ns.Coins(st.short)) or nil
	if st.rank then
		local step = st.rank.step
		local learn = lessons(st, L.RankTitle(step))
		if learn then return learn end
		local place = L.RankPlace(st.slug, step) or L.TrainerPlace(st.slug)
		return { key = "rank", follow = true, place = "trainer", spot = place, title = L.RankTitle(step), detail = missing or placeText(place) }
	end
	if st.open then
		return { key = "craft", follow = true, place = "craft", prof = st.name, kind = "follow", title = string.format(T("Apri %s: leggo le ricette che sai", "Open %s: I read the recipes you know"), st.label) }
	end
	if st.visit then
		local spot = L.TrainerPlace(st.slug)
		return { key = "learn", follow = true, place = "trainer", prof = st.name, spot = spot, detail = placeText(spot),
			title = string.format(T("Vai dall'istruttore di %s: leggo cosa insegna", "Go to the %s trainer: I read what they teach"), st.label) }
	end
	if st.stop then return nil end
	local suffix = st.to and not st.tool and string.format(T(" (fino a %d)", " (to %d)"), st.to) or ""
	if st.learn then
		-- The recipe first: bought at the auction house with the rest of the
		-- step's shopping, else where it is learned. (Bought already: where it
		-- waits, the bank or the mailbox.)
		local held = st.learn.item and num(st.learn.have) > 0
		local away = not held and st.learn.item and num(ns.Planner.Have()(st.learn.item)) > 0
		if not held and (st.learn.how == "auction" or away) then
			local t = gather(st, tasks, {}, false, suffix)
			if t then return t end
			if away then
				local bank = inBank(st.learn.item) > 0
				return not bank and byHand() or { key = bank and "bank" or "mailgo", follow = true, place = bank and "bank" or "mail",
					title = string.format(bank and T("Prendi %s dalla banca", "Take %s from the bank") or T("Ritira %s dalla posta", "Collect %s at the mailbox"), st.learn.name or ns.Items.Name(st.learn.item) or ("#" .. st.learn.item)) }
			end
		end
		local how = not held and (st.learn.how == "vendor" and "merchant" or st.learn.how == "auction" and "auction" or "trainer") or nil
		if how ~= "auction" then
			-- (Whom to go to; a merchant's name is in the step's own words.)
			local spot, sure = L.LearnPlace(st.row, st.slug)
			-- (At the trainer's window: its panel's one click, Trainer.lua.)
			local learn = how == "trainer" and lessons(st, L.LearnTitle(st.row))
			if learn then return learn end
			return { key = "learn", follow = true, place = how, item = st.learn.item, prof = st.name, spot = spot, title = L.LearnTitle(st.row),
				button = held and useButton(st.learn.item, T("Usa la ricetta", "Use the recipe"), T("Usa", "Use")) or nil,
				detail = missing or held and shut() or how == "trainer" and sure and placeText(spot) or L.LearnStep and L.LearnStep(st.row, st.slug) or nil }
		end
	end
	local makes = {}
	if st.sub then makes[1] = st.sub end
	if num(st.ready) > 0 and st.spell then
		makes[#makes + 1] = { spell = st.spell, n = st.crafts and math.min(st.crafts, st.ready) or st.ready, name = st.recipe, prof = st.name, enchant = st.enchant, item = num((record(st.spell) or {}).out) }
	end
	if st.more and #makes == 0 then return sellFirst(st) end
	local t = gather(st, tasks, makes, st.ready > 0 and st.ready >= num(st.crafts), suffix)
	if t then return t end
	-- A material no price is known of: read at the auction house.
	t = st.unpriced and st.unpriced[1] and readPrice(st.unpriced[1].i, st.unpriced[1].name)
	if t then return t end
	return st.short and sellFirst(st) or nil
end

local function craftsTask(st, tasks)
	if st.done then
		local e = st.r[1]
		local label = #st.r == 1 and string.format("%d × %s", e.made, e.name) or string.format(T("%d ricette", "%d recipes"), #st.r)
		-- (A stretch of a path, made by itself: the way on is one click.)
		local slug = #st.r == 1 and e.from == "path" and e.prof and ns.ProfessionSlug(e.prof)
		local on = slug and not F.IsPath() and F.CanPath(slug)
		return { key = "followed", follow = true, title = string.format(T("Fatto: %s", "Done: %s"), label), item = e.out,
			button = on and stopButton(T("Portami a 300", "Take me to 300"), function() F.Path(slug) end) or onward() }
	end
	if st.sell then
		local S = ns.Session
		local t = { key = "sell", follow = true, place = "auction", item = st.sell.i, count = st.sell.n, title = S.PostWords(1, { need = st.sell.n, name = st.sell.name }) }
		if S.Where() == "auction" then
			t.button = ns.NativeAuction.SellButton(st.sell.i, st.sell.n)
		end
		return t
	end
	local makes, whole = {}, true
	for _, e in ipairs(st.r) do
		-- What it is made of first, where the character makes that.
		local pieces, all = false, true
		for _, p in ipairs(e.first or {}) do
			local n = math.min(p.n, p.craftable)
			if n > 0 then
				pieces = true
				makes[#makes + 1] = { spell = p.spell, n = n, name = p.name, prof = p.prof, item = p.item, detail = string.format(T("serve per %s", "goes into %s"), e.name) }
			end
			if n < p.n then all = false end
		end
		if e.ready > 0 then makes[#makes + 1] = { spell = e.spell, n = e.ready, name = e.name, prof = e.prof, item = e.out, enchant = not e.out } end
		if e.left > e.ready and not (pieces and all) then whole = false end
	end
	-- (Something made first and the rest all in the bags: nothing to fetch.)
	if whole then
		for id, n in pairs(st.need) do if inBags(id) < n then whole = false end end
	end
	local t = gather(st, tasks, makes, whole)
	if t then return t end
	for _, b in ipairs(st.set and st.set.batches or {}) do
		t = b.limit == "price" and b.short and readPrice(b.short.i, b.short.name)
		if t then return t end
	end
	return nil
end

F.Crafts, F.Steps = craftsTask, pathTask

-- The step of what is followed as one of the guide's tasks (Session.lua),
-- nil when nothing is, or when it waits (the gold, a cooldown, a material
-- nobody sells): F.Waits says for what.
function F.Task(tasks)
	local st = F.State()
	if not st then return nil end
	if st.k == "path" then return pathTask(st, tasks) end
	local p = meanwhile(st)
	local t = p and pathTask(p, tasks)
	if t and t.place ~= "auction" then return t end
	p = instead(st)
	return p and pathTask(p, tasks) or craftsTask(st, tasks)
end

-- A material it needs that nothing it says to do brings, in words: never
-- a silence. nil while something can be done.
local function lacking(st)
	if (st.now or #st.lines) > 0 or #st.vendor > 0 or st.split or st.sub or st.learn or st.rank or st.open or st.visit or num(st.ready) > 0 or num(st.bank) > 0 or num(st.mail) > 0 then return nil end
	for id, n in pairs(st.need) do
		if inBags(id) < n then return string.format(T("manca %s", "%s is missing"), ns.Items.Name(id) or ("#" .. id)) end
	end
	return nil
end

-- What was looked for in vain just now, and why: «Peacebloom: poco fa nessuno
-- lo vendeva a un prezzo giusto». nil with something else left to buy.
local function vain(st)
	if #st.lines == 0 or fresh(st.lines) then return nil end
	local e = st.lines[1]
	return string.format("%s: %s", ns.Plain(tostring(e.name or ns.Items.Name(e.i) or "")), ns.Basket.Why(e.i) or "")
end

-- What it waits for, in a few words; nil when it has a step.
function F.Waits()
	local st = F.State()
	if not st or st.done then return nil end
	local idle = num(st.ready) == 0 and not F.Task()
	local why = idle and vain(st)
	if why then return why end
	if st.k == "path" then
		if st.stop then return st.stop end
		if st.short then return string.format(T("mancano %s per il prossimo passo", "%s short of the next step"), ns.Coins(st.short)) end
		if num(st.fit) > 0 or num(st.ready) > 0 or st.rank or st.open or st.visit or st.sub then return lacking(st) end
		if st.note or st.learn or not st.crafts or st.unpriced and st.unpriced[1] then return st.note end
		-- (What is kept aside is said: with gold in the bags «not enough»
		-- alone would read as a mistake.)
		local aside = (GetMoney and num(GetMoney()) or 0) - math.max(0, budget())
		return aside > 0 and string.format(T("l'oro non basta per la prossima creazione (%s restano da parte)", "your gold does not pay the next craft (%s is kept aside)"), ns.Coins(aside))
			or T("l'oro non basta per la prossima creazione", "your gold does not pay the next craft")
	end
	if num(st.fit) > 0 and not idle then return nil end
	for _, e in ipairs(st.r) do
		if e.left > 0 and e.again then return string.format(T("%s: pronto tra %s", "%s: ready in %s"), e.name, ns.Home.MinutesText((e.again - ns.Now()) / 60)) end
		if e.left > 0 and not e.known then return string.format(T("%s: ricetta da imparare", "%s: recipe to learn"), e.name) end
		if e.ready > 0 then return nil end
	end
	local set = st.set
	return set and (set.why[1] or (ns.Sets and ns.Sets.WhyNot and ns.Sets.WhyNot(set.batch))) or lacking(st)
end

-- What it waits for as the guide's step, for when nothing else earns
-- (Session.lua S.Card): the reason where the player reads what to do, and at
-- the auction house the button that looks again. nil when it has a step.
function F.Waiting()
	local why = F.Get() and F.Waits()
	if not why or F.Task() then return nil end
	local Ba, button = ns.Basket, { kind = "none" }
	if ns.Session.Where() == "auction" and Ba and Ba.LookAgain and (F.ToBuy() or #(F.State().lines) > 0) then
		button = { kind = "action", label = T("Cerca di nuovo", "Search again"), run = Ba.LookAgain }
	end
	return { key = "waits", costs = true, title = ns.Plain(why):gsub("^%l", string.upper), detail = (F.BarText(true)), button = button }
end

-- Its line on the bar: what it is and how far («Alchimia 62/300 · fino a 75:
-- 13 creazioni», «3 di 20 × Elisir di Forza»), and that share (0 to 1).
-- `bare`: without what it waits for.
function F.BarText(bare)
	local st = F.State()
	if not st or st.gone then return nil end
	st = meanwhile(st) or instead(st) or st
	local parts, share = {}
	if st.k == "path" then
		parts[1] = string.format("%s %d/%d", st.label, st.skill, st.target)
		share = st.target > 0 and st.skill / st.target or 0
		local waits = not bare and pathNow() and F.Waits()
		if waits then parts[2] = waits
		elseif st.to and num(st.crafts) > 0 and not st.tool then
			parts[2] = string.format(T("fino a %d: %s", "to %d: %s"), st.to, crafts(st.crafts))
		end
	else
		local e = st.r[1]
		for _, x in ipairs(st.r) do if x.left > 0 then e = x break end end
		parts[1] = #st.r == 1 and string.format(T("%d di %d × %s", "%d of %d × %s"), math.min(num(e.made), num(e.n)), e.n, e.name)
			or string.format(T("%d ricette · %d di %d creazioni", "%d recipes · %d of %d crafts"), #st.r, st.made, st.total)
		share = st.total > 0 and st.made / st.total or 0
		parts[2] = not bare and F.Waits() or nil
	end
	return table.concat(parts, " · "), math.max(0, math.min(1, share))
end

-- ------------------------------------------------ what the rest asks of it

-- What the auction house's strip serves for it: a recipe's (or several's)
-- set, or the profession's step; nil when nothing of it is to buy there.
function F.Rec()
	local st = F.State()
	if not st or #st.lines == 0 then return nil end
	if st.k == "craft" then return st.rec end
	return { follow = "path", spell = st.spell, crafts = st.fit, name = st.recipe }
end

-- The profession's step as a recipe's set (Sets.lua S.ForRecipe): what
-- the strip and the buy page read. `any`: also while its recipes go first.
function F.PathSet(any)
	local st = any and F.PathState() or pathNow() and F.State() or nil
	if not (st and st.k == "path") then return nil end
	local lines, cost = {}, 0
	for _, e in ipairs(st.lines) do
		lines[#lines + 1] = { kind = "shop", level = true, purpose = "path", i = e.i, name = ns.Plain(e.name or "") .. (e.recipe and T(" (da imparare)", " (to learn)") or ""), need = num(e.n), max = e.max,
			recipe = e.recipe or nil, cv = e.cv }
		cost = cost + num(e.n) * num(e.max)
	end
	local merchant = {}
	for _, e in ipairs(st.vendor) do merchant[#merchant + 1] = { i = e.i, need = e.n, name = e.name, max = e.max } end
	local fit = math.max(1, num(st.fit))
	return { spell = st.spell, name = st.recipe or "", crafts = fit, fit = fit, cost = cost, lines = lines, merchant = merchant, why = {}, note = st.note, reagents = {}, spendable = budget(), reserve = 0,
		batch = { spell = st.spell, name = st.recipe or "", left = fit, fit = fit, cost = cost, reagents = {} } }
end

-- The item it has to post now, of a recipe followed whose crafts are made.
function F.ToSell()
	local st = F.State()
	return st and st.k == "craft" and st.sell and st.sell.i or nil
end

-- What it buys from a merchant: { i, n, name }. (A profession's are the
-- path's own lines too: Leveling.lua L.MerchantLines.)
function F.VendorLines()
	local st = F.State()
	return st and st.k == "craft" and st.vendor or {}
end

-- What the bags should hold for it, added to `need` ({ [itemID] = units }).
function F.BankNeeds(need)
	local st = F.State()
	for id, n in pairs(st and st.need or {}) do need[id] = math.max(num(need[id]), n) end
	local p = meanwhile(st) or instead(st)
	for id, n in pairs(p and p.need or {}) do need[id] = math.max(num(need[id]), n) end
end

-- The recipe to craft at the open window: its spell and how many.
function F.CraftHere()
	local st = F.State()
	if not st then return nil end
	for _, e in ipairs(st.r or {}) do
		for _, p in ipairs(e.first or {}) do
			if math.min(p.n, p.craftable) > 0 and openWindow(p.prof) then return p.spell, math.min(p.n, p.craftable) end
		end
		if e.ready > 0 and openWindow(e.prof) then return e.spell, e.ready end
	end
	if st.k == "craft" then st = meanwhile(st) or instead(st) end
	if not st or not openWindow(st.name) then return nil end
	if st.sub then return st.sub.spell, st.sub.n end
	if num(st.ready) > 0 then return st.spell, st.crafts and math.min(st.crafts, st.ready) or st.ready end
	return nil
end

-- How many crafts of a recipe are left of what is followed, nil for another.
-- Second value: where their number came from ("plan", "path", "chosen"…).
function F.Left(spell)
	local _, f = F.Get()
	for _, x in ipairs(f and type(f.r) == "table" and f.r or {}) do
		if x.s == spell then return math.max(0, num(x.n) - num(x.made)), x.from end
	end
	return nil
end

-- /ac follow [profession | stop]: the profession named, else the open one,
-- else what is followed already (its step), else the first with a path;
-- "stop" ends it. Prints what it did.
function F.Command(arg)
	arg = type(arg) == "string" and arg:lower():gsub("^%s+", ""):gsub("%s+$", "") or ""
	if arg == "stop" or arg == "off" then
		ns.Print(F.Stop() and T("Non ti seguo più.", "No longer following.") or T("Non stavo seguendo niente.", "Nothing was being followed."))
		return
	end
	local slug = arg ~= "" and ns.ProfessionSlug(arg) or nil
	if arg == "" then
		local open = ns.OpenProfession and ns.OpenProfession()
		slug = open and ns.ProfessionSlug(open.professionName)
		if F.Get() and (F.IsPath(slug) or not F.CanPath(slug)) then
			local t, far = F.Task(), F.BarText()
			changed()
			ns.Print(table.concat({ t and t.title or far or "", t and t.detail or nil }, " · "))
			return
		end
		if not F.CanPath(slug) then
			slug = nil
			local c = ns.Char and ns.Char()
			for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
				local s = ns.ProfessionSlug(p.name)
				if not slug and F.CanPath(s) then slug = s end
			end
		end
	end
	local why = slug and not F.IsPath(slug) and F.NoStep(slug)
	if why then
		ns.Print(ns.ProfessionLabel(slug) .. ": " .. why .. ".")
	elseif slug and F.Path(slug) then
		ns.Print(string.format(T("Ti porto a 300: %s. I passi sono nella barra sullo schermo, uno alla volta.", "Taking you to 300: %s. The steps are in the bar on screen, one at a time."), ns.ProfessionLabel(slug)))
	else
		ns.Print(T("Nessuna professione da portare a 300: serve una professione che crea, sotto 300.", "No profession to take to 300: it takes one that crafts, under 300."))
	end
end

-- ------------------------------------------------------------------ events

-- A craft made, from any window.
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spell)
	if unit ~= "player" then return end
	local s = store()
	for _, x in ipairs(recipes(s)) do
		if x.s == spell then
			x.made, x.at = num(x.made) + 1, ns.Now()
			ns.HeldMoved()
			-- (The auction house's strip buys for the crafts left.)
			local A = ns.NativeAuction
			if A and A.recipe and A.recipe.followed then A.recipe = F.Rec() end
		end
	end
end)

-- Recipes made and sold, with a profession followed after them: it goes on
-- by itself.
local function next_()
	if F.Get() == "craft" and F.IsPath() and (F.State() or {}).done then F.Stop() end
end
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "AUCTION_HOUSE_AUCTION_CREATED", }) do
	ns.On(event, function() if F.Get() == "craft" and F.IsPath() then ns.Debounce("follow.next", 1, next_) end end)
end

-- A profession the character left is let go: `held`, the keys of those it
-- has, once the game named them all (Capture.lua).
function F.Keep(held)
	local s, c = store()
	if not (s and type(s.path) == "table" and type(held) == "table") or held[s.path.p] then return end
	s.path = nil
	if not s.craft then c.follow = nil end
	changed()
end

-- What nobody touched for a week is let go.
ns.On("PLAYER_LOGIN", function()
	local s, c = store()
	if not s then return end
	local list, keep = recipes(s), {}
	for _, x in ipairs(list) do
		if type(x) == "table" and tonumber(x.s) and ns.Now() - num(x.at) <= F.DAYS * 86400 then keep[#keep + 1] = x end
	end
	if type(s.craft) == "table" then s.craft.r = keep end
	if #keep == 0 then s.craft = nil end
	if not (s.craft or s.path) then c.follow = nil end
end)
