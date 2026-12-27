-- Azeroth Capital — the character's sheet: what it can make and what that
-- is worth, as one plain text to copy (/ac export, and the button of the
-- terminal's Professions).
--
-- Professions with their skill; every recipe known, with one craft's
-- materials, price, net, profit, return and the units sold a day, what the
-- figures doubt, and how many crafts today's market takes; enchants with
-- their materials, the player's fee and how often they were asked for in
-- chat; the cooldowns; the auctions on sale; a month of sales; what the
-- character holds. The figures are the ones the profession window shows
-- (Crafting.lua C.Value), not worked out again here.
--
-- The text is the same in every language (only the game's own names are the
-- client's): its headings and fields never move, so a spreadsheet, a script
-- or a friend reads it alike. One line a row, fields split by ";".
--
-- Nothing in it says who the player is: no character's name, no realm, no
-- buyer. Nothing leaves the game: it is a text in a box, the player copies it.

local _, ns = ...
local X = {}
ns.Export = X

-- The layout's number, in the first line: a new one when a field moves.
X.FORMAT = 1
-- The rows of goods held and of items sold it lists, the most gold first.
X.STOCK, X.SALES = 150, 80
X.DAYS = 30
-- How many times the sheet is written again while the client loads names.
X.AGAIN, X.WAIT = 3, 1.5

local floor, format = math.floor, string.format
local function num(v) return tonumber(v) or 0 end
local function tab(t, key)
	local v = type(t) == "table" and t[key]
	return type(v) == "table" and v or {}
end

-- ------------------------------------------------------------- the fields

-- A name as a field: no colour or link, no separator, one line.
local function field(s)
	return (tostring(s == nil and "" or s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|", ""):gsub("%c", " "):gsub(";", ","))
end

-- Copper in full, the same letters in every language: "12g 30s 5c".
local function coins(v)
	v = tonumber(v)
	if not v or v ~= v or math.abs(v) >= 1e15 then return "?" end
	local c = floor(math.abs(v) + 0.5)
	local out = {}
	if c >= 10000 then out[1] = floor(c / 10000) .. "g" end
	if floor(c / 100) % 100 > 0 then out[#out + 1] = floor(c / 100) % 100 .. "s" end
	if c % 100 > 0 or #out == 0 then out[#out + 1] = c % 100 .. "c" end
	return (v < 0 and c > 0 and "-" or "") .. table.concat(out, " ")
end
X.Coins = coins

local function signed(v)
	v = tonumber(v)
	return v and (v > 0 and "+" or "") .. coins(v) or "?"
end

local function aDay(v)
	v = tonumber(v)
	if not v or v ~= v then return "?" end
	return v < 10 and (format("%.1f", v):gsub("%.0$", "")) or tostring(floor(v + 0.5))
end

local function span(seconds)
	local m = math.max(0, floor(num(seconds) / 60))
	if m < 60 then return m .. "m" end
	if m < 48 * 60 then return floor(m / 60) .. "h" .. (m % 60 > 0 and " " .. m % 60 .. "m" or "") end
	return floor(m / 1440) .. "d" .. (floor(m / 60) % 24 > 0 and " " .. floor(m / 60) % 24 .. "h" or "")
end

-- An item's name; one the client has not loaded yet is asked for, and
-- counted (`waits`): the sheet is written again when it comes.
local waits = 0
local function itemName(id, fallback)
	local name = ns.Items and ns.Items.Name(id) or nil
	if name then return field(name) end
	waits = waits + 1
	return field(fallback or "#" .. tostring(id))
end

local function row(...)
	local out = {}
	for i = 1, select("#", ...) do out[i] = tostring((select(i, ...))) end
	return table.concat(out, "; ")
end

-- ----------------------------------------------------------- the recipes

local function recipeName(spell, rec)
	if type(rec) == "table" and type(rec.name) == "string" and rec.name ~= "" then return field(rec.name) end
	for _, get in ipairs({ C_Spell and C_Spell.GetSpellName or false, GetSpellInfo or false }) do
		local ok, name = pcall(function() return get and (get(spell)) end)
		if ok and type(name) == "string" and name ~= "" then return field(name) end
	end
	return "#" .. tostring(spell)
end

-- The character's recipes by profession: { [slug or ""] = { items = {
-- { spell, rec } }, effects = { … }, bare = { … } } } (bare: known, but its
-- materials were never read), and how many there are.
function X.Recipes(c)
	local L = ns.Leveling
	local made, effects = tab(ns.db, "schematics"), tab(ns.db, "effects")
	local by, n = {}, 0
	for spell, known in pairs(tab(c, "recipes")) do
		if known and tonumber(spell) then
			local rec = made[spell] or effects[spell]
			local slug = type(rec) == "table" and ns.ProfessionSlug and ns.ProfessionSlug(rec.prof) or L and L.RecipeProfession and L.RecipeProfession(spell) or ""
			local g = by[slug]
			if not g then
				g = { items = {}, effects = {}, bare = {} }
				by[slug] = g
			end
			local list = type(made[spell]) == "table" and g.items or type(effects[spell]) == "table" and g.effects or g.bare
			list[#list + 1] = { spell = spell, rec = rec }
			n = n + 1
		end
	end
	return by, n
end

-- «2 Peacebloom (95c), 1 Crystal Vial (20c at a merchant)»
local function materials(list)
	local out = {}
	for _, x in ipairs(list) do
		out[#out + 1] = format("%d %s (%s%s%s)", num(x.n), itemName(x.i), coins(x.unit), x.vendor and " at a merchant" or "", x.convert and ", by way of the other essence" or "")
	end
	return table.concat(out, ", ")
end

-- What a recipe's figures need said: where it goes when not to the
-- auction house, a price that does not hold, what is missing.
local function notes(v, doubt, usually, running)
	local out = {}
	local function say(...) out[#out + 1] = format(...) end
	if running then say("on cooldown") end
	if #v.missing > 0 then say("no price for: %s", field(table.concat(v.missing, ", "))) end
	if v.outlet == "merchant" then say("a merchant pays more than the auction house") end
	if v.outlet == "disenchant" then say("worth more disenchanted") end
	if v.outlet == "none" then say("nobody buys it at this house") end
	if v.onlyToday then say("pays only at today's price, it usually sells at %s", coins(v.usual))
	elseif v.usual then say("counted at its usual price, %s", coins(v.usual)) end
	if doubt == "dear" then say("price to check, it usually sold at %s", coins(usually))
	elseif doubt then say("price to check, nobody is known to have bought it") end
	if v.sellReagents then say("its materials sell for more as they are") end
	if ns.PriceSource and ns.PriceSource(v.out) == "pack" then say("a usual price, not today's") end
	if ns.Never and ns.Never.InRecipe(tab(ns.db, "schematics")[v.spell]) then say("on your never list") end
	return #out > 0 and table.concat(out, ", ") or "-"
end

-- The most crafts of a recipe "Make today" says: the list of Today stops at
-- ten, a batch to do now; here a quarter of the day's sales when that is
-- more (the share of a market the app plans on), never over X.CROWD.
X.SHARE, X.CROWD = 0.25, 200
function X.Most(v)
	local quarter = floor(num(v.sold) * X.SHARE / math.max(1, num(v.yield)))
	return math.min(X.CROWD, math.max(ns.Home and ns.Home.CRAFT_MOST or 10, quarter))
end

-- One profession's recipes that make an item, each as its fields: first
-- those that pay, the most a craft first; then those whose price is to be
-- checked; those that lose; those with no price.
local function itemRows(list)
	local C, H = ns.CraftQueue, ns.Home
	local mine = H and H.Made and H.Made() or nil
	local values = C and C.Valued and C.Valued(list) or {}
	local rows = {}
	for _, e in ipairs(list) do
		local v = values[e.spell]
		if v then
			local doubt, usually, make, slow, running
			if H and H.Cooldown then slow, running = H.Cooldown(e.spell) end
			if v.profit and v.outlet == "auction" and H and H.Doubt then doubt, usually = H.Doubt(v.out, v.profit, num(v.cost), v.usual or v.ask, v.sold) end
			local pays = v.profit and v.profit > 0 and not v.onlyToday and not doubt
			if pays and v.outlet == "merchant" and not slow then make = "any"
			elseif pays and H and H.CraftCount then make = H.CraftCount(v, mine, X.Most(v)) end
			local merchant = not v.ask and v.merchant and v.yield and v.yield > 0 and v.merchant / v.yield or nil
			rows[#rows + 1] = {
				rank = not v.profit and 3 or pays and 0 or v.profit > 0 and 1 or 2, profit = v.profit or 0, name = recipeName(e.spell, e.rec),
				made = format("%s %s", aDay(v.yield), itemName(v.out, e.rec.name)),
				cost = coins(v.cost), price = coins(v.ask or merchant), net = coins(v.revenue), gain = signed(v.profit),
				roi = v.margin and format("%+d%%", floor(v.margin * 100 + 0.5)) or "?",
				sold = aDay(v.sold), make = v.profit and tostring(make or 0) or "?", ready = tostring(num(v.craftable)),
				note = notes(v, doubt, usually, running), mats = materials(v.reagents or {}), out = v.out,
			}
		else
			rows[#rows + 1] = { rank = 4, profit = 0, name = recipeName(e.spell, e.rec), bare = true }
		end
	end
	table.sort(rows, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.profit ~= b.profit then return a.profit > b.profit end
		return a.name < b.name
	end)
	return rows
end

-- What makes no item (an enchant): its materials, the player's own fee,
-- how often it was asked for in chat in the last week listened to.
local function effectRows(list, memo)
	local S = ns.Services
	local rows = {}
	for _, e in ipairs(list) do
		local m = S and S.Materials and S.Materials(e.spell, memo, e.rec.r) or nil
		local fee = S and S.Fee and S.Fee(e.spell) or nil
		local asked = S and S.AskedFor and S.AskedFor(e.spell) or nil
		rows[#rows + 1] = {
			name = recipeName(e.spell, e.rec), cost = m and m.cost, fee = fee, asked = asked and asked.l > 0 and asked.n or nil,
			mats = m and materials(m.parts) or "?", all = m and m.all,
		}
	end
	table.sort(rows, function(a, b)
		if num(a.asked) ~= num(b.asked) then return num(a.asked) > num(b.asked) end
		return a.name < b.name
	end)
	return rows
end

local function writeRecipes(put, label, g, memo)
	put("")
	put("--- KNOWN RECIPES: %s (%d) ---", ns.Upper(label), #g.items + #g.effects + #g.bare)
	if #g.items > 0 then
		put(row("Recipe", "Makes", "Materials cost", "Sells at each", "Net a craft", "Profit a craft", "ROI", "Sold a day", "Make today", "Ready in bags", "Notes", "Materials"))
		for _, r in ipairs(itemRows(g.items)) do
			if r.bare then put(row(r.name, "?", "?", "?", "?", "?", "?", "?", "?", "?", "materials not read", "?"))
			else put(row(r.name, r.made, r.cost, r.price, r.net, r.gain, r.roi, r.sold, r.make, r.ready, r.note, r.mats)) end
		end
	end
	if #g.effects > 0 then
		if #g.items > 0 then put("") end
		put(row("Enchant", "Materials cost", "Your fee", "Asked for in 7 days", "Materials held", "Materials"))
		for _, r in ipairs(effectRows(g.effects, memo)) do
			put(row(r.name, coins(r.cost), r.fee and coins(r.fee) or "-", r.asked and tostring(r.asked) or "?", r.all and "yes" or "no", r.mats))
		end
	end
	if #g.bare > 0 then
		local names = {}
		for k, e in ipairs(g.bare) do names[k] = recipeName(e.spell, e.rec) end
		table.sort(names)
		put("Known, materials not read: " .. table.concat(names, ", "))
	end
end

-- ----------------------------------------------------------- the cooldowns

-- { { name, left (seconds, 0: ready), every (its length, when known) } },
-- those ready first.
function X.Cooldowns(c)
	local H, now = ns.Home, ns.Now()
	local out = {}
	local lengths = tab(ns.db, "cdlen")
	for spell, known in pairs(tab(c, "recipes")) do
		local at = tonumber(tab(c, "cooldowns")[spell])
		if known and (at or H and H.Cooldown and H.Cooldown(spell)) then
			out[#out + 1] = { name = recipeName(spell, tab(ns.db, "schematics")[spell] or tab(ns.db, "effects")[spell]), left = math.max(0, (at or 0) - now), every = tonumber(lengths[spell]) }
		end
	end
	table.sort(out, function(a, b)
		if a.left ~= b.left then return a.left < b.left end
		return a.name < b.name
	end)
	return out
end

-- ------------------------------------------------- the auctions, the sales

local ENDS = { s = "sold", c = "cancelled", e = "expired" }

-- The auctions of the character as the auction house last listed them,
-- each with what the record knows since: { item, n, price, status, left,
-- house }.
function X.Auctions(c)
	local out, now = {}, ns.Now()
	local seen = num(tab(c, "seen").auctions)
	local ended = {}
	for _, e in ipairs(type(c.ends) == "table" and ns.Auctions and ns.Auctions.Ends(c) or {}) do
		if e.id ~= 0 then ended[e.id] = ENDS[e.outcome] end
	end
	for _, a in ipairs(tab(c, "auctions")) do
		if type(a) == "table" and tonumber(a.i) then
			local left = tonumber(a.t) and a.t - (now - seen) or nil
			local status = a.s == 1 and "sold" or ended[a.a or 0] or (left and left <= 0 and "ended") or "on sale"
			out[#out + 1] = { item = a.i, n = num(a.n), price = tonumber(a.p), status = status, left = status == "on sale" and left or nil, house = a.h == "neutral" and "Blackwater" or "faction" }
		end
	end
	table.sort(out, function(a, b)
		if (a.status == "on sale") ~= (b.status == "on sale") then return a.status == "on sale" end
		local x, y = num(a.price) * a.n, num(b.price) * b.n
		if x ~= y then return x > y end
		return a.item < b.item
	end)
	return out, seen
end

-- What the character sold at auction in the last X.DAYS days, by item, the
-- most gold first: { name, times, n, gold (after the cut), last, back
-- (auctions that expired) }, then the letters and the gold in all.
function X.Sales(c)
	local from = ns.Now() - X.DAYS * 86400
	local by, out, times, gold = {}, {}, 0, 0
	for _, e in ipairs(tab(c, "invoices")) do
		local at = type(e) == "table" and e.kind == "sale" and tonumber(e.at) or nil
		if at and at >= from and num(e.n) > 0 and num(e.amount) > 0 then
			local key = tonumber(e.itemId) or tostring(e.item)
			local r = by[key]
			if not r then
				r = { id = tonumber(e.itemId), name = e.item, times = 0, n = 0, gold = 0, last = 0, back = 0 }
				by[key], out[#out + 1] = r, r
			end
			r.times, r.n, r.gold, r.last = r.times + 1, r.n + num(e.n), r.gold + num(e.amount), math.max(r.last, at)
			times, gold = times + 1, gold + num(e.amount)
		end
	end
	for _, e in ipairs(type(c.ends) == "table" and ns.Auctions and ns.Auctions.Ends(c) or {}) do
		if e.outcome == "e" and e.at >= from and by[e.item or 0] then by[e.item].back = by[e.item].back + 1 end
	end
	table.sort(out, function(a, b)
		if a.gold ~= b.gold then return a.gold > b.gold end
		return tostring(a.name) < tostring(b.name)
	end)
	return out, times, gold
end

-- -------------------------------------------------------------- the goods

-- What the character holds that has a price at the auction house, not
-- bound: { item, bags, bank, mail, each, worth }, the most gold first.
function X.Stock(c)
	local by, out = {}, {}
	for _, place in ipairs({ "bags", "bank", "mail" }) do
		for _, h in ipairs(tab(c, place)) do
			local id = type(h) == "table" and not h.b and tonumber(h.i) or nil
			if id then
				local r = by[id]
				if not r then
					local low, usual = ns.GetPrice(id)
					r = { item = id, bags = 0, bank = 0, mail = 0, each = tonumber(low) and tonumber(usual) and math.min(low, usual) or tonumber(low) }
					by[id] = r
					if r.each then out[#out + 1] = r end
				end
				r[place] = r[place] + math.max(1, num(h.n))
			end
		end
	end
	for _, r in ipairs(out) do r.worth = r.each * (r.bags + r.bank + r.mail) end
	table.sort(out, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		return a.item < b.item
	end)
	return out
end

-- -------------------------------------------------------------- the sheet

local CLASS = { DEATHKNIGHT = "Death Knight", DEMONHUNTER = "Demon Hunter" }
local RACE = { NightElf = "Night Elf", BloodElf = "Blood Elf", Scourge = "Undead" }
local RULES = { normal = "Normal", pvp = "PvP", rp = "RP", ["rp-pvp"] = "RP-PvP", hardcore = "Hardcore" }
local HOUSE = { alliance = "Alliance", horde = "Horde", neutral = "Blackwater" }

local function clock(at)
	local ok, s = pcall(date or os and os.date, "%Y-%m-%d %H:%M", at)
	return ok and type(s) == "string" and s or "?"
end

-- Where the products' prices come from and how old they are.
local SOURCES = { scan = "your own scan", app = "the desktop app", auctionator = "Auctionator", pack = "the usual prices that come with the addon" }
local function priceLine(by)
	local n, old, order = {}, {}, {}
	local K = ns.NativeCraft
	for _, g in pairs(by) do
		for _, e in ipairs(g.items) do
			local source = ns.PriceSource and ns.PriceSource(e.rec.out) or nil
			if source then
				if not n[source] then order[#order + 1] = source end
				n[source] = (n[source] or 0) + 1
				local age = K and K.PriceAge and K.PriceAge(e.rec.out)
				if age and age > (old[source] or -1) then old[source] = age end
			end
		end
	end
	table.sort(order, function(a, b) if n[a] ~= n[b] then return n[a] > n[b] end return a < b end)
	local out = {}
	for k, s in ipairs(order) do out[k] = format("%s, %s old (%d recipes)", SOURCES[s] or s, old[s] and span(old[s]) or "?", n[s]) end
	return #out > 0 and table.concat(out, "; ") or "none yet: scan the auction house (/ac scan)"
end

-- The whole sheet. Second value: { recipes, unread = { the professions
-- whose recipes were never read }, waits = item names not loaded yet }.
function X.Text()
	local c = ns.Char()
	if not c then return nil end
	waits = 0
	local lines = {}
	local function put(text, ...) lines[#lines + 1] = select("#", ...) > 0 and format(text, ...) or text end
	local by, total = X.Recipes(c)
	local market = ns.Scan and ns.Scan.Market and ns.Scan.Market() or ""
	local region, rules, house = market:match("^([^/]+)/([^/]+)/([^/]+)$")
	put("AZEROTH CAPITAL %s - CHARACTER SHEET (format %d)", tostring(ns.version or "?"), X.FORMAT)
	put("Made: %s", clock(ns.Now()))
	put("Character: level %d %s %s", num(c.level), RACE[c.race or ""] or field(c.race or ""), CLASS[c.class or ""] or (field(c.class or ""):lower():gsub("^%l", string.upper)))
	put("Auction house: %s", region and format("%s %s, %s", region:upper(), RULES[rules] or rules, HOUSE[house] or house) or "?")
	put("Gold: %s", coins(GetMoney and GetMoney() or c.money))
	put("Prices: %s", priceLine(by))
	put("")
	put("How to read it: fields are split by \";\", \"?\" is not known.")
	put("Net a craft: what it brings after the auction house's cut and the deposits it should lose. Profit = net - materials.")
	put("Materials you hold count at what selling them would bring. Sold a day: units sold at this house, an estimate.")
	put("Make today: the crafts this market should take today at that price; more would wait or push the price down (\"any\": a merchant buys them all).")

	-- The professions, in the game's order, then what the recipes name.
	local order, seen, unread = {}, {}, {}
	local missing = ns.Native and ns.Native.UnreadProfessions and ns.Native.UnreadProfessions() or {}
	put("")
	put("--- PROFESSIONS ---")
	for _, p in ipairs(tab(c, "professions")) do
		if type(p) == "table" and p.name then
			local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name) or nil
			local label = field(p.name)
			local note = ""
			if slug and missing[slug] and not by[slug] then
				unread[#unread + 1] = label
				note = " - recipes not read yet: open its window once, then make the sheet again"
			end
			put("%s: %d/%d%s", label, num(p.rank), num(p.max), note)
			if slug and by[slug] and not seen[slug] then
				seen[slug], order[#order + 1] = true, { slug = slug, label = label }
			end
		end
	end
	if #tab(c, "professions") == 0 then put("None.") end
	local rest = {}
	for slug in pairs(by) do if not seen[slug] then rest[#rest + 1] = slug end end
	table.sort(rest)
	for _, slug in ipairs(rest) do order[#order + 1] = { slug = slug, label = slug == "" and "Other" or slug } end

	local memo = {}
	for _, o in ipairs(order) do writeRecipes(put, o.label, by[o.slug], memo) end
	if #order == 0 then
		put("")
		put("--- KNOWN RECIPES ---")
		put("None read yet: open each profession's window once.")
	end

	put("")
	put("--- PROFESSION COOLDOWNS ---")
	local cooldowns = X.Cooldowns(c)
	for _, d in ipairs(cooldowns) do
		put("%s: %s%s", d.name, d.left > 0 and "ready in " .. span(d.left) or "Ready", d.every and " (every " .. span(d.every) .. ")" or "")
	end
	if #cooldowns == 0 then put("None known.") end

	put("")
	put("--- AUCTIONS ---")
	local auctions, at = X.Auctions(c)
	if at == 0 then put("Not read yet: open the auction house once.")
	else
		put("Read %s ago.", span(ns.Now() - at))
		if #auctions == 0 then put("None.") else put(row("Item", "Units", "Price each", "Lowest now", "Status", "Time left", "House")) end
		for _, a in ipairs(auctions) do
			put(row(itemName(a.item), a.n, coins(a.price), coins((ns.GetPrice(a.item))), a.status, a.left and span(a.left) or "-", a.house))
		end
	end

	put("")
	put("--- SALES, LAST %d DAYS ---", X.DAYS)
	local sales, times, gold = X.Sales(c)
	if #sales == 0 then put("None read from the mailbox.")
	else
		put("%d sales, %s after the auction house's cut.", times, coins(gold))
		put(row("Item", "Units", "Sales", "Net", "Net each", "Expired", "Last sale"))
		for k = 1, math.min(#sales, X.SALES) do
			local r = sales[k]
			put(row(r.id and itemName(r.id, r.name) or field(r.name), r.n, r.times, coins(r.gold), coins(r.gold / r.n), r.back, span(ns.Now() - r.last) .. " ago"))
		end
		if #sales > X.SALES then put("(%d more items sold for less)", #sales - X.SALES) end
	end

	put("")
	put("--- GOODS HELD ---")
	local stock = X.Stock(c)
	if #stock == 0 then put("Nothing with a price.")
	else
		put(row("Item", "Bags", "Bank", "Mail", "Price each", "Worth"))
		for k = 1, math.min(#stock, X.STOCK) do
			local r = stock[k]
			put(row(itemName(r.item), r.bags, r.bank, r.mail, coins(r.each), coins(r.worth)))
		end
		if #stock > X.STOCK then put("(%d more, worth less)", #stock - X.STOCK) end
	end
	put("")
	put("--- END ---")
	return table.concat(lines, "\n"), { recipes = total, unread = unread, waits = waits }
end

-- The sheet in the copy box, all of it selected. The names the client had
-- not loaded come within a second or two: written again then, while the box
-- still shows it.
function X.Show(again)
	local I = ns.Items
	local text, info = X.Text()
	if not (text and I and I.Copy) then return false end
	local title = format(ns.T("Scheda del personaggio · ricette: %d", "Character sheet · recipes: %d"), info.recipes)
	again = num(again)
	-- Copied now it would have numbers in place of names: said under the box.
	local more = info.waits > 0 and again < X.AGAIN and C_Timer and C_Timer.After
	local hint = more and "|cffffd100" .. format(ns.T("Il gioco sta ancora caricando i nomi (%d): aspetta un momento prima di copiare.", "The game is still loading names (%d): wait a moment before you copy."), info.waits) .. "|r" or nil
	if not I.Copy(text, title, { hint = hint }) then return false end
	if again == 0 and #info.unread > 0 then
		ns.Print(format(ns.T("Mancano le ricette di %s: apri la sua finestra una volta, poi rifai la scheda.", "The recipes of %s are missing: open its window once, then make the sheet again."), table.concat(info.unread, ", ")))
	end
	if more then
		C_Timer.After(X.WAIT, function()
			local box = I.Box and I.Box()
			if box and box:IsShown() and box.text == text then ns.Safe(X.Show, again + 1) end
		end)
	end
	return true
end
