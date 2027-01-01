-- Azeroth Capital — «Voglio questo» / "I want this": the goal (Goal.lua)
-- with a name, and the record of the goals that ended.
--
--   * A thing you cannot pay yet says when you could: «Al tuo passo lo
--     compri in circa 4 giorni» / "At your pace you can buy it in about 4
--     days", in its tooltip and on its page (W.When). The day is the
--     ladder's mean path (G.Ladder: the plan's own figures, played as you
--     play), worked out once for every amount, out of combat, a few
--     milliseconds a frame: a tooltip only reads it. Said only when the
--     gold is short, the price is known and something to earn with is
--     measured.
--   * One click makes it the goal (W.Set: the item's page, /ac goal and
--     the item's link): its lowest price now is the target, the deadline
--     the shortest preset the pace makes, and everything the goal has (the
--     odds, the steps, the one action) serves it. The target follows the
--     price while the goal goes on (W.Follow: past W.MOVE of it), and the
--     card says what it was when chosen. When the gold is there the one
--     action is to go and buy it: the purchase stays the player's click.
--     With it in the bags the goal says so.
--   * Every goal that ends is kept (W.Keep), one short line each on the
--     character: how it ended, the gold it started from, the days, the
--     minutes played, and the chance the addon gave at the start. So the
--     addon answers for its odds: «Obiettivi: 3 raggiunti su 4; all'inizio
--     ti davo in media il 65%» / "Goals: 3 of 4 reached; at the start I
--     gave them 65% on average". Nothing is ever sent.
--   * A goal reached has a line to copy (W.ShareText), with nothing in it
--     that names the player: «Da 1c a 100g in 9 giorni (7 h 40 min di
--     gioco)».
--
-- Saved on the character: in `goal`, `i` (the item wanted), `t0` (its
-- price when chosen), `g0` (the gold at the start), `d0` and `s0` (the day
-- and the seconds played then), `p0` and `l0` (the chance by the deadline
-- in hundredths and the likely day, as first said), `done` (when the gold
-- was there); in `goals`, the goals that ended (W.MAX at most, W.DAYS
-- days): "set:ended:how:target:gold:days:p0:likely:minutes:item", how "r"
-- (reached), "m" (its deadline passed), "c" (changed or cleared before).

local _, ns = ...
local W = {}
ns.Want = W

W.MAX, W.DAYS = 40, 400
-- The target follows the price past this share of it.
W.MOVE = 0.05
-- The amount the open mean path climbs to (copper): over any price asked.
W.TOP = 20000 * 10000
-- The path worked out again after this many seconds, or when the gold
-- moved by this share of itself (and a gold piece).
W.EVERY, W.GOLD_MOVE = 600, 0.05

local floor = math.floor
local function T(it, en) return ns.T(it, en) end
local function TL(lang, it, en)
	if lang == "it" then return it end
	if lang == "en" then return en end
	return ns.T(it, en)
end
local function num(v) return tonumber(v) or 0 end
local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local function gold() return (GetMoney and GetMoney()) or 0 end

-- Units of an item the character has (bags and bank).
local function held(itemID)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true)) or 0
end
W.Held = held

-- The lowest price of an item at this house (copper), nil without one.
function W.Price(itemID)
	local low = itemID and ns.GetPrice(itemID)
	low = tonumber(low)
	return low and low > 0 and floor(low) or nil
end

-- --------------------------------------------- when an amount is there

local path, asked = nil, nil

-- The mean path from the gold now with no target in reach: the plan's
-- days, one after the other. Worked out over the next frames; the pages
-- are drawn again when it is there.
local function work()
	local G = ns.Goal
	if not (G and G.InputTo) or (ns.InCombat and ns.InCombat()) then return end
	if asked and ns.Clock() - asked < 30 then return end
	asked = ns.Clock()
	local function job(pause)
		if pause then G.Ready(pause) end
		-- (The gold the path starts from: more may come while it is worked out.)
		local from, input = gold(), G.InputTo(W.TOP)
		if input then input.pause = pause end
		local p = input and G.Measured(input.activities) and G.Ladder(input) or nil
		path = { at = ns.Now(), gold = from, days = p and p.today_gold and p.today_gold > 0 and p.projection or nil }
		asked = nil
		if path.days then G.Changed() end
	end
	if ns.Later then ns.Later("want", job) else job() end
end

local function due()
	if not path then return true end
	local move = math.abs(gold() - path.gold)
	return ns.Now() - path.at > W.EVERY or (move > 10000 and move > path.gold * W.GOLD_MOVE)
end

-- The days until the gold makes `amount` on the plan's mean path (0: it is
-- there now; W.FAR when it takes longer than the path looks); nil when it
-- cannot be said yet (nothing measured, still being worked out: asked for).
W.FAR = 1000
function W.Reach(amount)
	if not finite(amount) then return nil end
	if gold() >= amount then return 0 end
	if due() then work() end
	local days = path and path.days
	if not days then return nil end
	for d = 1, #days do
		if days[d] >= amount then return math.max(d - 1, 1) end
	end
	return W.FAR
end

function W.Forget() path, asked = nil, nil end

-- «in circa 4 giorni», «domani», «in più di 4 mesi».
function W.DaysText(d, lang)
	if d >= W.FAR then return string.format(TL(lang, "in più di %d mesi", "in more than %d months"), floor(((ns.Goal and ns.Goal.HORIZON) or 120) / 30)) end
	if d <= 1 then return TL(lang, "domani", "tomorrow") end
	if d < 14 then return string.format(TL(lang, "in circa %d giorni", "in about %d days"), d) end
	if d < 60 then return string.format(TL(lang, "in circa %d settimane", "in about %d weeks"), floor(d / 7 + 0.5)) end
	return string.format(TL(lang, "in circa %d mesi", "in about %d months"), floor(d / 30 + 0.5))
end

-- When an item could be bought, in a line; nil when the gold is enough,
-- its price is not known, or no day can be said. The goal's own item says
-- the goal's odds.
function W.When(itemID, lang)
	local G = ns.Goal
	local price = W.Price(itemID)
	if not (G and price) or gold() >= price then return nil end
	local g = G.Get()
	if g and g.item == itemID and not g.done and g.daysLeft > 0 then
		local kept = G.KeptOdds and G.KeptOdds()
		if kept and kept.measurable then
			return string.format(TL(lang, "Il tuo obiettivo: %s entro %s", "Your goal: %s by %s"), G.PercentText(kept.p, lang), G.WhenText(g.deadline, lang))
		end
		return TL(lang, "Il tuo obiettivo.", "Your goal.")
	end
	local d = W.Reach(price)
	if not d then return nil end
	return string.format(TL(lang, "Al tuo passo lo compri %s.", "At your pace you can buy it %s."), W.DaysText(d, lang))
end

-- ------------------------------------------------------ the item as goal

-- The shortest deadline of the presets the pace makes with some room (a
-- third more days than the mean path), else the longest.
function W.Span(price)
	local G = ns.Goal
	local d = W.Reach(price)
	if not d then return 14 end
	for _, days in ipairs(G.DEADLINES) do
		if d * 4 / 3 <= days then return days end
	end
	return G.DEADLINES[#G.DEADLINES]
end

-- Whether an item can be the goal now: its price known and over the gold.
function W.Can(itemID)
	local price = W.Price(itemID)
	return price ~= nil and gold() < price
end

-- Whether to offer it as the goal: it can be, is not already, and the
-- character has none (one held is for the advice on what to do with it).
function W.Offer(itemID)
	local g = ns.Goal and ns.Goal.Get()
	if g and g.item == itemID and not g.done and g.daysLeft > 0 then return false end
	return held(itemID) == 0 and W.Can(itemID)
end

-- What the offer's button says on its hover.
function W.OfferLines(itemID)
	local out = { T("Voglio questo", "I want this") }
	out[2] = string.format(T("Costa %s, tu hai %s. Un clic ne fa il tuo obiettivo: quanto è probabile e per quando, e cosa fare adesso per arrivarci.",
		"It costs %s, you have %s. A click makes it your goal: how likely it is and by when, and what to do now to get there."), ns.Coins(num(W.Price(itemID))), ns.Coins(gold()))
	out[3] = W.When(itemID)
	local g = ns.Goal and ns.Goal.Get()
	if g and not g.done and g.daysLeft > 0 then
		out[#out + 1] = string.format(T("Prende il posto dell'obiettivo di ora: %s.", "It takes the place of the goal you have: %s."), ns.Goal.Name(g))
	end
	return out
end

-- The line for its tooltip: of what one saves for (a weapon, a piece of
-- armour, a bag, a recipe) and does not have; what tomorrow pays anyway
-- says nothing.
local SAVED_FOR = { [1] = true, [2] = true, [4] = true, [9] = true }
function W.Tip(itemID)
	local g = ns.Goal and ns.Goal.Get()
	if held(itemID) > 0 then return nil end
	if not (g and g.item == itemID) then
		local class = C_Item and C_Item.GetItemInfoInstant and select(6, C_Item.GetItemInfoInstant(itemID))
		if not SAVED_FOR[class or -1] then return nil end
		local price = W.Price(itemID)
		if not price or gold() >= price or num(W.Reach(price)) < 2 then return nil end
	end
	return W.When(itemID)
end

-- Makes an item the goal. Returns true, or false and why, in words.
function W.Set(itemID)
	local G = ns.Goal
	itemID = tonumber(itemID)
	if not (G and itemID) then return false end
	local price = W.Price(itemID)
	if not price then
		return false, T("Non ne conosco il prezzo: cercalo alla casa d'aste, poi riprova.", "I don't know its price: search it at the auction house, then try again.")
	end
	if gold() >= price then
		return false, string.format(T("Hai già l'oro: costa %s.", "You have the gold already: it costs %s."), ns.Coins(price))
	end
	local g = G.Get()
	local done = G.Set(price, W.Span(price), g and g.chip or "usual", itemID)
	if done then G.Changed() end
	return done
end

-- Where the item is bought: its page at the auction house when it is
-- open, else its name to copy (Items.lua).
function W.Buy()
	local g = ns.Goal and ns.Goal.Get()
	if not (g and g.item and ns.Items) then return false end
	return ns.Items.ToAuction(g.item)
end

-- ------------------------------------------------- the goals that ended

local function encode(e)
	local function f(v) return v and tostring(floor(v + 0.5)) or "-" end
	return table.concat({ f(e.at), f(e.ended), e.how, f(e.target), f(e.gold), f(e.days), f(e.p), f(e.likely), f(e.minutes), f(e.item) }, ":")
end

local function decode(s)
	local f = {}
	for x in (tostring(s) .. ":"):gmatch("([^:]*):") do f[#f + 1] = x end
	local e = { at = tonumber(f[1]), ended = tonumber(f[2]), how = f[3], target = tonumber(f[4]), gold = tonumber(f[5]), days = tonumber(f[6]),
		p = tonumber(f[7]), likely = tonumber(f[8]), minutes = tonumber(f[9]), item = tonumber(f[10]) }
	if not (finite(e.at) and finite(e.ended) and finite(e.target) and finite(e.days) and (e.how == "r" or e.how == "m" or e.how == "c")) then return nil end
	return e
end

-- The goals that ended, the oldest first.
function W.Past(c)
	c = c or (ns.Char and ns.Char())
	local out = {}
	for _, s in ipairs(c and type(c.goals) == "table" and c.goals or {}) do
		local e = decode(s)
		if e and ns.Now() - e.ended < W.DAYS * 86400 then out[#out + 1] = e end
	end
	return out
end

-- Keeps the goal of the character as ended (`how`), once.
function W.Keep(c, how, at)
	local g = c and type(c.goal) == "table" and c.goal
	if not (g and finite(g.t) and finite(g.d) and finite(g.at)) or g.kept then return nil end
	local e = { at = g.at, ended = at or ns.Now(), how = how, target = g.t, gold = finite(g.g0) and g.g0 or nil, days = g.d, p = finite(g.p0) and g.p0 or nil,
		likely = finite(g.l0) and g.l0 or nil, minutes = ns.Goal.MinutesSince(c, g), item = finite(g.i) and g.i or nil }
	local list = {}
	for _, x in ipairs(W.Past(c)) do list[#list + 1] = encode(x) end
	list[#list + 1] = encode(e)
	while #list > W.MAX do table.remove(list, 1) end
	c.goals = list
	g.kept = true
	return e
end

-- The goal changed or cleared before its end: kept when it had been going
-- for a day (one changed at once was only being chosen).
function W.Dropped(c)
	local g = c and type(c.goal) == "table" and c.goal
	if not g or g.kept or not finite(g.at) then return end
	if ns.Now() - g.at >= 86400 then W.Keep(c, "c") end
end

-- Looks at the goal: reached (its gold is there: from then on it stays
-- reached, though the gold is spent), its deadline passed; the target
-- after the price. Called when the gold moves, at the entry in the world
-- and when the day's page is drawn. True when something changed.
function W.Check()
	local c = ns.Char and ns.Char()
	local G = ns.Goal
	local g = c and G and G.Get() and c.goal
	if not g then return false end
	local changed = false
	-- (A goal of the app's, or of a version before this one: it starts now.)
	if g.g0 == nil or g.d0 == nil then
		G.Begin(c, g)
		changed = true
	end
	if g.done or g.kept then return changed end
	if gold() >= g.t then
		g.done = ns.Now()
		-- (One the gold was already there for was not reached: nothing to tell.)
		if finite(g.g0) and g.g0 >= g.t then
			g.kept = true
		else
			W.Keep(c, "r")
			if ns.Flash then ns.Flash(G.Card().title) end
		end
		if ns.Touch then ns.Touch() end
		return true
	end
	if ns.Now() >= g.at + g.d * 86400 then
		W.Keep(c, "m", g.at + g.d * 86400)
		if ns.Touch then ns.Touch() end
		return true
	end
	return W.Follow(c) or changed
end

-- The target after the item's price, past W.MOVE of it.
function W.Follow(c)
	local g = c and c.goal
	if not (g and finite(g.i)) or g.done or g.kept then return false end
	local price = W.Price(g.i)
	if not price or math.abs(price - g.t) <= g.t * W.MOVE then return false end
	g.t0 = finite(g.t0) and g.t0 or g.t
	g.t = price
	if ns.Touch then ns.Touch() end
	return true
end

-- The first chance said for the goal, once (hundredths), with the day it
-- was likely by. One first said when a third of the time had gone is not
-- what was said at the start: none is kept then.
function W.Said(odds)
	local c = ns.Char and ns.Char()
	local g = c and type(c.goal) == "table" and c.goal
	if not (g and odds and odds.measurable) or g.p0 ~= nil or g.kept then return end
	if ns.Now() - num(g.at) > num(g.d) * 86400 / 3 then
		g.p0 = false
		return
	end
	g.p0 = floor(num(odds.p) * 100 + 0.5)
	g.l0 = odds.likely_day and floor(odds.likely_day + 0.5) or nil
end

-- --------------------------------------------------------------- words

-- «7 h 40 min», «45 min».
local function playText(minutes, lang)
	local m = floor(num(minutes) + 0.5)
	if m < 60 then return string.format(TL(lang, "%d min", "%d min"), m) end
	return string.format(TL(lang, "%d h %d min", "%dh %dm"), floor(m / 60), m % 60)
end

local function spanText(e, lang)
	local days = math.max(1, math.ceil((e.ended - e.at) / 86400))
	return days == 1 and TL(lang, "un giorno", "a day") or string.format(TL(lang, "%d giorni", "%d days"), days)
end

local function nameOf(e)
	local name = e.item and ns.Items and ns.Items.Name(e.item)
	return name and string.format("%s (%s)", ns.Plain(name), ns.Coins(e.target)) or ns.Coins(e.target)
end

-- A goal that ended, in a line: «100g in 9 giorni, da 1c, 7 h 40 min di
-- gioco; ti davo il 65%».
function W.PastText(e, lang)
	local line = nameOf(e) .. ": "
	if e.how == "r" then
		line = line .. string.format(TL(lang, "raggiunto in %s", "reached in %s"), spanText(e, lang))
	elseif e.how == "m" then
		line = line .. string.format(TL(lang, "non raggiunto in %d giorni", "not reached in %d days"), e.days)
	else
		line = line .. string.format(TL(lang, "lasciato dopo %s", "dropped after %s"), spanText(e, lang))
	end
	if e.minutes and e.minutes >= 1 then line = line .. ", " .. string.format(TL(lang, "%s di gioco", "%s of play"), playText(e.minutes, lang)) end
	if e.p then line = line .. " · " .. string.format(TL(lang, "all'inizio ti davo: %s", "at the start I said: %s"), ns.Goal.PercentText(e.p / 100, lang)) end
	return line
end

-- How the goals went against what was said: { ended, reached, said (the
-- mean chance, 0 to 1, over those that had one), dropped }.
function W.Record()
	local r = { ended = 0, reached = 0, dropped = 0, withOdds = 0 }
	local sum = 0
	for _, e in ipairs(W.Past()) do
		if e.how == "c" then
			r.dropped = r.dropped + 1
		else
			r.ended = r.ended + 1
			if e.how == "r" then r.reached = r.reached + 1 end
			if e.p then r.withOdds, sum = r.withOdds + 1, sum + e.p / 100 end
		end
	end
	if r.withOdds > 0 then r.said = sum / r.withOdds end
	return r
end

-- «Obiettivi: 3 raggiunti su 4; all'inizio ti davo in media il 65%». nil
-- before two that ended.
function W.RecordText(lang)
	local r = W.Record()
	if r.ended < 2 then return nil end
	local line = string.format(TL(lang, "I tuoi obiettivi: %d raggiunti su %d", "Your goals: %d of %d reached"), r.reached, r.ended)
	if r.said and r.withOdds == r.ended then line = line .. "; " .. string.format(TL(lang, "all'inizio ti davo in media: %s", "at the start I said, on average: %s"), ns.Goal.PercentText(r.said, lang)) end
	if r.dropped > 0 then line = line .. string.format(TL(lang, " (%d lasciati prima)", " (%d dropped before the end)"), r.dropped) end
	return line
end

-- The goal just reached, to copy: no name, no realm.
function W.ShareText(e, lang)
	if not (e and e.how == "r") then return nil end
	local what = e.item and ns.Items and ns.Items.Name(e.item)
	local line
	if e.gold and e.gold < e.target then
		line = string.format(TL(lang, "Da %s a %s in %s", "From %s to %s in %s"), ns.Coins(e.gold), ns.Coins(e.target), spanText(e, lang))
	else
		line = string.format(TL(lang, "%s in %s", "%s in %s"), ns.Coins(e.target), spanText(e, lang))
	end
	if e.minutes and e.minutes >= 1 then line = line .. string.format(TL(lang, " (%s di gioco)", " (%s of play)"), playText(e.minutes, lang)) end
	if what then line = line .. ", " .. string.format(TL(lang, "per %s", "for %s"), ns.Plain(what)) end
	return line .. ". WoW Forever, Azeroth Capital: azerothcapital.com"
end

-- The last goal reached, for its line to copy.
function W.LastReached()
	local list = W.Past()
	for i = #list, 1, -1 do if list[i].how == "r" then return list[i] end end
	return nil
end

function W.Share()
	local s = W.ShareText(W.LastReached())
	if not (s and ns.Items) then return false end
	return ns.Items.Copy(s, T("Copia e racconta", "Copy and share"))
end

-- /ac goal storia: the goals that ended, the newest first.
function W.Lines(lang)
	local list = W.Past()
	if #list == 0 then return { TL(lang, "Nessun obiettivo concluso ancora.", "No goal has ended yet.") } end
	local out = { W.RecordText(lang) or TL(lang, "I tuoi obiettivi conclusi:", "Your goals that ended:") }
	for i = #list, math.max(1, #list - 9), -1 do out[#out + 1] = "  " .. W.PastText(list[i], lang) end
	return out
end

-- Whether the goal's item is in the bags now, of a goal whose gold was
-- there (more of it than when the goal was set).
function W.Bought(g)
	return g and g.item and g.done and held(g.item) > num(g.had) or false
end

ns.On("PLAYER_MONEY", function() if ns.Debounce then ns.Debounce("goal.check", 0.5, function() if W.Check() and ns.Goal then ns.Goal.Changed() end end) end end)
