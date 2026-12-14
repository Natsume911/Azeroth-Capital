-- Azeroth Capital — inside the game's own windows. No window of the
-- addon's own is needed for the day's work:
--   * an item's tooltip starts with what to do with it, in plain words
--     with the number (N.Verdict, shown by Market.lua);
--   * the profession window shows each recipe's profit, marks the plan's
--     recipes and the path's next one, and writes the plan's quantity in
--     its own box (NativeCraft.lua);
--   * the auction house gets the shopping list as chips over its search,
--     the quantity and price ceiling when buying, the right price written
--     when selling, a gold corner on what to sell and a red label on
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
	hooksecurefunc(obj, method, function(...) ns.Safe(fn, ...) end)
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
	local did = A and A.Next and A.Next()
	if did then return did end
	return K and K.Next and K.Next() or nil
end

N.Define("tooltip", { "Tooltip: cosa fare con l'oggetto", "Tooltip: what to do with the item" }, { "si aggancia al caricamento", "attaches when the addon loads" })

-- Shift shows more in a tooltip: an item tooltip already on screen is drawn
-- again when it is pressed or let go (where the client can).
ns.On("MODIFIER_STATE_CHANGED", function(_, key)
	if key ~= "LSHIFT" and key ~= "RSHIFT" then return end
	local tt = GameTooltip
	if type(tt) == "table" and tt.IsShown and tt:IsShown() and type(tt.RefreshData) == "function" then pcall(tt.RefreshData, tt) end
end)

-- ------------------------------------------------------------ the verdict

local GOLD = { 0.85, 0.72, 0.4 }
local GREEN = { 0.4, 0.86, 0.5 }
local ORANGE = { 1, 0.76, 0.3 }
local RED = { 1, 0.36, 0.33 }
local GREY = { 0.62, 0.62, 0.62 }
N.COLORS = { gold = GOLD, green = GREEN, orange = ORANGE, red = RED, grey = GREY }

local function positive(v)
	return type(v) == "number" and v == v and v > 0 and v < 1e15
end

local function coins(c) return ns.Coins(c) end

local function bags(itemID)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, false)) or 0
end

-- How fast a lot sells, in words: the app's measure for the item, else the
-- guard's estimate from the sales a day (nil when unknown).
function N.Speed(itemID, qty, price)
	local d = ns.AppData()
	local line = d and type(d.sell) == "table" and d.sell[itemID]
	local s = type(line) == "table" and line.s
	local hours
	if s == "within_day" then hours = 12 elseif s == "two_or_three" then hours = 48 elseif s == "slow" then hours = 100 end
	if not hours and ns.Guard and ns.Guard.Duration and positive(price) then
		local a = ns.Guard.Duration(itemID, qty or 1, price)
		hours = a and tonumber(a.hours)
	end
	if not hours then return nil end
	if hours <= 24 then return T("si vende in giornata", "sells within the day") end
	if hours <= 72 then return T("si vende in 2-3 giorni", "sells in 2-3 days") end
	return T("si vende piano", "sells slowly")
end

local function sellAt(itemID, price, qty)
	local speed = N.Speed(itemID, qty, price)
	return string.format(T("Vendi a %s", "Sell at %s"), coins(price)) .. (speed and (" (" .. speed .. ")") or "")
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
-- ("path"). Read from the path (Leveling.lua) as it stands now; the
-- addon's own lists of things to sell leave these out.
function N.Needed()
	local out = {}
	local L, c = ns.Leveling, ns.Char and ns.Char()
	if not (L and L.Current and type(c) == "table" and type(c.professions) == "table") then return out end
	for _, p in ipairs(c.professions) do
		local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name)
		local ok, path, rows = pcall(L.Current, slug)
		if ok and path and type(rows) == "table" then
			for _, r in ipairs(rows) do
				if r.kind == "c" then
					local share = tonumber(r.share) or 1
					for _, m in ipairs(type(r.step.m) == "table" and r.step.m or {}) do
						local id, n = tonumber(m[1]), math.ceil((tonumber(m[2]) or 0) * share - 1e-9)
						if id and n > 0 then
							local e = out[id]
							if not e then
								e = { kind = "path", prof = p.name, n = 0 }
								out[id] = e
							end
							if e.kind == "path" then e.n = e.n + n end
						end
					end
					local l = r.learn
					if l and l.item and not (out[l.item] and out[l.item].kind == "learn") then
						out[l.item] = { kind = "learn", prof = p.name, from = tonumber(r.step.a) or tonumber(r.from) or 0 }
					end
				elseif r.kind == "t" and tonumber(r.tool) and not out[r.tool] then
					out[r.tool] = { kind = "path", prof = p.name, n = 1 }
				end
			end
		end
	end
	return out
end

-- What the character's professions need of one item: the path's (above),
-- else an item that teaches a recipe of one of its professions it does not
-- know yet ({ kind = "recipe", prof }). nil when nothing. `needed`:
-- N.Needed() when already worked out.
function N.Needs(itemID, needed)
	if not itemID then return nil end
	local e = (needed or N.Needed())[itemID]
	if e then return e end
	local R = ns.RecipeItems
	local prof = R and R.ForMe and R.ForMe(itemID)
	if prof then return { kind = "recipe", prof = prof } end
	return nil
end

-- The verdict for an item the professions need (`held`: units of it in
-- the bags and the bank; none held, a material is not "kept").
local function neededText(need, held)
	if need.kind == "path" and held == 0 then
		return string.format(T("Serve per salire di %s (%d)", "Your %s path uses it (%d)"), tostring(need.prof), need.n or 0)
	end
	if need.kind == "learn" then
		return string.format(T("Imparala: il percorso di %s la usa da %d", "Learn it: your %s path uses it from %d"), tostring(need.prof), need.from or 0)
	elseif need.kind == "recipe" then
		return string.format(T("Imparala: è una ricetta di %s che non conosci", "Learn it: a %s recipe you do not know yet"), tostring(need.prof))
	end
	return string.format(T("Tienilo: serve per salire di %s (%d)", "Keep it: your %s path uses it (%d)"), tostring(need.prof), need.n or 0)
end
N.NeededText = neededText

-- What the planned crafts left make and use, for the verdict.
local function plannedCrafts(lists)
	local C = ns.CraftQueue
	local out = {}
	for _, line in ipairs(lists.crafts or {}) do
		local sch = ns.db and ns.db.schematics and ns.db.schematics[line.spell]
		local n = tonumber(line.n) or 0
		local left = n - (C and C.Done and C.Done(line.spell) or 0)
		if sch and left > 0 then
			out[#out + 1] = { spell = line.spell, sch = sch, left = left, n = n, sells = line.sells, name = ns.Plain(line.name or sch.name or ""),
				profit = (tonumber(line.profit) and n > 0) and math.floor(line.profit * left / n + 0.5) or nil, outlet = line.outlet, by = line.by }
		end
	end
	return out
end

-- What to do with an item, in one line of plain words with the number:
-- { text, color, kind } (a planned craft also `sub`, how long its batch
-- takes to sell, and `subColor`; a sale also `price`, the unit price it
-- says, and from the plan's posts `floor`, the least to take), or nil when
-- there is nothing to say. In
-- order:
-- buy it (the plan's complete sets, saying which craft it is for and what
-- else the set needs; a bargain; a trade between houses), a reagent of
-- the plan you hold or one to wait for (its set cannot be completed),
-- craft it (the plan, the stock for the reset), sell it (the plan, today's
-- lot, your bags), the app's word on your stock, a merchant paying more, a
-- recipe worth learning, a piece of gear for you, a reagent to keep.
-- `o`: { min = lowest price, gain = gear points, de = the disenchant
-- advice (false: none) } when already known.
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

-- «Compra fino a 3, max 75s (occasione)», or for gear to disenchant
-- «(da disincantare)».
function N.DealText(need, max, de)
	if de then return string.format(T("Compra fino a %d, max %s (da disincantare)", "Buy up to %d, max %s (to disenchant)"), need, coins(max)) end
	return string.format(T("Compra fino a %d, max %s (occasione)", "Buy up to %d, max %s (a bargain)"), need, coins(max))
end

-- What the verdict reads of the plan is the same for every item and
-- changes only with what moves the stamp: worked out once per stamp
-- (ns.Memo) rather than at each tooltip, and only read here.
local function kept(key, fn)
	if ns.Memo then return ns.Memo(key, fn) end
	return fn()
end
local function readHouse() return (ns.Queue.HouseMatches()) end
local function readCrafts() return plannedCrafts(ns.Lists()) end
local function readDeals() return ns.Queue.Deals() end
local function readHeld() return ns.Disenchant.Held() end

function N.Verdict(itemID, link, o)
	if not itemID then return nil end
	o = o or {}
	-- What you wear: nothing to sell or disenchant.
	if o.state == "equipped" then return { text = T("Lo indossi", "You wear it"), color = GREY, kind = "worn" } end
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
	if entry and entry.kind == "deal" then
		return { text = N.DealText(entry.need, entry.max, entry.de), color = GOLD, kind = "buy" }
	elseif entry and entry.kind == "carry" then
		return { text = string.format(T("Compra fino a %d, max %s, rivendi a %s", "Buy up to %d, max %s, sell at %s"), entry.need, coins(entry.max), coins(entry.sell)), color = GOLD, kind = "buy" }
	elseif entry then
		return { text = ns.Sets.BuyText(entry), color = GOLD, kind = "buy", line = entry }
	end
	local line = sets and ns.Sets.LineFor(sets, itemID)
	if line and line.vendor and line.need > 0 then
		return { text = ns.Sets.BuyText(line), color = GOLD, kind = "buy", line = line }
	end
	-- Elsewhere than at the house the list is for: the app's bargains and
	-- the trades from another house, each within the gold the sets leave.
	local left = sets and sets.left
	local function within(need, max)
		if left == nil then return need end
		return math.min(need, math.floor(math.max(0, left) / math.max(1, max)))
	end
	local deals = Q and Q.Deals and kept("native:deals", readDeals) or {}
	for _, l in ipairs(Q and Q.HouseMatches and kept("native:house", readHouse) and {} or deals) do
		if l.i == itemID and positive(l.n) and positive(l.max) then
			local need = within(l.n - (bought[itemID] or 0), l.max)
			if need > 0 then
				return { text = N.DealText(need, l.max, l.de), color = GOLD, kind = "buy" }
			end
		end
	end
	local here = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "neutral" or ((UnitFactionGroup and UnitFactionGroup("player")) or ""):lower()
	for _, l in ipairs(type(lists.carry) == "table" and lists.carry or {}) do
		if l.i == itemID and l.at ~= here and positive(l.max) and positive(l.sell) and positive(l.n) then
			local need = within(l.n - (bought[itemID] or 0), l.max)
			if need > 0 then
				return { text = string.format(T("Compra fino a %d, max %s, rivendi a %s", "Buy up to %d, max %s, sell at %s"), need, coins(l.max), coins(l.sell)), color = GOLD, kind = "buy" }
			end
		end
	end

	-- A reagent of the plan: what the units held are for and what the set
	-- still lacks, or why not to buy it now.
	local reagent, how = nil, nil
	if sets then reagent, how = ns.Sets.ReagentText(sets, itemID) end
	if reagent then return { text = reagent, color = how == "wait" and ORANGE or GREY, kind = how == "wait" and "wait" or "keep" } end

	-- Craft.
	local planned = kept("native:crafts", readCrafts)
	for _, k in ipairs(planned) do
		if k.sch.out == itemID then
			-- Under it, how long the batch takes to sell behind the units on sale.
			local sub, slow = N.SellsText(k.sells, k.left, k.n)
			local outlet = ns.CraftQueue and ns.CraftQueue.OutletText and ns.CraftQueue.OutletText(k) or ""
			return { text = string.format(T("Crea %d", "Craft %d"), k.left) .. outlet .. (k.profit and (" · " .. ns.Signed(k.profit)) or ""), color = GOLD, kind = "craft", sub = sub, subColor = slow and ORANGE or GREY }
		end
	end
	local reset = d and type(d.reset) == "table" and type(d.reset.lines) == "table" and d.reset.lines or {}
	for _, l in ipairs(reset) do
		local spell = tonumber(l.spell)
		if l.i == itemID and spell and spell > 0 then
			local left = (tonumber(l.n) or 0) - (ns.CraftQueue and ns.CraftQueue.Done(spell) or 0)
			if left > 0 then return { text = string.format(T("Crea %d per il reset", "Craft %d for the reset"), left), color = GOLD, kind = "craft" } end
		end
	end

	-- Sell. Not what was bought to disenchant: its word is the disenchant
	-- line's (Disenchant.lua).
	local toDisenchant = (ns.Disenchant and ns.Disenchant.Held and kept("native:held", readHeld) or {})[itemID] ~= nil
	local noSale = bound or toDisenchant
	for _, l in ipairs(noSale and {} or lists.posts or {}) do
		if l.i == itemID and positive(l.normal) then
			return { text = sellAt(itemID, l.normal, math.max(1, math.min(tonumber(l.n) or 1, math.max(1, bags(itemID))))), color = GREEN, kind = "sell", price = l.normal, floor = positive(tonumber(l.min)) and tonumber(l.min) or nil }
		end
	end
	for _, l in ipairs(noSale and {} or reset) do
		if l.i == itemID and (tonumber(l.lots) or 0) > 0 and bags(itemID) > 0 and G then
			local c = ns.Char and ns.Char()
			local posted = c and type(c.resetLots) == "table" and c.resetLots[itemID]
			local ask = posted ~= math.floor(ns.Now() / 86400) and G.Ask(itemID)
			if ask then return { text = string.format(T("Vendi un lotto oggi a %s (reset)", "Sell one lot today at %s (reset)"), coins(ask)), color = GREEN, kind = "sell", price = ask } end
		end
	end

	-- The app's word on the stock.
	local stock = d and type(d.terminal) == "table" and d.terminal.stock or {}
	for _, l in ipairs(type(stock) == "table" and stock or {}) do
		if l.i == itemID then
			local text = type(l.text) == "string" and l.text ~= "" and ns.Plain(l.text) or nil
			if l.action == "keep" then
				return { text = T("Tienilo", "Keep it") .. (text and (": " .. text) or ""), color = GREY, kind = "keep" }
			elseif l.action == "vendor" and G and G.VendorPrice(itemID) then
				return { text = string.format(T("Al mercante: %s", "To a merchant: %s"), coins(G.VendorPrice(itemID))), color = ORANGE, kind = "vendor" }
			elseif l.action == "sell" and not noSale and positive(tonumber(l.value)) and positive(tonumber(l.n)) then
				return { text = sellAt(itemID, math.floor(l.value / l.n), l.n), color = GREEN, kind = "sell", price = math.floor(l.value / l.n) }
			elseif l.action == "craft" then
				-- «Usalo: crea 5× … con …»: the material goes into a craft.
				local how = text and text:gsub("%.$", "")
				how = how and (how:sub(1, 1):lower() .. how:sub(2))
				return { text = T("Usalo", "Use it") .. (how and (": " .. how) or ""), color = GOLD, kind = "craft" }
			end
		end
	end

	-- What your professions still need: a material of the path to 300, the
	-- recipe it learns, a recipe of yours not known yet. Never to sell.
	local need = N.Needs(itemID, kept("native:needed", N.Needed))
	if need and need.kind ~= "recipe" then
		local held = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true)) or 0
		return { text = neededText(need, held), color = need.kind == "learn" and GOLD or GREY, kind = need.kind == "learn" and "recipe" or "keep" }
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

	-- Without the app: what the bags hold that pays more at auction.
	local min = o.min or (ns.GetPrice(itemID))
	local cut = G and G.Cut() or 0.05
	local vendor = G and G.VendorPrice(itemID)
	if not keep and not noSale and not d and G and bags(itemID) > 0 and (not link or ns.VariantFromLink(link) == "") then
		local ask = G.Ask(itemID)
		if ask and not (vendor and vendor >= math.floor(ask * (1 - cut))) then
			return { text = sellAt(itemID, ask, bags(itemID)), color = GREEN, kind = "sell", price = ask }
		end
	end

	-- A merchant pays at once what the auction house would net at best.
	if not keep and vendor and (bound or (min and vendor >= math.floor(min * (1 - cut)))) then
		return { text = string.format(T("Al mercante: %s", "To a merchant: %s"), coins(vendor)), color = ORANGE, kind = "vendor" }
	end

	-- An item that teaches a recipe.
	local R = ns.RecipeItems
	local a = R and R.Entry and R.Entry(itemID) and R.Advice(itemID)
	if a then
		if a.known then return { text = T("La conosci già", "You already know it"), color = GREY, kind = "recipe" } end
		if a.level == "good" and a.crafts then
			return { text = string.format(T("Comprala: si ripaga in %d creazioni", "Buy it: it pays for itself in %d crafts"), a.crafts), color = GREEN, kind = "recipe" }
		end
		if a.profit and a.profit <= 0 then
			return { text = string.format(T("Non rende: %s a creazione", "Does not pay: %s a craft"), ns.Signed(a.profit)), color = RED, kind = "recipe" }
		end
		if a.level == "slow" then return { text = T("Rende poco: il prodotto si vende piano", "Pays little: the product sells slowly"), color = ORANGE, kind = "recipe" } end
	end
	if need then return { text = neededText(need), color = GOLD, kind = "recipe" } end

	-- A piece of gear against the one worn.
	local gain = o.gain
	if gain == nil and link and ns.Fit then gain = ns.Fit(link) end
	if gain then
		if math.abs(gain) < 0.5 then return { text = T("Per te: come quello che indossi", "For you: same as what you wear"), color = GREY, kind = "gear" } end
		local n = math.floor(math.abs(gain) + 0.5)
		return { text = string.format(T("Per te: %s%d punti", "For you: %s%d points"), gain > 0 and "+" or "-", n), color = gain > 0 and GREEN or RED, kind = "gear" }
	end

	-- A reagent the plan still needs.
	for _, k in ipairs(planned) do
		for _, r in ipairs(type(k.sch.r) == "table" and k.sch.r or {}) do
			if r[1] == itemID then
				return { text = string.format(T("Tienilo: serve per %s", "Keep it: it goes into %s"), k.name), color = GREY, kind = "keep" }
			end
		end
	end
	return nil
end
ns.Verdict = N.Verdict
