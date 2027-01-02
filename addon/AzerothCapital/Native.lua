-- Azeroth Capital — inside the game's own windows. No window of the
-- addon's own is needed for the day's work:
--   * an item's tooltip starts with what to do with it, in plain words
--     with the number (N.Verdict, shown by Market.lua);
--   * the profession window shows each recipe's profit, marks the plan's
--     recipes and the path's next one, and writes the plan's quantity in
--     its own box (NativeCraft.lua);
--   * the auction house gets the shopping list as chips over its search,
--     the quantity and price ceiling when buying, the right price written
--     when selling, a green corner on what to sell and a red label on
--     undercut auctions (NativeAuction.lua);
--   * the login says the day's plan in one chat line, the minimap button's
--     tooltip lists its steps (Session.lua, Minimap.lua).
--
-- Every hook into a Blizzard frame is attached through N.Try: a frame or a
-- field this client does not have leaves that part off and says why in
-- /ac selftest; the rest works. Buying, posting, cancelling and crafting
-- stay the player's own click on the game's buttons: nothing here calls
-- them.

local _, ns = ...
local N = { list = {}, by = {} }
ns.Native = N

local function T(it, en) return ns.T(it, en) end

-- -------------------------------------------------------------- the hooks

-- An integration with a game window: `key`, its name for the self-test
-- ({ it, en }) and what it waits for before the window is loaded.
function N.Define(key, label, waits)
	local e = N.by[key]
	if e then return e end
	e = { key = key, label = label, waits = waits, state = "waiting" }
	N.by[key] = e
	N.list[#N.list + 1] = e
	return e
end

-- Sets an integration's state: "attached", "waiting" (its window is not
-- loaded yet) or "off" (this client lacks what it needs), with the reason.
function N.Set(key, state, why)
	local e = N.by[key]
	if not e then return end
	e.state, e.why = state, why and tostring(why):sub(1, 160) or nil
end

-- The value at a dotted path from the globals ("AuctionHouseFrame.SearchBar")
-- when it has the type wanted; second value: the path that is missing.
function N.Find(path, want)
	local t = _G
	local walked = {}
	local parts = {}
	for part in path:gmatch("[^%.]+") do parts[#parts + 1] = part end
	for i, part in ipairs(parts) do
		walked[#walked + 1] = part
		t = t[part]
		if i == #parts then
			if (want and type(t) ~= want) or t == nil then return nil, table.concat(walked, ".") end
		elseif type(t) ~= "table" then
			return nil, table.concat(walked, ".")
		end
	end
	return t
end

-- The first of `paths` ({ path, type }) that is missing, or nil when all
-- are there.
function N.Missing(paths)
	for _, p in ipairs(paths) do
		local _, missing = N.Find(p[1], p[2])
		if missing then return missing end
	end
	return nil
end

-- Runs a post-hook after `obj[method]` (the original runs untouched; an
-- error in `fn` is caught). False when there is nothing to hook.
function N.Hook(obj, method, fn)
	if not (hooksecurefunc and type(obj) == "table" and type(obj[method]) == "function") then return false end
	ns.HookGame(obj, method, function(...) ns.Safe(fn, ...) end)
	return true
end

-- Attaches an integration once: `attach` returns true (attached), "wait"
-- and why (its window is not loaded yet), or false and what is missing.
-- An error leaves it off and is recorded.
function N.Try(key, attach)
	local e = N.by[key]
	if not e then return nil end
	if e.state == "attached" then return "attached" end
	local ok, done, why = pcall(attach)
	if not ok then
		N.Set(key, "off", done)
		ns.RecordError(done)
	elseif done == true then
		N.Set(key, "attached")
	elseif done == "wait" then
		N.Set(key, "waiting", why)
	else
		N.Set(key, "off", why and (T("manca ", "missing ") .. tostring(why)) or nil)
	end
	return e.state
end

-- For /ac selftest: one result per integration ({ n, ok, x }); waiting
-- is fine (the game loads those windows when they first open).
-- Each row a game list shows now, with its data. A list the game has not
-- laid out yet has no view (the Auctions tab's list gets one when the tab
-- is first shown): asking it for its rows then is an error inside the
-- game's code («ScrollBox.lua:595: attempt to index a nil value», what
-- 0.9.0 recorded), so such a list is left alone. A row can come without
-- data (the game's own code finds some while its table builder fills
-- them): `fn` still runs on it, so that a reused row loses a label it no
-- longer earns, and reads what it can. An error in `fn` is caught for
-- that row alone, and nothing is returned to the game's loop (a true
-- value would stop it). False when there was nothing to go through.
function N.EachRow(box, fn)
	if type(box) ~= "table" or type(box.ForEachFrame) ~= "function" then return false end
	if type(box.GetView) == "function" and box:GetView() == nil then return false end
	local ok, err = pcall(box.ForEachFrame, box, function(frame, elementData)
		if type(frame) ~= "table" then return end
		local done, why = pcall(fn, frame, elementData)
		if not done then ns.RecordError(why) end
	end)
	if not ok then
		ns.RecordError(err)
		return false
	end
	return true
end

function N.Results()
	local out = {}
	for _, e in ipairs(N.list) do
		local text
		if e.state == "attached" then
			text = T("agganciato", "attached")
		elseif e.state == "waiting" then
			text = T("in attesa: ", "waiting: ") .. tostring(e.why or T(e.waits[1], e.waits[2]))
		else
			text = T("spento: ", "off: ") .. tostring(e.why or "?")
		end
		out[#out + 1] = { n = T("Nel gioco: ", "In game: ") .. T(e.label[1], e.label[2]), ok = e.state ~= "off", x = text }
	end
	return out
end

-- The key on the game's own windows (Session.lua's ns.NextAction): the
-- auction house's step, else the profession window's. nil elsewhere.
function N.Next()
	local A, K = ns.NativeAuction, ns.NativeCraft
	local S = ns.Session
	local did = A and A.Next and A.Next(S and S.KeySide and S.KeySide())
	if did then return did end
	return K and K.Next and K.Next() or nil
end

N.Define("tooltip", { "Tooltip: cosa fare con l'oggetto", "Tooltip: what to do with the item" }, { "si aggancia al caricamento", "attaches when the addon loads" })

-- Shift shows more in a tooltip: an item tooltip already on screen is drawn
-- again when it is pressed or let go (where the client can).
ns.On("MODIFIER_STATE_CHANGED", function(_, key)
	if key ~= "LSHIFT" and key ~= "RSHIFT" then return end
	local tt = GameTooltip
	if not (type(tt) == "table" and tt.IsShown and tt:IsShown() and type(tt.RefreshData) == "function") then return end
	-- (An item's only: a creature's in a fight holds words the game keeps
	-- from addons, and drawn again from here it could come out empty.)
	local kind = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
	if kind and type(tt.IsTooltipType) == "function" then
		local ok, item = pcall(tt.IsTooltipType, tt, kind)
		if not (ok and item) then return end
	end
	pcall(tt.RefreshData, tt)
end)

-- ----------------------------------------------------- the game's layouts
--
-- Some of the game's windows lay their rows out by themselves (the sell
-- windows, a commodity's buy page: VerticalLayoutFrame). They go through
-- every child, and leave out those without a `layoutIndex`: a line or a
-- button of the addon's needs nothing to stay out of the rows. A field
-- written on it to say so (`ignoreInLayout`) is read by the game as the
-- window opens, and all the game does after reading it counts as the
-- addon's: up to 0.29 each visit to the sell window marked it that way, and
-- through its closing the bags, the mail and the merchant's page. So nothing
-- the layout reads is ever written on a widget the addon puts in a window of
-- the game's (test_clean.lua goes through them as the game does).
N.Layout = { "ignoreInLayout", "includeInLayout", "includeAsLayoutChildWhenHidden", "layoutIndex", "expand", "align",
	"topPadding", "bottomPadding", "leftPadding", "rightPadding", "minimumWidth", "fixedWidth", "fixedHeight", }

-- ------------------------------------------------------------ the verdict

-- One colour code in every game window the addon writes in (the tooltip,
-- the profession window's labels, the auction house's lines, the bags'
-- corners, the sell window's line): green earns, amber is a caution, red
-- loses, grey is information; gold marks your plan's and your path's own
-- steps and an amount that is neither a gain nor a loss (a price, a net).
local GOLD = { 0.85, 0.72, 0.4 }
local GREEN = { 0.4, 0.86, 0.5 }
local ORANGE = { 1, 0.76, 0.3 }
local RED = { 1, 0.36, 0.33 }
local GREY = { 0.62, 0.62, 0.62 }
N.COLORS = { gold = GOLD, green = GREEN, orange = ORANGE, amber = ORANGE, red = RED, grey = GREY }
-- The same colours as escape codes, for the labels written on the game's
-- own rows.
N.HEX = { gold = "|cffd9b866", green = "|cff66db80", amber = "|cffffc24d", red = "|cffff5c54", grey = "|cff9e9e9e" }

-- An amount said as the code has it: a gain green with its sign, a loss
-- red with its sign, anything else (a price, a net) gold; nil for nothing
-- (never "+0c").
function N.Figure(copper, how)
	local v = tonumber(copper)
	if not v or v ~= v then return nil end
	if how == "net" or how == "approx" then
		if v <= 0 then return nil end
		return (how == "approx" and "~" or "") .. ns.Coins(v), GOLD
	end
	if math.floor(math.abs(v) + 0.5) == 0 then return nil end
	if v > 0 then return "+" .. ns.Coins(v), GREEN end
	return "-" .. ns.Coins(v), RED
end

local function positive(v)
	return type(v) == "number" and v == v and v > 0 and v < 1e15
end

local function coins(c) return ns.Coins(c) end

local function bags(itemID)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, false)) or 0
end

-- An item's price beside advice that has no number of its own («Tienilo»,
-- «Apri Alchimia una volta»): one unit's, and what the bags hold of it is
-- worth when that is more: «6× 2g 71s = 16g 26s».
function N.PriceText(itemID, price)
	price = tonumber(price)
	if not positive(price) then return nil end
	local n = bags(itemID)
	return n > 1 and string.format("%d× %s = %s", n, coins(price), coins(price * n)) or coins(price)
end

-- How fast a lot sells, in words: the app's measure for the item, else the
-- guard's estimate from the sales a day (nil when unknown).
function N.Speed(itemID, qty, price)
	local G = ns.Guard
	local a = G and G.Duration and positive(price) and G.Duration(itemID, qty or 1, price) or nil
	local line = G and G.AppSell and G.AppSell(itemID, price, a and a.first)
	local s = line and line.s
	local hours
	if s == "within_day" then hours = 12 elseif s == "two_or_three" then hours = 48 elseif s == "slow" then hours = 100 end
	if not hours then hours = a and tonumber(a.hours) end
	if not hours then return nil end
	if hours <= 24 then return T("si vende in giornata", "sells within the day") end
	if hours <= 72 then return T("si vende in 2-3 giorni", "sells in 2-3 days") end
	return T("si vende piano", "sells slowly")
end

-- A sale in the tooltip's head: «Vendine 5 a 54c» (one: «Vendi a 54c»), what
-- the units net at that price after the house's cut and the deposits
-- expected to be lost (Guard.lua G.Outlet), and how fast they sell with
-- the least to take («Si vende in giornata · non sotto 50c»). `qty`: the
-- units said (those in the bags, at most the plan's lot).
local function sellAt(itemID, price, qty, floor, bound)
	qty = math.max(1, math.floor(tonumber(qty) or 1))
	local text = qty > 1 and string.format(T("Vendine %d a %s", "Sell %d at %s"), qty, coins(price)) or string.format(T("Vendi a %s", "Sell at %s"), coins(price))
	local G = ns.Guard
	local v = G and G.Outlet and G.Outlet(itemID, { qty = qty, ask = price, bound = bound })
	local speed = N.Speed(itemID, qty, price)
	local parts = {}
	if speed then parts[#parts + 1] = speed end
	if floor then parts[#parts + 1] = string.format(T("non sotto %s", "not below %s"), coins(floor)) end
	return { text = text, color = GREEN, kind = "sell", price = price, floor = floor, figure = v and v.auction, fig = "net",
		context = #parts > 0 and N.Capital(table.concat(parts, " · ")) or nil }
end

-- A sentence's first letter in capitals (an ASCII one: the others stay).
function N.Capital(s)
	if type(s) ~= "string" then return s end
	return (s:gsub("^%l", string.upper))
end

-- How long a planned batch takes to sell, in one short line: «si vende in
-- ~2 giorni: 319 in vendita, 198 al giorno». `sells` is the app's { d =
-- days for the whole batch, q = units on sale ahead of it (the player's
-- own among them), v = sold a day }; with `left` of `n` crafts still to
-- make, only their units are counted after the queue. Second value: the
-- batch would wait over a day. nil without the app's figures.
function N.SellsText(sells, left, n)
	if type(sells) ~= "table" then return nil end
	local d, q, v = tonumber(sells.d), tonumber(sells.q), tonumber(sells.v)
	if not (d and q and positive(v)) or d ~= d or d < 0 or q < 0 then return nil end
	n, left = tonumber(n), tonumber(left)
	if n and left and n > 0 and left >= 0 and left < n then
		d = (q + math.max(0, d * v - q) * left / n) / v
	end
	local when
	if d <= 1 / 24 then
		when = T("entro un'ora", "within the hour")
	elseif d <= 1 then
		when = T("in giornata", "within the day")
	elseif d < 1.5 then
		when = T("in poco più di un giorno", "in a little over a day")
	else
		when = string.format(T("in ~%d giorni", "in ~%d days"), math.floor(d + 0.5))
	end
	local sold = v >= 10 and string.format("%d", math.floor(v + 0.5)) or string.format("%.1f", v)
	return string.format(T("si vende %s: %d in vendita, %s al giorno", "sells %s: %d on sale, %s a day"), when, math.floor(q + 0.5), sold), d > 1
end
ns.SellsText = N.SellsText

-- ------------------------------------------------- what your professions need

-- What the character's own professions still need, by item: the materials
-- of the steps of a path to 300 still ahead (`kind` "path", the
-- profession and the units the steps use), the item that teaches a recipe
-- the path learns ("learn", from which skill), a tool the path makes once
-- ("path"). `keep`: the units of it not to sell, those the path would
-- otherwise buy (what it makes on the way it makes again). An essence held
-- that converts into the other one of its tier the path is short of
-- (Leveling.lua L.FromHeld) is needed too: `into`, the one it gives. Read
-- from the path (Leveling.lua) as it stands now; the addon's own lists of
-- things to sell leave these out, the app's keep what the path uses
-- (N.Spare). What is needed of an essence goes by how many are held: how
-- many of each the bags held then is in `counted`.
local counted = setmetatable({}, { __mode = "k" })
function N.Needed()
	local out = {}
	local L, c = ns.Leveling, ns.Char and ns.Char()
	if not (L and L.Current and type(c) == "table" and type(c.professions) == "table") then return out end
	for _, p in ipairs(c.professions) do
		local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name)
		local ok, path, rows = pcall(L.Current, slug)
		if ok and path and not path.closed and type(rows) == "table" then
			local short = {}
			for _, r in ipairs(rows) do
				if r.kind == "c" then
					local share = tonumber(r.share) or 1
					for _, m in ipairs(type(r.step.m) == "table" and r.step.m or {}) do
						local id, n = tonumber(m[1]), math.ceil((tonumber(m[2]) or 0) * share - 1e-9)
						if id and n > 0 then
							local e = out[id]
							if not e then
								e = { kind = "path", prof = p.name, n = 0, keep = 0 }
								out[id] = e
							end
							if e.kind == "path" then
								e.n = e.n + n
								local used = m[7] == "craft" and math.ceil((tonumber(m[3]) or 0) * share - 1e-9) or n
								e.keep = (e.keep or 0) + used
							end
							if m[7] ~= "craft" and m[7] ~= "vendor" then short[id] = (short[id] or 0) + math.ceil((tonumber(m[4]) or 0) * share - 1e-9) end
						end
					end
					local l = r.learn
					if l and l.item and not (out[l.item] and out[l.item].kind == "learn") then
						out[l.item] = { kind = "learn", prof = p.name, from = tonumber(r.step.a) or tonumber(r.from) or 0 }
					end
				elseif r.kind == "t" and tonumber(r.tool) and not out[r.tool] then
					out[r.tool] = { kind = "path", prof = p.name, n = 1, keep = 1 }
				end
			end
			for id, h in pairs(L.FromHeld and L.FromHeld(path, short) or {}) do
				local e = out[h.i]
				if not e then
					e = { kind = "path", prof = p.name, n = 0, keep = 0, into = id }
					out[h.i] = e
				end
				if e.kind == "path" then e.n, e.keep = e.n + h.n, (e.keep or 0) + h.n end
			end
		end
	end
	local held = {}
	for _, pair in ipairs(ns.Disenchant and ns.Disenchant.ESSENCES or {}) do
		if out[pair[1]] or out[pair[2]] then held[pair[1]], held[pair[2]] = bags(pair[1]), bags(pair[2]) end
	end
	counted[out] = held
	return out
end

-- N.Needed as it stands now, worked out once per change (ns.Memo); read
-- only.
function N.NeededNow()
	if ns.Memo then return ns.Memo("native:needed", N.Needed, true) end
	return N.Needed()
end

-- Of `count` units of an item in the bags, those the path to 300, the
-- next raid nights (Raid.lua R.Keep), the quests in the log (Quests.lua
-- G.Keep) and the recipes that make more gold of them (Home.lua
-- H.CraftKeep) and the recipes followed (Follow.lua F.Keeps) leave to sell:
-- what they would buy again is not sold. All of them when none uses it.
function N.Spare(itemID, count)
	local e = N.NeededNow()[itemID]
	if e and e.kind == "learn" then return 0 end
	local craft = ns.Home and ns.Home.CraftKeep and ns.Home.CraftKeep(itemID)
	-- (What the recipes followed still take, once: with the plan's crafts, or
	-- among those that make more gold of it, they may be the same.)
	local follows = math.max(0, (ns.Follow and ns.Follow.Keeps and ns.Follow.Keeps(itemID) or 0) - (craft and craft.n or 0))
	local keep = math.max(e and tonumber(e.keep) or 0, follows) + (ns.Raid and ns.Raid.Keep and ns.Raid.Keep(itemID) or 0) + (craft and craft.n or 0)
		+ (ns.QuestGoods and (ns.QuestGoods.Keep(itemID)) or 0)
	if keep <= 0 then return count end
	-- (A craft's materials are counted on those of the bags alone: more of
	-- them in the bank frees none.)
	count = math.max(0, count - (craft and craft.n or 0))
	local held = math.max(count + (craft and craft.n or 0), (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true)) or 0)
	return math.max(0, math.min(count, held - keep))
end

-- ------------------------------------------- a profession never read

-- A profession whose recipes the addon has never read for this character
-- (its window never opened: no recipe of it among the character's, and no
-- path from the app or of the addon's own) cannot say what it needs: before
-- the first read, every material of an Alchemy path looked like something
-- to sell. Until then its trade goods and recipe items get no word to sell
-- them, at auction or to a merchant, and no green corner; the line says to
-- open it once. Gathering professions (no recipes) are never unread.

-- The professions that have recipes: the game's own table of them
-- (SkillData.lua), by key.
local function crafting(slug)
	local lines = ns.SkillData and ns.SkillData.lines
	return slug ~= nil and type(lines) == "table" and lines[slug] ~= nil
end

-- The character's professions never read: { [slug] = its name in the game }
-- (not one the player does not raise: it needs nothing).
local function readUnread()
	local out = {}
	local c = ns.Char and ns.Char()
	if not (type(c) == "table" and type(c.professions) == "table") then return out end
	local L = ns.Leveling
	local todo, any = {}, false
	for _, p in ipairs(c.professions) do
		local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name)
		if crafting(slug) and not (L and L.Off and L.Off(slug)) then
			todo[slug] = p.name
			any = true
		end
	end
	if not any then return out end
	-- A recipe of it the character knows: read.
	for spell in pairs(type(c.recipes) == "table" and c.recipes or {}) do
		local slug = L and L.RecipeProfession and L.RecipeProfession(spell)
		if slug and todo[slug] then
			todo[slug] = nil
			if next(todo) == nil then return out end
		end
	end
	-- A path that knows its needs (the app's, or one worked out from what
	-- another character of the account read): not unread either.
	for slug, name in pairs(todo) do
		local ok, path = pcall(function() return L and L.Path and L.Path(name) end)
		if not (ok and path and not path.closed) then out[slug] = name end
	end
	return out
end

-- Kept per stamp: the tooltip and the lists ask for every item.
function N.UnreadProfessions()
	if ns.Memo then return ns.Memo("native:unread", readUnread) end
	return readUnread()
end

-- Which professions may use a trade good, by the game's kind of it
-- (GetItemInfoInstant's subclass of Trade Goods, class 7), on the wide
-- side: a profession left out here would see its materials offered for
-- sale before it is read. A kind not listed may go into any of them. Not
-- Mining: smelting is its only recipe, and ore is what a miner sells.
local TRADE_GOODS = {
	[1] = { engineering = true }, -- parts
	[2] = { engineering = true }, -- explosives
	[3] = { engineering = true }, -- devices
	[5] = { tailoring = true, ["first-aid"] = true, leatherworking = true, engineering = true, blacksmithing = true }, -- cloth
	[6] = { leatherworking = true, tailoring = true, blacksmithing = true, engineering = true }, -- leather
	[7] = { blacksmithing = true, engineering = true, alchemy = true, enchanting = true, leatherworking = true, tailoring = true }, -- metal and stone
	[8] = { cooking = true }, -- meat
	[9] = { alchemy = true, enchanting = true, engineering = true }, -- herbs
	[10] = { alchemy = true, blacksmithing = true, enchanting = true, engineering = true, leatherworking = true, tailoring = true }, -- elemental
	-- Vials, thread, dyes, flux, salt, spices, wood.
	[11] = { alchemy = true, blacksmithing = true, cooking = true, enchanting = true, engineering = true, leatherworking = true, tailoring = true }, -- other
	[12] = { enchanting = true, blacksmithing = true, leatherworking = true, tailoring = true, engineering = true }, -- enchanting
}

-- The names of the unread professions that may need an item (a trade good
-- or a recipe item), in the character's order; nil when none (gear, junk,
-- a potion, or no profession unread).
function N.UnreadFor(itemID)
	if not itemID then return nil end
	local unread = N.UnreadProfessions()
	if next(unread) == nil then return nil end
	local info = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
	if not info then return nil end
	local ok, _, _, _, _, _, class, subclass = pcall(info, itemID)
	if not ok then return nil end
	local may
	if class == 7 then
		may = TRADE_GOODS[subclass]
	elseif class == 9 then
		local slug = ns.RecipeItems.SUBCLASS[subclass] -- (a book teaches none)
		if not slug then return nil end
		may = { [slug] = true }
	else
		return nil
	end
	local c = ns.Char and ns.Char()
	local names = {}
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name)
		if slug and unread[slug] and slug ~= "mining" and (may == nil or may[slug]) then names[#names + 1] = unread[slug] end
	end
	return #names > 0 and names or nil
end

-- «Apri Alchimia una volta: potrebbe servirti»: honest, since nothing is
-- known yet of what the profession needs.
function N.UnreadText(names)
	local list = type(names) == "table" and names or { tostring(names) }
	local who = #list > 1 and (table.concat(list, ", ", 1, #list - 1) .. T(" o ", " or ") .. list[#list]) or tostring(list[1])
	return string.format(T("Apri %s una volta: potrebbe servirti", "Open %s once: you may need it"), who)
end

-- What the character's professions need of one item: the path's (above),
-- else, while a profession that may use it has never been read, that
-- ({ kind = "unread", prof, names }), else an item that teaches a recipe
-- of one of its professions it does not know yet ({ kind = "recipe",
-- prof }). nil when nothing. `needed`: N.Needed() when already worked out.
function N.Needs(itemID, needed)
	if not itemID then return nil end
	local e = (needed or N.Needed())[itemID]
	if e then return e end
	local names = N.UnreadFor(itemID)
	if names then return { kind = "unread", prof = names[1], names = names } end
	local R = ns.RecipeItems
	local prof = R and R.ForMe and R.ForMe(itemID)
	if prof then return { kind = "recipe", prof = prof } end
	return nil
end

-- The verdict for an item the professions need (`held`: units of it in
-- the bags and the bank; none held, a material is not "kept"): the head
-- line and its context.
local function neededText(need, held)
	local prof = tostring(need.prof)
	if need.kind == "learn" then
		return string.format(T("Imparala per salire di %s", "Learn it for your %s path"), prof),
			string.format(T("Il percorso la usa da abilità %d", "The path uses it from skill %d"), need.from or 0)
	elseif need.kind == "recipe" then
		return string.format(T("Imparala: è una ricetta di %s che non conosci", "Learn it: a %s recipe you do not know yet"), prof), nil
	end
	local ahead = string.format(T("I passi che restano ne usano %d", "The steps ahead use %d"), need.n or 0)
	if need.into then
		local name = ns.Items and ns.Items.Name(need.into) or ("#" .. tostring(need.into))
		ahead = string.format(T("Convertine %d (clic destro): i passi che restano usano %s", "Convert %d (right-click): the steps ahead use %s"), need.n or 0, name)
	end
	if need.kind == "path" and held == 0 then
		return string.format(T("Serve per salire di %s", "Your %s path uses it"), prof), ahead
	end
	return string.format(T("Tienilo per salire di %s", "Keep it for your %s path"), prof), ahead
end
N.NeededText = neededText

-- What the planned crafts left make and use, for the verdict.
local function plannedCrafts(lists)
	local out = {}
	for _, line in ipairs(lists.crafts or {}) do
		local sch = ns.db and ns.db.schematics and ns.db.schematics[line.spell]
		local n = tonumber(line.n) or 0
		local left = sch and ns.Session.CraftLeft(line.spell, n) or 0
		if left > 0 then
			out[#out + 1] = { spell = line.spell, sch = sch, left = left, n = n, sells = line.sells, name = ns.Plain(line.name or sch.name or ""),
				profit = (tonumber(line.profit) and n > 0) and math.floor(line.profit * left / n + 0.5) or nil, outlet = line.outlet, by = line.by,
				usual = tonumber(line.usual) }
		end
	end
	return out
end

-- What to do with an item, the tooltip's head (Market.lua): { text (what
-- to do, short: «Crea 5», «Vendine 7 a 60c», «Tienilo»), color (the colour
-- code: green earns, amber a caution, red loses, grey information, gold
-- your path's own), kind, figure (its one number, copper) with `fig`
-- ("gain": signed, green or red; "net" or "approx": a price or a net,
-- gold) or `figureText`/`figureColor` (points, «+1s a creazione»), context
-- (one short line: why, how fast it sells, what the set still lacks) with
-- `contextColor` (amber for a caution), detail (the whole sentence, for
-- Shift) }; a sale also `price`, the unit price it says, and from the
-- plan's posts `floor`, the least to take; a sale or a merchant from your
-- bags `value`, the one valuation it rests on: G.Outlet. nil when there is
-- nothing to say. In order:
-- buy it (the plan's complete sets, saying which craft it is for and what
-- else the set needs; a bargain; a trade between houses), a reagent of
-- the plan you hold or one to wait for (its set cannot be completed),
-- craft it (the plan, the stock for the reset), sell it (the plan, today's
-- lot; never a material or recipe of a profession never read), the app's
-- word on your stock, what your professions need (a profession never
-- read: open it once), sell it from your bags or to a merchant (the one
-- valuation), a recipe worth learning, a piece of gear for you, a reagent
-- to keep.
-- `o`: { gain = gear points, de = the disenchant advice (false: none),
-- state } when already known.
-- Where the item under the mouse is, from the tooltip's own data:
-- "equipped" (worn: nothing to sell or disenchant), "bound" (soulbound or
-- otherwise not tradable: no auction for this copy), or nil.
local NOT_TRADABLE = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true }
local function boundText(t)
	return type(t) == "string" and not ns.Secret(t) and (t == ITEM_SOULBOUND or t == ITEM_BIND_ON_PICKUP or t == ITEM_ACCOUNTBOUND
		or t == ITEM_BNETACCOUNTBOUND or t == ITEM_BIND_QUEST)
end
function N.ItemState(data)
	if type(data) ~= "table" then return nil end
	local guid = data.guid
	if type(guid) == "string" and not ns.Secret(guid) and C_Item and C_Item.GetItemLocation then
		local ok, loc = pcall(C_Item.GetItemLocation, guid)
		if ok and type(loc) == "table" and type(loc.IsEquipmentSlot) == "function" then
			local ok2, worn = pcall(loc.IsEquipmentSlot, loc)
			if ok2 and worn == true then return "equipped" end
		end
	end
	local bindType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.ItemBinding
	for _, line in ipairs(type(data.lines) == "table" and data.lines or {}) do
		if type(line) == "table" then
			local bonding, text = line.bonding, line.leftText
			-- Older tooltip data keeps its fields in `args`.
			for _, a in ipairs(type(line.args) == "table" and line.args or {}) do
				if type(a) == "table" and a.field == "bonding" then bonding = a.intVal end
				if type(a) == "table" and a.field == "leftText" then text = a.stringVal end
			end
			if bindType and line.type == bindType and NOT_TRADABLE[bonding] then return "bound" end
			if boundText(text) then return "bound" end
		end
	end
	return nil
end
ns.ItemState = N.ItemState

-- A bargain in the tooltip's head: «Compra fino a 3, max 75s», what the
-- units earn at that most once sold again (the terminal's rule: the resale
-- price less the cut, or what one gives disenchanted, which is already
-- net), and why in a few words («Un'occasione: rivendila a 1g»,
-- «Da disincantare: in media 94s l'uno»). `l`: the line ({ need, max,
-- sell, de, vendor, i }).
function N.DealVerdict(l)
	local need, max, sell = tonumber(l.need) or 0, tonumber(l.max) or 0, tonumber(l.sell)
	local out = { text = string.format(T("Compra fino a %d, max %s", "Buy up to %d, max %s"), need, coins(max)), color = GREEN, kind = "buy" }
	if l.de then
		local D = ns.Disenchant
		local average = D and D.AverageText and (D.AverageText(l))
		out.context = average and (T("Da disincantare: ", "To disenchant: ") .. average) or T("Da disincantare", "To disenchant")
		if sell then out.figure, out.fig = ns.Queue.DealProfit(l, need), "gain" end
	else
		if sell then
			out.figure, out.fig = ns.Queue.DealProfit(l, need), "gain"
			out.context = string.format(T("Un'occasione: rivendila a %s", "A bargain: sell it again at %s"), coins(sell))
		else
			out.context = T("Un'occasione: rivendila", "A bargain: sell it again")
		end
		-- How the ones like it turned out (Proof.lua); in full with Shift.
		local proof = ns.Proof and ns.Proof.Short(l)
		-- Much more on sale than usual, or a price counted to come back:
		-- they fail more often (Why.lua), and that is said first.
		local few
		if ns.Why then out.crowd, few = ns.Why.Risk(l) end
		if few then
			out.context = out.context .. " · " .. few
		elseif proof then
			out.context = out.context .. " · " .. proof
		end
		if proof then out.proof = ns.Proof.Text(l) end
	end
	if out.figure and out.figure <= 0 then out.figure = nil end
	return out
end

-- What the verdict reads of the plan is the same for every item and
-- changes only with what moves the stamp: worked out once per stamp
-- (ns.Memo) rather than at each tooltip, and only read here.
local function kept(key, fn)
	if ns.Memo then return ns.Memo(key, fn, "still") end
	return fn()
end
local function readHouse() return (ns.Queue.HouseMatches()) end
local function readCrafts() return plannedCrafts(ns.Lists()) end
local function readDeals() return ns.Queue.Deals() end
local function readHeld() return ns.Disenchant.Held() end
-- What to buy or sell of the app's list, said at another house than its own:
-- which one it is.
local function elsewhere(v)
	local house = ns.Session.Elsewhere()
	if house then v.context = v.context and ns.Session.AtHouse(v.context, house) or ns.Queue.HouseName(house) end
	return v
end

function N.Verdict(itemID, link, o)
	if not itemID then return nil end
	o = o or {}
	-- What you wear: nothing to sell or disenchant.
	if o.state == "equipped" then return { text = T("Lo indossi", "You wear it"), color = GREY, kind = "worn" } end
	if ns.Never and ns.Never.Is(itemID) then return { text = T("Mai questo oggetto: l'hai scelto tu", "Never this item: your choice"), color = GREY, kind = "never" } end
	-- A bound copy cannot go to the auction house: a merchant or
	-- disenchanting only.
	local bound = o.state == "bound"
	local d = ns.AppData()
	local lists = ns.Lists()
	local Q, G = ns.Queue, ns.Guard
	local bought = (d and Q and Q.KeptLedger and Q.KeptLedger().bought) or {}

	-- Buy: the plan's complete sets (an older app's lines one by one), then
	-- the bargains and the trades between houses, all within the gold less
	-- the plan's reserve: the quantities of the auction house's list here
	-- (AuctionQueue.lua), the merchant's for the plan's merchant reagents.
	local sets = d and ns.Sets and ns.Sets.Current() or nil
	local entry
	for _, e in ipairs(Q and Q.KeptBuyList and Q.KeptBuyList() or {}) do
		if e.i == itemID and (tonumber(e.need) or 0) > 0 and not (e.level and not e.set) then entry = e break end
	end
	-- A piece of gear "of the …": the bargain to sell again is the plain
	-- item's (what a copy gives disenchanted, or at a merchant, is not).
	local versioned = link and ns.VariantFromLink(link) ~= ""
	if entry and entry.kind == "deal" and versioned and not entry.de and not entry.vendor then entry = nil end
	if entry and entry.kind == "deal" then
		return N.DealVerdict(entry)
	elseif entry and entry.kind == "carry" then
		return N.CarryVerdict(entry, entry.need)
	elseif entry then
		return ns.Sets.BuyHead(entry)
	end
	local line = sets and ns.Sets.LineFor(sets, itemID)
	if line and line.vendor and line.need > 0 then
		return ns.Sets.BuyHead(line)
	end
	-- Elsewhere than at the house the app's list is for: its bargains and
	-- the trades from another house, each within the gold the sets leave.
	-- (Without the app the list above has the addon's own, all of them: one
	-- it does not ask is not paid by the gold less the reserve.)
	local left = sets and sets.left
	local function within(need, max)
		if left == nil then return need end
		return math.min(need, math.floor(math.max(0, left) / math.max(1, max)))
	end
	local deals = Q and Q.Deals and kept("native:deals", readDeals) or {}
	for _, l in ipairs((not d or (Q and Q.HouseMatches and kept("native:house", readHouse))) and {} or deals) do
		if l.i == itemID and positive(l.n) and positive(l.max) and (l.de or l.vendor or not versioned) then
			local need = within(l.n - (bought[itemID] or 0), l.max)
			if need > 0 then
				return elsewhere(N.DealVerdict({ need = need, max = l.max, sell = tonumber(l.sell), de = l.de, vendor = l.vendor, i = itemID, n = l.n, p = l.p, u = l.u, sold = l.sold, crowd = l.crowd, back = l.back, up = l.up }))
			end
		end
	end
	local here = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "neutral" or ((UnitFactionGroup and UnitFactionGroup("player")) or ""):lower()
	for _, l in ipairs(type(lists.carry) == "table" and lists.carry or {}) do
		if l.i == itemID and l.at ~= here and positive(l.max) and positive(l.sell) and positive(l.n) then
			local need = within(l.n - (bought[itemID] or 0), l.max)
			if need > 0 then
				return N.CarryVerdict({ max = l.max, sell = l.sell, to = l.to, profit = tonumber(l.p) }, need)
			end
		end
	end

	-- A reagent of the plan: what the units held are for and what the set
	-- still lacks, or why not to buy it now.
	local reagent, why, how = nil, nil, nil
	if sets then reagent, why, how = ns.Sets.ReagentHead(sets, itemID) end
	if reagent then
		return { text = reagent, context = N.Capital(why), color = how == "wait" and ORANGE or GREY, contextColor = how == "wait" and ORANGE or nil, kind = how == "wait" and "wait" or "keep" }
	end

	-- Craft.
	local planned = kept("native:crafts", readCrafts)
	for _, k in ipairs(planned) do
		if k.sch.out == itemID then
			-- Under it, how long the batch takes to sell behind the units on sale.
			local sub, slow = N.SellsText(k.sells, k.left, k.n)
			if k.usual then sub, slow = G.OnlyToday(k.usual), true end
			local outlet = ns.CraftQueue and ns.CraftQueue.OutletText and ns.CraftQueue.OutletText(k) or ""
			return { text = string.format(T("Crea %d", "Craft %d"), k.left) .. outlet, color = (k.profit and k.profit < 0) and RED or GREEN, kind = "craft",
				figure = k.profit, fig = "gain", context = sub and N.Capital(sub) or nil, contextColor = slow and ORANGE or nil }
		end
	end
	local reset = ns.Never and ns.Never.ResetLines() or {}
	for _, l in ipairs(reset) do
		local spell = tonumber(l.spell)
		if l.i == itemID and spell and spell > 0 then
			local toMake = (tonumber(l.n) or 0) - (ns.CraftQueue and ns.CraftQueue.Done(spell) or 0)
			if toMake > 0 then return { text = string.format(T("Crea %d per il reset", "Craft %d for the reset"), toMake), color = GREEN, kind = "craft" } end
		end
	end

	-- All of it asked by a quest in the log.
	if bags(itemID) > 0 and ns.QuestGoods then
		local n, q = ns.QuestGoods.Keep(itemID)
		if n >= bags(itemID) then return { text = string.format(T("Tienilo per la missione «%s»", "Keep it for the quest \"%s\""), ns.QuestGoods.Title(q)), color = GREEN, kind = "keep" } end
	end

	-- How many of it are free to sell. What they are kept for is worked out
	-- again when the bags move, in the frames after the first look (ns.Memo's
	-- `slow`): until then, for a material of the recipes known (`had`) or an
	-- essence of the path's with another number of it in the bags than when
	-- it was, neither "sell" nor "keep", which materials just bought were
	-- told wrong.
	local told, inBags = ns.told, bags(itemID)
	local craft, had = nil, nil
	if ns.Home and ns.Home.CraftKeep then craft, had = ns.Home.CraftKeep(itemID) end
	local spare = N.Spare(itemID, math.max(1, inBags))
	local essences = counted[N.NeededNow()] or {}
	if ns.told ~= told and inBags > 0 and not bound and (had and had ~= inBags or essences[itemID] and essences[itemID] ~= inBags) then
		return { text = ns.InCombat() and T("Vendere o tenere: dopo il combattimento", "Sell or keep: after the fight") or T("Vendere o tenere: un attimo, faccio i conti", "Sell or keep: one moment, working it out"),
			color = GREY, kind = "wait", late = true }
	end

	-- All of it better crafted than sold (Home.lua H.CraftKeep).
	if craft and inBags > 0 and not bound and craft.n >= inBags then
		local sold = G and G.Outlet and G.Outlet(itemID, { qty = inBags })
		sold = sold and (sold.outlet == "auction" and tonumber(sold.auction) or sold.outlet == "merchant" and (tonumber(sold.merchant) or 0) * inBags) or nil
		local context
		if positive(sold) then
			context = string.format(inBags > 1 and T("Venduti adesso: %s. Usandoli guadagni circa %s in più", "Sold now: %s. Using them brings about %s more")
				or T("Venduto adesso: %s. Usandolo guadagni circa %s in più", "Sold now: %s. Using it brings about %s more"), coins(sold), coins(craft.all or craft.gain))
		else
			context = string.format(T("+%s a creazione, più che a venderlo così", "+%s a craft, more than selling it as it is"), coins(craft.gain))
		end
		return { text = string.format(inBags > 1 and T("Tienili per creare %s", "Keep them to craft %s") or T("Tienilo per creare %s", "Keep it to craft %s"), craft.name), color = GREEN, kind = "keep", context = context }
	end

	-- Sell. Not what was bought to disenchant: its word is the disenchant
	-- line's (Disenchant.lua). Nor a material or recipe a profession never
	-- read may need (N.UnreadFor): its line comes below, with the needs.
	local toDisenchant = (ns.Disenchant and ns.Disenchant.Held and kept("native:held", readHeld) or {})[itemID] ~= nil
	local unread = N.UnreadFor(itemID)
	local noSale = bound or toDisenchant or unread ~= nil or spare <= 0
	for _, l in ipairs(noSale and {} or lists.posts or {}) do
		if l.i == itemID and positive(l.normal) then
			-- (As many as the guide's step says, less those posted: none left
			-- of them, what follows says what to do with the rest.)
			local n = bags(itemID) <= 0 and (tonumber(l.n) or 1) or ns.Session.SellLeft(itemID, tonumber(l.n))
			if n <= 0 then break end
			-- The least to take, said when it is not the price itself.
			local least = positive(tonumber(l.min)) and tonumber(l.min) or nil
			local v = sellAt(itemID, l.normal, math.max(1, math.min(n, spare)), least ~= l.normal and least or nil)
			v.floor = least
			return elsewhere(v)
		end
	end
	for _, l in ipairs(noSale and {} or reset) do
		if l.i == itemID and (tonumber(l.lots) or 0) > 0 and bags(itemID) > 0 and G then
			-- (Today's lot posted: nothing more of it until tomorrow, as the
			-- list to sell and the guide say.)
			local posted = false
			if Q and Q.ResetLots and Q.PostedSince then
				local _, today = Q.PostedSince()
				for _, lot in ipairs(Q.ResetLots()) do
					if lot.i == itemID and lot.n - (tonumber(today[itemID]) or 0) <= 0 then posted = true end
				end
			end
			local ask = not posted and ((G.HoldNow and G.HoldNow(itemID) or {}).price or G.Ask(itemID))
			if ask then
				return { text = string.format(T("Vendi un lotto oggi a %s", "Sell one lot today at %s"), coins(ask)), color = GREEN, kind = "sell", price = ask,
					context = T("La scorta per il reset", "The stock for the reset") }
			end
		end
	end

	-- The app's word on the stock.
	local stock = d and type(d.terminal) == "table" and d.terminal.stock or {}
	for _, l in ipairs(type(stock) == "table" and stock or {}) do
		if l.i == itemID then
			local text = type(l.text) == "string" and l.text ~= "" and ns.Plain(l.text) or nil
			if l.action == "keep" then
				return { text = T("Tienilo", "Keep it"), context = text, color = GREY, kind = "keep" }
			elseif l.action == "vendor" and not unread and spare > 0 and G and G.VendorPrice(itemID) then
				return N.MerchantVerdict(G.VendorPrice(itemID), math.min(spare, bags(itemID)))
			elseif l.action == "sell" and not noSale and positive(tonumber(l.value)) and positive(tonumber(l.n)) then
				return sellAt(itemID, math.floor(l.value / l.n), bags(itemID) > 0 and math.min(l.n, spare) or l.n)
			elseif l.action == "craft" then
				-- «Usalo per creare: crea 5× … con …»: the material goes into a craft.
				return { text = T("Usalo per creare", "Craft with it"), context = text, color = GREEN, kind = "craft" }
			end
		end
	end

	-- What your professions still need: a material of the path to 300, the
	-- recipe it learns, a recipe of yours not known yet. Never to sell.
	local need = N.Needs(itemID, N.NeededNow())
	-- A profession never read may need it: open it once, then the advice
	-- is the real one.
	if need and need.kind == "unread" then
		return { text = N.UnreadText(need.names), color = ORANGE, kind = "unread" }
	end
	if need and need.kind ~= "recipe" then
		local held = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true)) or 0
		local text, context = neededText(need, held)
		return { text = text, context = context, color = GOLD, kind = need.kind == "learn" and "recipe" or "keep", path = true }
	end

	-- A piece of gear that can be disenchanted: the tooltip's one line
	-- (Disenchant.lua) weighs a merchant, the auction house and, for a
	-- character who can, disenchanting, by one valuation; no second figure
	-- here.
	local de = o.de
	if de == nil and ns.Disenchant then de = ns.Disenchant.Advice(itemID, link, nil, o.state) end
	local valued = de and true or false
	-- A recipe of your professions not known yet is not sold either.
	local keep = valued or need ~= nil

	-- Where selling it pays, by the one valuation (Guard.lua G.Outlet): the
	-- same sum the Shift details, the disenchant line and the lists of
	-- things to sell use. Never another suffix's price.
	local value = (not keep and G and G.Outlet and not (versioned and not bound)) and G.Outlet(itemID, { bound = bound }) or nil

	-- Without the app: what the bags hold that pays more at auction.
	if value and not noSale and not d and bags(itemID) > 0 and value.outlet == "auction" and value.ask then
		-- (What is over what is kept: N.Spare.)
		-- (While someone sells low, the price held: Guard.lua G.Hold.)
		local hold = G.HoldNow and G.HoldNow(itemID)
		local v = sellAt(itemID, hold and hold.price or value.ask, math.min(spare, bags(itemID)))
		if hold and hold.kind == "dip" then v.context = string.format(T("C'è chi svende: di solito %s", "Someone is selling low: usually %s"), coins(hold.usual)) end
		v.value = value
		return v
	end

	-- A merchant pays at once what the auction house would net at best (a
	-- bound copy: only a merchant). Never what is kept.
	if value and value.outlet == "merchant" and value.merchant and (spare > 0 or bags(itemID) == 0) then
		local v = N.MerchantVerdict(value.merchant, math.min(spare, bags(itemID)))
		v.value = value
		return v
	end

	-- An item that teaches a recipe.
	local R = ns.RecipeItems
	local a = R and R.Entry and R.Entry(itemID) and R.Advice(itemID)
	if a then
		if a.known then return { text = T("La conosci già", "You already know it"), color = GREY, kind = "recipe" } end
		-- The profit of one craft on the right: «+1s 21c a creazione».
		local function perCraft(v)
			local text, color = N.Figure(v, "gain")
			return text and (text .. T(" a creazione", " a craft")) or nil, color
		end
		if a.level == "good" and a.crafts then
			local f, fc = perCraft(a.profit)
			return { text = T("Comprala", "Buy it"), color = GREEN, kind = "recipe", figureText = f, figureColor = fc,
				context = ns.Words(T("Si ripaga in %d creazioni", "It pays for itself in %d crafts"), a.crafts) }
		end
		if a.profit and a.profit <= 0 then
			local f, fc = perCraft(a.profit)
			return { text = T("Non comprarla: non rende", "Do not buy it: it does not pay"), color = RED, kind = "recipe", figureText = f, figureColor = fc }
		end
		if a.effect and a.demand == "good" then
			return { text = T("Te la chiedono in chat", "Asked for in chat"), color = GREEN, kind = "recipe",
				context = a.services and string.format(T("Si ripaga in %d servizi", "It pays for itself in %d services"), a.services) or nil }
		end
		if a.effect and a.demand == "bad" then return { text = T("Quasi nessuno la chiede in chat", "Hardly anyone asks for it in chat"), color = ORANGE, kind = "recipe" } end
		if a.usual then return { text = T("Rende solo al prezzo di oggi", "It pays only at today's price"), color = ORANGE, kind = "recipe" } end
		if a.level == "slow" then return { text = T("Rende poco: il prodotto si vende piano", "Pays little: the product sells slowly"), color = ORANGE, kind = "recipe" } end
	end
	if need then
		local text, context = neededText(need)
		return { text = text, context = context, color = GOLD, kind = "recipe" }
	end

	-- A piece of gear against the one worn.
	local gain = o.gain
	if gain == nil and link and ns.Fit then gain = ns.Fit(link) end
	if gain then
		if math.abs(gain) < 0.5 then return { text = T("Per te: come quello che indossi", "For you: same as what you wear"), color = GREY, kind = "gear", gain = gain } end
		local n = math.floor(math.abs(gain) + 0.5)
		return { text = T("Per te", "For you"), color = gain > 0 and GREEN or RED, kind = "gear", gain = gain,
			figureText = string.format(T("%s%d punti", "%s%d points"), gain > 0 and "+" or "-", n), figureColor = gain > 0 and GREEN or RED }
	end

	-- A reagent the plan still needs.
	for _, k in ipairs(planned) do
		for _, r in ipairs(type(k.sch.r) == "table" and k.sch.r or {}) do
			if r[1] == itemID then
				return { text = T("Tienilo", "Keep it"), context = string.format(T("Serve per %s", "It goes into %s"), k.name), color = GREY, kind = "keep" }
			end
		end
	end
	return nil
end

-- A trade between houses in the tooltip's head: «Compra fino a 3, max 75s»,
-- what the app says it earns, and where to sell it («Rivendi a 1g alla
-- casa d'aste Blackwater (neutrale)»).
function N.CarryVerdict(l, need)
	local Q = ns.Queue
	local to = Q and Q.HouseName and l.to and Q.HouseName(l.to) or nil
	return { text = string.format(T("Compra fino a %d, max %s", "Buy up to %d, max %s"), need, coins(l.max)), color = GREEN, kind = "buy",
		figure = positive(tonumber(l.profit)) and tonumber(l.profit) or nil, fig = "gain",
		context = to and string.format(T("Rivendi a %s alla casa d'aste %s", "Sell it again at %s at the %s auction house"), coins(l.sell), to) or string.format(T("Rivendi a %s all'altra casa d'aste", "Sell it again at %s at the other auction house"), coins(l.sell)) }
end

-- A merchant's price in the tooltip's head: «Vendilo al mercante» (several
-- in the bags: «Vendine 5 al mercante») and what it pays for them.
function N.MerchantVerdict(unit, held)
	held = math.max(1, math.floor(tonumber(held) or 1))
	local text = held > 1 and string.format(T("Vendine %d al mercante", "Sell %d to a merchant"), held) or T("Vendilo al mercante", "Sell it to a merchant")
	return { text = text, color = GREEN, kind = "vendor", figure = (tonumber(unit) or 0) * held, fig = "net" }
end
ns.Verdict = N.Verdict
