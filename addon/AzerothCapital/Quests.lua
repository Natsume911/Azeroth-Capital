-- Azeroth Capital — the goods the game's quests ask players to bring, among
-- those sold at auction (QuestData.lua): who buys a thing and from which
-- level, for whoever makes or gathers it; what the character's own quests
-- take, with what it costs. The page is QuestsUI.lua's.
--
-- A quest in the data says it asks, not how many players do it: no figure
-- of gold rests on this list. What sells is always the market's own.
--
-- Reading only: the quest, the goods and the hand-in are the player's.

local _, ns = ...
local G = {}
ns.QuestGoods = G

local NONE = {}
local function num(v) return tonumber(v) or 0 end
local function call(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, a = pcall(fn, ...)
	if ok then return a end
	return nil
end

-- ------------------------------------------------------------------ the list

local all, by
local function read(pause)
	local all_, by_ = {}, {}
	for line in tostring(ns.QuestData and ns.QuestData.quests or ""):gmatch("[^\n]+") do
		local ids, level, side, who, aim, goods, title = line:match("^([%d,]+):(%d+):([AH%-]):([^:]*):([^:]*):([%d=,]+):(.+)$")
		if ids then
			local q = { ids = {}, level = tonumber(level), side = side, who = who ~= "-" and who or nil, aim = aim ~= "-" and aim or nil, goods = {}, title = title }
			for id in ids:gmatch("%d+") do q.ids[#q.ids + 1] = tonumber(id) end
			for item, n in goods:gmatch("(%d+)=(%d+)") do
				item = tonumber(item)
				q.goods[#q.goods + 1] = { item, tonumber(n) }
				by_[item] = by_[item] or {}
				table.insert(by_[item], q)
			end
			q.id = q.ids[1]
			all_[#all_ + 1] = q
			if pause and #all_ % 16 == 0 then pause() end
			if pause and all then return end
		end
	end
	all, by = all_, by_
end
function G.All()
	if not all then read() end
	return all
end
function G.By(item)
	if not all then read() end
	return by[item] or NONE
end
function G.Quest(id)
	for _, q in ipairs(G.All()) do if q.id == id then return q end end
	return nil
end

-- How many of an item a quest asks.
function G.Units(q, item)
	for _, g in ipairs(q.goods) do if g[1] == item then return g[2] end end
	return 0
end

-- A quest's title in the client's language; the English one until the game
-- answers (`ask`: ask it, once a session), and where it never does.
local asked, titles = {}, {}
G.waiting = 0
function G.Title(q, ask)
	if titles[q.id] then return titles[q.id] end
	local L = C_QuestLog
	if not (L and L.GetTitleForQuestID) or (GetLocale and (GetLocale() == "enUS" or GetLocale() == "enGB")) then return q.title end
	local t = call(L.GetTitleForQuestID, q.id)
	if type(t) == "string" and t ~= "" then
		titles[q.id] = ns.Plain and ns.Plain(t) or t
		return titles[q.id]
	end
	if ask and not asked[q.id] and L.RequestLoadQuestByID and G.waiting < 25 then
		asked[q.id] = true
		G.waiting = G.waiting + 1
		call(L.RequestLoadQuestByID, q.id)
	end
	return q.title
end

-- ------------------------------------------------------- the character's own

-- How many of a quest's numbers (one for each side, class or city) the
-- character has handed in.
function G.HandedIn(q)
	local n = 0
	if C_QuestLog then
		for _, id in ipairs(q.ids) do if call(C_QuestLog.IsQuestFlaggedCompleted, id) == true then n = n + 1 end end
	end
	return n
end
-- One of its numbers is enough; a city's donation is asked by each city of
-- the character's side, half of the numbers.
function G.Done(q)
	local n = G.HandedIn(q)
	return n > 0 and (q.aim ~= "city" or n * 2 >= #q.ids)
end
function G.InLog(q)
	if C_QuestLog then
		for _, id in ipairs(q.ids) do if call(C_QuestLog.IsOnQuest, id) == true then return true end end
	end
	return false
end

local function side()
	local s = UnitFactionGroup and UnitFactionGroup("player")
	return s == "Alliance" and "A" or s == "Horde" and "H" or nil
end
-- Whether somebody of the character's side can do it: its auction house is
-- where they buy.
function G.OfSide(q) return q.side == "-" or side() == nil or q.side == side() end

-- Whether it is for this character: its side, and the class or the
-- profession the quest is for.
function G.ForMe(q)
	if not G.OfSide(q) then return false end
	if not q.who then return true end
	local _, class = nil, nil
	if UnitClass then _, class = UnitClass("player") end
	if class and q.who == class:lower() then return true end
	local c = ns.Char and ns.Char()
	for _, p in ipairs(c and type(c.professions) == "table" and c.professions or NONE) do
		if ns.ProfessionSlug and ns.ProfessionSlug(p.name) == q.who then return true end
	end
	return false
end

-- Units of an item the quests in the character's log ask for: not offered
-- for sale (Native.lua N.Spare). Second value: the first of those quests.
-- (Asked for every item of the bags: worked out once, until the log moves.)
local logged, loggedAt
function G.Keep(item)
	if not logged or loggedAt ~= ns.WideStamp() then
		logged, loggedAt = {}, ns.WideStamp()
		for _, q in ipairs(G.All()) do
			if G.InLog(q) then
				for _, g in ipairs(q.goods) do
					local e = logged[g[1]] or { 0, q }
					e[1] = e[1] + g[2]
					logged[g[1]] = e
				end
			end
		end
	end
	local e = logged[item]
	return e and e[1] or 0, e and e[2] or nil
end

-- ------------------------------------------------------------------- words

function G.AimText(aim)
	return aim == "tier05" and ns.T("set Tier 0.5", "Tier 0.5 set") or aim == "mount" and ns.T("cavalcatura epica di classe", "class epic mount")
		or aim == "city" and ns.T("reputazione con le città", "standing with the cities") or aim == "enchant" and ns.T("incantamento per testa e gambe", "head and leg enchant") or nil
end
function G.WhoText(who)
	if not who then return nil end
	if who == "season" then return ns.T("festa stagionale", "seasonal event") end
	if who == "darkmoon" then return ns.T("Fiera di Lunacupa", "Darkmoon Faire") end
	local names = LOCALIZED_CLASS_NAMES_MALE
	return type(names) == "table" and names[who:upper()] or ns.ProfessionLabel and ns.ProfessionLabel(who) or who
end

-- The quest to name for an item: one of a known chain first, then the
-- highest level, then the most units.
local function main(item, list)
	local best
	for _, q in ipairs(list) do
		if not best or (q.aim ~= nil) ~= (best.aim ~= nil) and q.aim or (q.aim ~= nil) == (best.aim ~= nil)
			and (q.level > best.level or q.level == best.level and G.Units(q, item) > G.Units(best, item)) then best = q end
	end
	return best
end

-- The quests of the character's side that ask for an item: { n, main (the
-- one to name), units, level (the least any asks) }; nil: none.
function G.Of(item)
	local list, level = {}, nil
	for _, q in ipairs(G.By(item)) do
		if G.OfSide(q) then
			list[#list + 1] = q
			level = math.min(level or q.level, q.level)
		end
	end
	if #list == 0 then return nil end
	local best = main(item, list)
	return { n = #list, main = best, units = G.Units(best, item), level = level, list = list }
end

-- An item's line in the tooltip and on its page: a quest in the log that
-- takes it, else who asks for it. { text, mine } or nil.
function G.Line(item)
	local keep, own = G.Keep(item)
	if keep > 0 then return { mine = true, text = string.format(ns.T("Ti servono %d per la missione «%s»", "You need %d for the quest \"%s\""), keep, G.Title(own, true)) } end
	local x = G.Of(item)
	if not x then return nil end
	local title = G.Title(x.main, true)
	if x.n == 1 then return { text = string.format(ns.T("Serve alla missione «%s»: %d, dal livello %d", "The quest \"%s\" takes %d of it, from level %d"), title, x.units, x.main.level) } end
	return { text = string.format(ns.T("Serve a %d missioni, come «%s»: %d, dal livello %d", "%d quests take it, like \"%s\": %d of it, from level %d"), x.n, title, x.units, x.main.level) }
end

-- A few words beside a craft proposed.
function G.Why(item)
	local x = G.Of(item)
	if not x then return nil end
	if x.n == 1 then return string.format(ns.T("serve a una missione dal livello %d", "a quest from level %d takes it"), x.main.level) end
	return string.format(ns.T("serve a %d missioni", "%d quests take it"), x.n)
end

-- ------------------------------------------------------- what to bring them

-- The goods quests ask for, those the character can make at a profit to
-- count on first (Home.lua H.Sure; by what its share of the sales earns a
-- day), then the others by the gold
-- they move: { item, x (G.Of), low, sold, value (the recipe's, C.Value),
-- day (gold a day), gold (moved a day) }.
function G.Goods()
	return ns.Memo("quests:goods", function()
		local C, H = ns.CraftQueue, ns.Home
		local makes = {}
		for _, v in ipairs(C and C.Recipes and C.Recipes(true) or NONE) do
			if num(v.profit) > 0 and v.outlet == "auction" and H and H.Sure(v) and not (makes[v.out] and num(makes[v.out].profit) >= v.profit) then makes[v.out] = v end
		end
		local out, seen = {}, {}
		for _, q in ipairs(G.All()) do
			for _, g in ipairs(q.goods) do
				local item = g[1]
				local x = not seen[item] and G.Of(item) or nil
				seen[item] = true
				if x then
					local low, _, sold = ns.GetPrice(item)
					if not sold and ns.History and ns.History.Sales then sold = tonumber((ns.History.Sales(item) or NONE).day) end
					local v = makes[item]
					local room = v and H and H.DayRoom and H.DayRoom(item, sold) or nil
					out[#out + 1] = { item = item, x = x, low = low, sold = sold, value = v,
						day = room and not (H.Cooldown and H.Cooldown(v.spell)) and room / math.max(1, num(v.yield)) * v.profit or nil, gold = low and sold and low * sold or 0 }
				end
			end
		end
		table.sort(out, function(a, b)
			if (a.value ~= nil) ~= (b.value ~= nil) then return a.value ~= nil end
			local x, y = a.value and (a.day or a.value.profit) or a.gold, b.value and (b.day or b.value.profit) or b.gold
			if x ~= y then return x > y end
			return a.item < b.item
		end)
		return out
	end)
end

-- --------------------------------------------------- what the player's take

-- A quest with what it takes now: { q, log, rows = { F.Get's, with `make`
-- (what crafting them costs) and `spell` }, cost (nil: a price is missing),
-- spend (the gold what is missing takes), ready, low (over its level) }.
function G.Needs(q, memo)
	local F, C = ns.Favor, ns.CraftQueue
	memo = memo or {}
	local x = { q = q, log = G.InLog(q), rows = {}, cost = 0, spend = 0, ready = true }
	local mine = num(call(UnitLevel, "player"))
	x.low = mine > 0 and mine < q.level
	memo.makes = memo.makes or F.Makes()
	memo.craft = memo.craft or {}
	for _, g in ipairs(q.goods) do
		local r = F.Get(g[1], g[2], memo)
		local spell = r.have < r.n and memo.makes[g[1]] or nil
		local v = spell and C and C.Value and C.Value(spell, memo.craft) or nil
		if v and v.cost then
			r.spell, r.make = spell, v.cost / math.max(1, num(v.yield)) * (r.n - r.have)
			if not r.spend or r.make < r.spend then r.how = "make" end
		end
		if r.have < r.n then x.ready = false end
		local spend = r.how == "make" and r.make or r.spend
		x.cost = x.cost and r.cost and x.cost + r.cost or nil
		x.spend = x.spend and spend and x.spend + spend or nil
		x.est = x.est or r.est
		x.rows[#x.rows + 1] = r
	end
	return x
end

-- The quests for this character still to do: those in its log first, then
-- those of its level (three over it at most), the highest first. A quest of
-- a season or of the Faire only while it is in the log.
G.OVER = 3
function G.Mine()
	return ns.Memo("quests:mine", function()
		local out, memo = {}, {}
		local mine = num(call(UnitLevel, "player"))
		for _, q in ipairs(G.All()) do
			local log = G.InLog(q)
			if log or (G.ForMe(q) and q.level <= mine + G.OVER and q.who ~= "season" and q.who ~= "darkmoon" and not G.Done(q)) then out[#out + 1] = G.Needs(q, memo) end
		end
		table.sort(out, function(a, b)
			if a.log ~= b.log then return a.log end
			if (a.q.aim ~= nil and a.q.level >= 50) ~= (b.q.aim ~= nil and b.q.level >= 50) then return a.q.aim ~= nil and a.q.level >= 50 end
			if a.q.level ~= b.q.level then return a.q.level > b.q.level end
			return a.q.id < b.q.id
		end)
		return out
	end)
end

-- What of a quest is still to buy at the auction house: { { item, units },
-- … } (Favor.lua's list: F.Want("quest", id)).
function G.Missing(id)
	local q, out = G.Quest(id), {}
	for _, r in ipairs(q and G.Needs(q).rows or NONE) do
		if r.have < r.n and r.unit and not r.vendor and r.how ~= "make" then out[#out + 1] = { r.i, r.n } end
	end
	return out
end

-- Read a few lines a frame after login, or at once by who needs it first.
ns.On("PLAYER_LOGIN", function() if ns.Later and not all then ns.Later("later", read) end end)

-- The character's quests moved: what it needs is not for sale.
for _, event in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED" }) do
	-- (Some clients say its place in the log before its number.)
	ns.On(event, function(_, a, b)
		for _, q in ipairs(G.All()) do
			for _, id in ipairs(q.ids) do if id == a or id == b then return ns.Moved() end end
		end
	end)
end
ns.On("QUEST_LOG_UPDATE", function() logged = nil end)
ns.On("QUEST_DATA_LOAD_RESULT", function()
	if G.waiting > 0 then G.waiting = G.waiting - 1 end
	if ns.QuestsUI then ns.Debounce("questtitles", 0.3, function() ns.QuestsUI.Refresh() end) end
end)
