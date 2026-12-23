-- Azeroth Capital — the world catalogue, without the app: where an item is
-- sold or drops, what a kill is worth at this house's prices, where to farm
-- at the character's level.
--
-- The catalogue is a second addon, AzerothCapital_World (LoadOnDemand,
-- shipped in the same zip): what players' games recorded on Forever, from
-- the EG Link output data set of Efficient Games (CC BY 4.0), selected and
-- merged across the game's builds by scripts/build-world-pack.py. It loads
-- the first time something here needs it, out of combat, and never again
-- after a failure until the next /reload.
--
--   Item tooltip  with Shift: «Dove trovarlo», the cheapest merchant of the
--                 character's side and the best place it drops (its chance
--                 by the shared rule, or the counts when they are few).
--   Unit tooltip  a creature in the open world: «Vale circa 12s a
--                 uccisione (su 140 uccisioni)», at this house's prices,
--                 and «(tu: 12 uccisioni)» when the player has its own.
--   /ac farm      the best spots for the character's level in this zone
--                 and the nearby ones, with the way there (ns.Places), and
--                 the player's own pace on each with the gold an hour it
--                 makes («il tuo ritmo qui: 46 uccisioni l'ora, su 2
--                 sessioni: circa 6g 38s l'ora»), else «ritmo non
--                 misurato».
--   Resale.lua    the catalogue's merchants join the merchants seen,
--                 marked «dal catalogo».
--
-- The rules are the engine's (capital-core world.rs `drop_chance` and
-- `farm_value`, session.rs `gold_per_hour` and `loot_value`), checked on
-- the shared cases of fixtures/parity.lua (`world_chance`, `farm_value`,
-- `farm_hour`). No kill rate is ever guessed: gold an hour comes only from
-- the player's own pace, measured by Sessions.lua.

local _, ns = ...
local W = {}
ns.World = W
local N = ns.Native

W.ADDON = "AzerothCapital_World"
W.FORMAT = 1
-- The 90 % interval's z (world_chance).
W.Z = 1.645
-- Corpses looked at solo that the share with loot needs (world_chance).
W.MIN_LOOKED = 10
-- Loot windows a source needs before its tooltip says what a kill is worth.
W.MIN_TOOLTIP = 10
-- The creatures to farm: the character's level −5 … +2 (grey below, red
-- above); elites and rares are left out.
W.BELOW, W.ABOVE = 5, 2
W.TOP = 5
W.CREDIT = { "Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco",
	"World data: Efficient Games (CC BY 4.0), selected and merged across game builds" }

local function T(it, en) return ns.T(it, en) end
-- A text in the language asked ("it", "en"), else the addon's.
local function TL(lang, it, en)
	if lang == "it" then return it end
	if lang == "en" then return en end
	return ns.T(it, en)
end
local function num(v) return tonumber(v) or 0 end
local floor = math.floor
local GOLD, GREY, BLUE = "|cffd9b866", "|cff888888", "|cff66bbff"
local SIDES = { [1] = "Alliance", [2] = "Horde" }

-- ------------------------------------------------------------ the rules

-- The share of corpses with loot: (looked − empty) / looked over the
-- corpses looked at solo, with at least MIN_LOOKED of them; else 1.
function W.Looted(looked, empty)
	looked = num(looked)
	if looked >= W.MIN_LOOKED then return math.max(0, looked - num(empty)) / looked end
	return 1
end

-- The chance a kill (or an opening) gives the item, and whether it is
-- sure enough to show as a percentage: the Wilson 90 % interval of
-- min(drops, windows) / windows narrower than half of it.
function W.Chance(drops, windows, looked, empty)
	drops, windows = num(drops), num(windows)
	if windows <= 0 or drops < 0 then return nil, false end
	local chance = W.Looted(looked, empty) * drops / windows
	local p = math.min(drops, windows) / windows
	local z2 = W.Z * W.Z
	local half = W.Z * math.sqrt(p * (1 - p) / windows + z2 / (4 * windows * windows)) / (1 + z2 / windows)
	return chance, 4 * half < p
end

-- «48%», «<1%», or «visto cadere 2 volte su 5» / «seen dropping 2 times
-- in 5» (`lang`: "it", "en", else the addon's).
function W.ChanceText(drops, windows, looked, empty, lang)
	local chance, shown = W.Chance(drops, windows, looked, empty)
	if not chance then return nil end
	if shown then
		local pct = math.min(100, floor(chance * 100 + 0.5))
		if pct == 0 then return "<1%" end
		return pct .. "%"
	end
	drops, windows = num(drops), num(windows)
	if drops == 1 then return string.format(TL(lang, "visto cadere 1 volta su %d", "seen dropping once in %d"), windows) end
	return string.format(TL(lang, "visto cadere %d volte su %d", "seen dropping %d times in %d"), drops, windows)
end

-- What a kill (or an opening) of a source is worth, the engine's
-- `farm_value`: `s` = { cut (basis points), max_share, windows, looked,
-- empty, copper (a window, on average), items = { { q, ask, sold, vendor,
-- lost, bound, quest } } }. Each item comes looted × q / windows units a
-- kill at the better of the auction house (its price less the cut, less
-- the deposits expected to be lost; not when the house sells none, nor
-- for a bound item) and a merchant (a merchant on a tie), never under 0;
-- a quest item 0; no price at all: not counted. An item sold at auction
-- with known sales takes max(1, ⌊sold × max_share⌋) units a day: past
-- `cap_kills` kills a day it is worth its merchant's price (`after_cap`).
-- Returns { values, per_kill, cap_kills, after_cap, unpriced }.
function W.FarmValue(s)
	local windows = num(s.windows)
	local looted = W.Looted(s.looked, s.empty)
	local cut, share = num(s.cut), num(s.max_share)
	local out = { values = {}, unpriced = 0 }
	if windows <= 0 then
		out.per_kill = 0
		return out
	end
	local total, after, capped, least = 0, 0, false, nil
	for _, it in ipairs(s.items or {}) do
		local units = looted * num(it.q) / windows
		local ask, vendor, sold = tonumber(it.ask), tonumber(it.vendor), tonumber(it.sold)
		if it.quest then
			out.values[#out.values + 1] = 0
		elseif ask == nil and vendor == nil then
			out.unpriced = out.unpriced + 1
		else
			local auction
			if ask and not it.bound and sold ~= 0 then auction = ask - floor(ask * cut / 10000) - num(it.lost) end
			local value, atAuction = vendor, false
			if auction and auction > (vendor or -math.huge) then value, atAuction = auction, true end
			value = math.max(0, value or 0)
			out.values[#out.values + 1] = value
			total = total + units * value
			if atAuction and sold ~= nil and units > 0 then
				capped = true
				local kills = math.max(1, floor(sold * share)) / units
				if not least or kills < least then least = kills end
				after = after + units * math.max(0, vendor or 0)
			else
				after = after + units * value
			end
		end
	end
	local coins = looted * num(s.copper)
	out.per_kill = floor(total + coins + 0.5)
	if capped then
		out.cap_kills = floor(least + 1e-9)
		out.after_cap = floor(after + coins + 0.5)
	end
	return out
end

-- What a session's loot is worth (capital-core session.rs `loot_value`):
-- `s` = { cut, max_share, coins, loot = { { units, ask, sold, vendor,
-- lost, bound, quest } } }. Each item's units at the one valuation of
-- W.FarmValue; of an item valued at auction whose sales a day are known,
-- the units past max(1, ⌊sold × max_share⌋) at its merchant's price (or
-- nothing); plus the coins, rounded once. Returns the value and the items
-- with no price (not counted).
function W.SessionLoot(s)
	local cut, share = num(s.cut), num(s.max_share)
	local total, unpriced = 0, 0
	for _, it in ipairs(s.loot or {}) do
		local units = num(it.units)
		local ask, vendor, sold = tonumber(it.ask), tonumber(it.vendor), tonumber(it.sold)
		-- A quest item is worth nothing.
		if not it.quest and ask == nil and vendor == nil then
			unpriced = unpriced + 1
		elseif not it.quest then
			local auction
			if ask and not it.bound and sold ~= 0 then auction = ask - floor(ask * cut / 10000) - num(it.lost) end
			local value, atAuction = vendor, false
			if auction and auction > (vendor or -math.huge) then value, atAuction = auction, true end
			value = math.max(0, value or 0)
			if atAuction and sold ~= nil and sold > 0 and units > 0 then
				local over = math.max(0, units - math.max(1, floor(sold * share)))
				total = total + (units - over) * value + over * math.max(0, vendor or 0)
			else
				total = total + units * value
			end
		end
	end
	return floor(total + math.max(0, num(s.coins)) + 0.5), unpriced
end

-- ---------------------------------------------------------- the pack

local data, index
W.state = nil -- nil (not asked yet), "loaded" or why it is not

-- Whether `d` has the pack's shape.
function W.Valid(d)
	if type(d) ~= "table" or d.format ~= W.FORMAT then return false end
	for _, k in ipairs({ "V", "T", "W", "S", "F", "D", "Z" }) do
		if type(d[k]) ~= "table" then return false end
	end
	return true
end

-- The pack's addon in the game's own list: { name, index, loadable,
-- reason, by } (asked by its name, else found going through the list by
-- index, as a client may answer only that way), nil when the list does
-- not hold it. The name is compared without case.
function W.Lookup()
	local A = C_AddOns
	local get = (A and A.GetAddOnInfo) or GetAddOnInfo
	if type(get) ~= "function" then return nil end
	local ok, name, _, _, loadable, reason = pcall(get, W.ADDON)
	if ok and type(name) == "string" and reason ~= "MISSING" then
		return { name = name, loadable = loadable, reason = reason, by = "name" }
	end
	local num = (A and A.GetNumAddOns) or GetNumAddOns
	local okn, n = false, 0
	if type(num) == "function" then okn, n = pcall(num) end
	local want = string.lower(W.ADDON)
	for i = 1, math.min(okn and tonumber(n) or 0, 2000) do
		local oki, nm, _, _, ld, rs = pcall(get, i)
		if oki and type(nm) == "string" and string.lower(nm) == want then
			return { name = nm, index = i, loadable = ld, reason = rs, by = "index" }
		end
	end
	return nil
end

-- Whether the pack's addon is installed and enabled: "installed",
-- "absent", "disabled" or "unreadable" (this client cannot load one).
function W.Installed()
	local A = C_AddOns
	local load = (A and A.LoadAddOn) or LoadAddOn
	if type(load) ~= "function" then return "unreadable" end
	local get = (A and A.GetAddOnInfo) or GetAddOnInfo
	if type(get) ~= "function" then return "installed" end
	local found = W.Lookup()
	if not found then return "absent" end
	if found.reason == "DISABLED" then return "disabled" end
	return "installed"
end

-- What the game answered about the pack, for the self-test's notes: the
-- answer by name, the addons of the list whose name holds "azeroth", and
-- the last load.
function W.Probe()
	local A = C_AddOns
	local get = (A and A.GetAddOnInfo) or GetAddOnInfo
	local num = (A and A.GetNumAddOns) or GetNumAddOns
	local parts = {}
	if type(get) == "function" then
		local ok, name, _, _, loadable, reason = pcall(get, W.ADDON)
		parts[#parts + 1] = string.format("by name: %s", ok and string.format("%s, loadable %s, reason %s", tostring(name), tostring(loadable), tostring(reason)) or "error")
	end
	if type(get) == "function" and type(num) == "function" then
		local okn, n = pcall(num)
		local names = {}
		for i = 1, math.min(okn and tonumber(n) or 0, 2000) do
			local oki, nm, _, _, _, rs = pcall(get, i)
			if oki and type(nm) == "string" and string.find(string.lower(nm), "azeroth", 1, true) then
				names[#names + 1] = string.format("%d %s%s", i, nm, rs and (" (" .. tostring(rs) .. ")") or "")
			end
		end
		parts[#parts + 1] = string.format("list: %s addons, %s", okn and tostring(n) or "?", #names > 0 and table.concat(names, ", ") or "none named azeroth")
	end
	local last = W.lastLoad
	if last then
		parts[#parts + 1] = string.format("last load: %s %s %s", tostring(last.ok), tostring(last.loaded), tostring(last.reason))
	end
	return table.concat(parts, "; ")
end

local function indexOf(d)
	local byItem = {}
	for npc, m in pairs(d.V) do
		local goods = type(m) == "table" and m[7]
		if type(goods) == "table" then
			for k = 1, #goods - 3, 4 do
				local item = goods[k]
				byItem[item] = byItem[item] or {}
				table.insert(byItem[item], { npc, k })
			end
		end
	end
	return { byItem = byItem }
end

-- The pack, loaded now if needed (never in combat); nil when it cannot be.
function W.Ensure()
	if data then return data end
	if W.state and W.state ~= "combat" then return nil end
	if ns.InCombat() then
		W.state = "combat"
		return nil
	end
	local d = AzerothCapitalWorldData
	if d == nil then
		local state = W.Installed()
		if state ~= "installed" then
			W.state = state
			return nil
		end
		local load = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
		local ok, loaded, reason = pcall(load, W.ADDON)
		if not (ok and loaded) then
			-- Found in the list by its index: loaded by it.
			local found = W.Lookup()
			if found and found.index then ok, loaded, reason = pcall(load, found.index) end
		end
		W.lastLoad = { ok = ok, loaded = loaded, reason = reason }
		if not (ok and loaded) then
			W.state = ok and string.lower(tostring(reason or "absent")) or "error"
			return nil
		end
		d = AzerothCapitalWorldData
	end
	if not W.Valid(d) then
		W.state = "invalid"
		return nil
	end
	data, index = d, indexOf(d)
	W.state = "loaded"
	return data
end

function W.Loaded() return data ~= nil end

-- For the tests: forget the pack (the next use loads it again).
function W.Reset()
	data, index, W.state, W.lastLoad = nil, nil, nil, nil
	W.cache = {}
end

-- Why the catalogue is not there, in a sentence (`s`: the state, else the
-- last load's).
function W.Why(s)
	s = s or W.state
	if s == "combat" then return T("Il catalogo del mondo si carica fuori dal combattimento.", "The world catalogue loads out of combat.") end
	if s == "disabled" then return T("Il catalogo del mondo (Azeroth Capital - World) è disattivato nell'elenco degli addon: attivalo e ricarica.", "The world catalogue (Azeroth Capital - World) is disabled in the addon list: enable it and reload.") end
	-- The game lists the addon folders only when it starts: a folder added
	-- while it runs reads as missing until then.
	if s == "absent" or s == "missing" then return T("Manca il catalogo del mondo (la cartella AzerothCapital_World). Se l'addon è appena stato installato o aggiornato, chiudi e riapri WoW: il gioco vede le cartelle nuove solo all'avvio, /reload non basta. Se manca ancora, reinstalla l'addon con la cartella AzerothCapital_World.", "The world catalogue is missing (the AzerothCapital_World folder). If the addon was just installed or updated, quit and restart WoW: the game sees new folders only when it starts, /reload is not enough. If it is still missing, reinstall the addon with the AzerothCapital_World folder.") end
	if s == "invalid" then return T("Il catalogo del mondo non si legge: reinstalla l'addon.", "The world catalogue cannot be read: reinstall the addon.") end
	return T("Il catalogo del mondo non si è caricato su questo client.", "The world catalogue did not load on this client.")
end

-- --------------------------------------------------------- the places

local function zoneName(map)
	local info = map and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
	return type(info) == "table" and type(info.name) == "string" and info.name or nil
end
W.ZoneName = zoneName

-- A place for ns.Places from a catalogue row (x, y: 0–1000).
local function place(name, map, x, y, kind)
	if num(map) <= 0 then return nil end
	return { n = (type(name) == "string" and name ~= "") and ns.Plain(name) or nil, map = map, x = num(x) / 10, y = num(y) / 10, z = zoneName(map), k = kind }
end
W.Place = place

local function mySide()
	return UnitFactionGroup and UnitFactionGroup("player") or nil
end

local function usable(side, mine)
	local s = SIDES[num(side)]
	return s == nil or mine == nil or s == mine
end

-- ------------------------------------------------------------ merchants

local function clientBuild() return ns.ClientBuild and ns.ClientBuild() or nil end
local function holds(b, newest)
	return not (ns.Resale and ns.Resale.Holds) or ns.Resale.Holds(b, newest)
end
-- Seen under an earlier build than the newest known (it may still hold:
-- the same game version), said beside the price.
local function older(b, newest)
	local R = ns.Resale
	if not (R and R.CompareBuilds) or type(b) ~= "string" or type(newest) ~= "string" or b == "" or newest == "" then return false end
	return R.CompareBuilds(b, newest) < 0
end

-- The merchants that sell an item, the cheapest a unit first: the ones
-- this account saw (their prices win), and the catalogue's others, of
-- the character's side or either. Each { npc, name, cost, stack, limit,
-- unit, holds, place, seen }; an offer of an older build than the newest
-- known no longer `holds` (prices change with hotfixes), and comes after.
function W.Merchants(itemID)
	local out, mine = {}, mySide()
	local seen = ns.db and type(ns.db.merchants) == "table" and ns.db.merchants or {}
	local newest = clientBuild()
	for npc, m in pairs(seen) do
		if type(m) == "table" and usable(m.faction == "Alliance" and 1 or (m.faction == "Horde" and 2 or 0), mine) then
			for _, e in ipairs(type(m.items) == "table" and m.items or {}) do
				if type(e) == "table" and e.i == itemID and tonumber(e.p) and not e.f then
					local p = ns.db.places and ns.db.places["npc:" .. tostring(npc)]
					local stack = math.max(1, num(e.n))
					out[#out + 1] = { npc = tonumber(npc), name = ns.Plain(m.name or "?"), cost = num(e.p), stack = stack, limit = tonumber(e.a),
						unit = num(e.p) / stack, holds = holds(m.b, newest), older = older(m.b, newest), place = type(p) == "table" and p or nil, seen = true }
				end
			end
		end
	end
	local d = data
	for _, ref in ipairs(d and index.byItem[itemID] or {}) do
		local npc, k = ref[1], ref[2]
		local m = d.V[npc]
		if not seen[npc] and usable(m[5], mine) then
			local goods = m[7]
			local stack = math.max(1, num(goods[k + 2]))
			out[#out + 1] = { npc = npc, name = ns.Plain(m[1] ~= "" and m[1] or ("#" .. npc)), cost = num(goods[k + 1]), stack = stack,
				limit = num(goods[k + 3]) > 0 and num(goods[k + 3]) or nil, unit = num(goods[k + 1]) / stack, holds = holds(m[6], newest), older = older(m[6], newest),
				place = place(m[1], m[2], m[3], m[4], "merchant"), b = m[6] }
		end
	end
	table.sort(out, function(a, b)
		if a.holds ~= b.holds then return a.holds end
		if a.unit ~= b.unit then return a.unit < b.unit end
		return a.npc < b.npc
	end)
	return out
end

-- The catalogue's offers for Resale.lua, as its rows: { npc, i, p, n, a,
-- b, f, m, cat, place }; merchants this account saw are left out (their
-- own prices win).
function W.Offers()
	local d = data
	if not d then return {} end
	local seen = ns.db and type(ns.db.merchants) == "table" and ns.db.merchants or {}
	local rows = {}
	for npc, m in pairs(d.V) do
		if seen[npc] == nil and type(m) == "table" and type(m[7]) == "table" then
			local goods = m[7]
			local name = ns.Plain(m[1] ~= "" and m[1] or ("#" .. npc))
			local where = place(m[1], m[2], m[3], m[4], "merchant")
			for k = 1, #goods - 3, 4 do
				rows[#rows + 1] = { npc = npc, i = goods[k], p = goods[k + 1], n = goods[k + 2], a = num(goods[k + 3]) > 0 and goods[k + 3] or nil,
					at = 0, b = m[6], f = SIDES[num(m[5])], m = name, cat = true, place = where }
			end
		end
	end
	return rows
end

-- -------------------------------------------------------------- sources

local KIND_LINE = {
	c = { "Cade da: %s", "Drops from: %s" }, s = { "Scuoiando: %s", "Skinning: %s" }, o = { "Da: %s", "From: %s" },
	g = { "Raccolta: %s", "Gathered from: %s" }, f = { "Pescando: %s", "Fishing: %s" }, i = { "Dentro: %s", "Inside: %s" },
}

local function itemName(id)
	return ns.Items and ns.Items.Name and ns.Items.Name(id) or nil
end

-- A source's name and where: «Mosshide Gnoll (Loch Modan, liv. 20–21)»;
-- `here`: the zone is said elsewhere («Mosshide Gnoll (liv. 20–21)»).
function W.SourceText(key, here)
	local d = data
	local s = d and d.W[key]
	if type(s) ~= "table" then return nil end
	local kind, id = key:sub(1, 1), tonumber(key:sub(2))
	local zone = not here and zoneName(s[2]) or nil
	local name
	if kind == "f" then
		name = here and T("Pesca", "Fishing") or (zoneName(s[2]) or ("#" .. tostring(id)))
		zone = nil
	elseif kind == "i" then
		name = itemName(id) or ("#" .. tostring(id))
	else
		name = s[1] ~= "" and ns.Plain(s[1]) or ("#" .. tostring(id))
	end
	local parts = {}
	if zone then parts[#parts + 1] = zone end
	if (kind == "c" or kind == "s") and num(s[5]) > 0 then
		parts[#parts + 1] = num(s[5]) == num(s[6]) and string.format(T("liv. %d", "lv %d"), s[5]) or string.format(T("liv. %d–%d", "lv %d–%d"), s[5], s[6])
	end
	if #parts > 0 then name = name .. " (" .. table.concat(parts, ", ") .. ")" end
	return name
end

-- The best place an item drops: { key, drops, windows, qty, quest } or nil.
function W.BestSource(itemID)
	local d = data
	local rows = d and d.S[itemID]
	if type(rows) ~= "table" or #rows < 5 then return nil end
	return { key = rows[1], drops = rows[2], windows = rows[3], qty = rows[4], quest = rows[5] == 1 }
end

-- What the item tooltip says under Shift: at most 3 lines, «Dove
-- trovarlo», the cheapest merchant, the best drop. nil when the catalogue
-- knows neither.
function W.ItemLines(itemID)
	if not W.Ensure() or not itemID then return nil end
	local lines = {}
	local m = W.Merchants(itemID)[1]
	if m then
		local where = m.place and m.place.z
		local price = ns.Coins(m.cost) .. (m.stack > 1 and string.format(T(" per %d", " for %d"), m.stack) or "")
		local text = string.format(T("Mercante: %s", "Merchant: %s"), m.name) .. (where and (" (" .. where .. ")") or "") .. " · " .. price
		if m.limit then text = text .. T(" · limitato", " · limited") end
		if not m.holds or m.older then text = text .. T(" · prezzo di una build precedente", " · price from an earlier build") end
		lines[#lines + 1] = text
	end
	-- When a limited good comes back, from this player's own visits.
	local restock = ns.RestockLine and ns.RestockLine(itemID)
	if restock then lines[#lines + 1] = restock end
	local s = W.BestSource(itemID)
	if s then
		local src = data.W[s.key]
		local kind = s.key:sub(1, 1)
		local fmt = KIND_LINE[(kind == "o" and num(src[15]) > 0) and "g" or kind] or KIND_LINE.c
		local chance = W.ChanceText(s.drops, s.windows, kind == "c" and src[8] or 0, kind == "c" and src[9] or 0)
		local text = string.format(T(fmt[1], fmt[2]), W.SourceText(s.key) or "?") .. (chance and (" · " .. chance) or "")
		if s.quest then text = text .. T(" · solo con la missione", " · only on its quest") end
		lines[#lines + 1] = text
	end
	if #lines == 0 then return nil end
	table.insert(lines, 1, GOLD .. T("Dove trovarlo", "Where to find it") .. "|r")
	return lines
end

-- Whether the catalogue (when loaded) has something on an item.
function W.Has(itemID)
	if not data or not itemID then return false end
	return data.S[itemID] ~= nil or index.byItem[itemID] ~= nil
end

-- -------------------------------------------------- a kill, valued here

W.cache = {}
-- A kill's value is kept this long; a few seconds while the client still
-- loads some of its items.
local CACHE_SECONDS, CACHE_LOADING = 300, 5

-- What a stamp of the prices changes with: the scan, the app's data, the
-- house the player is at.
local function priceStamp()
	local s = ns.Scan and ns.Scan.Current and ns.Scan.Current()
	local d = ns.AppData and ns.AppData()
	return table.concat({ tostring(s and s.at), tostring(d and d.generated), tostring(ns.CurrentHouse and ns.CurrentHouse()) }, "|")
end

-- One item's figures at this house: the one valuation (Guard.lua G.Ask:
-- the app's price, else the scan of this house, with its sales a day),
-- what a merchant pays, the deposits expected to be lost on a unit, and
-- whether it is bound or a quest item.
local function itemInputs(itemID, ctx)
	-- (What the player never wants to sell brings no gold: Never.lua.)
	if ns.Never and ns.Never.Is(itemID) then return { quest = true } end
	local G = ns.Guard
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local name, sell, classID, bind
	if info then
		local r = { info(itemID) }
		name, sell, classID, bind = r[1], r[11], r[12], r[14]
	end
	if name == nil then
		-- Not in the client's cache yet: asked for, and the value is worked
		-- out again soon.
		ctx.pending = (ctx.pending or 0) + 1
		ns.RequestItem(itemID)
		local known = ns.db and type(ns.db.items) == "table" and ns.db.items[itemID]
		if type(known) == "table" then sell, classID, bind = known.s, known.c, known.b end
	end
	if classID == 12 then return { quest = true } end
	local vendor = (tonumber(sell) or 0) > 0 and tonumber(sell) or nil
	local ask, sold, lost
	if G and G.Ask then
		local a, _, s = G.Ask(itemID, ctx)
		ask, sold = tonumber(a), tonumber(s)
		if ask then
			local onSale
			if ns.Scan and ns.Scan.Price then onSale = select(3, ns.Scan.Price(itemID)) end
			lost = G.ExpectedDepositLoss(vendor, 1, G.SellThrough(sold, onSale), ctx.neutral)
		end
	end
	return { ask = ask, sold = sold, vendor = vendor, lost = lost, bound = bind == 1 }
end

-- What a kill (or an opening) of source `key` is worth here:
-- W.FarmValue's answer, with `kills` (the sample) and `windows`; nil
-- without the catalogue or for a source without its list. Kept a few
-- minutes, or until the prices change; never worked out in combat.
function W.KillValue(key)
	local d = data
	local s = d and d.W[key]
	local drops = d and d.D[key]
	if type(s) ~= "table" or type(drops) ~= "table" then return nil end
	local stamp = priceStamp()
	local c = W.cache[key]
	if c and c.stamp == stamp and ns.Now() - c.at < (c.loading and CACHE_LOADING or CACHE_SECONDS) then return c.v end
	if ns.InCombat() then return c and c.v or nil end
	local G = ns.Guard
	local cut = G and G.Cut and G.Cut() or 0.05
	local ctx = { neutral = cut > 0.05 }
	local items = {}
	for k = 1, #drops - 2, 3 do
		local it = itemInputs(drops[k], ctx)
		it.q = drops[k + 2]
		items[#items + 1] = it
	end
	local windows = num(s[7])
	local copper = 0
	if windows > 0 and num(s[13]) > 0 then copper = num(s[11]) / windows * num(s[12]) / num(s[13]) end
	local deal = ns.History and ns.History.DEAL
	local v = W.FarmValue({ cut = floor(cut * 10000 + 0.5), max_share = deal and deal.share or 0.25, windows = windows,
		looked = key:sub(1, 1) == "c" and s[8] or 0, empty = key:sub(1, 1) == "c" and s[9] or 0, copper = copper, items = items })
	v.kills, v.windows = math.max(num(s[10]), windows), windows
	W.cache[key] = { stamp = stamp, at = ns.Now(), v = v, loading = ctx.pending ~= nil }
	return v
end

-- What a session's loot (`items`: { [itemID] = units }) and `coins` are
-- worth here: W.SessionLoot at this house's one valuation, as a kill's
-- worth. Returns the value and the items with no price.
function W.LootValue(items, coins)
	local G = ns.Guard
	local cut = G and G.Cut and G.Cut() or 0.05
	local ctx = { neutral = cut > 0.05 }
	local ids = {}
	for id in pairs(items or {}) do ids[#ids + 1] = id end
	table.sort(ids)
	local loot = {}
	for _, id in ipairs(ids) do
		local it = itemInputs(id, ctx)
		it.units = items[id]
		loot[#loot + 1] = it
	end
	local deal = ns.History and ns.History.DEAL
	return W.SessionLoot({ cut = floor(cut * 10000 + 0.5), max_share = deal and deal.share or 0.25, coins = coins, loot = loot })
end

-- The item a source gives most of (D's list: item, drops, units).
local function mainItem(list)
	local best, most
	for k = 1, #(list or {}) - 2, 3 do
		if not most or num(list[k + 2]) > most then best, most = list[k], num(list[k + 2]) end
	end
	return best
end

-- The player's own count on a source of the catalogue, over its kept
-- sessions and the one going on (Sessions.lua): { n, t (active seconds), k (sessions), pace }
-- or nil; a node also counts the openings of the herb or vein it gives
-- most of, where the client did not name the node.
function W.OwnPace(key)
	local F = ns.Farming
	if not (F and F.Paced) then return nil end
	local n, t, k = 0, 0, 0
	local function add(x)
		if x then n, t, k = n + x.n, t + x.t, k + x.k end
	end
	add(F.Paced(key))
	if key:sub(1, 1) == "o" and data then
		local s = data.W[key]
		local prefix = s and ((num(s[15]) == 1 and "h") or (num(s[15]) == 2 and "m")) or nil
		local main = mainItem(data.D[key])
		if prefix and main then add(F.Paced(prefix .. main)) end
	end
	if n <= 0 then return nil end
	return { n = n, t = t, k = k, pace = F.Pace(n, t) }
end

-- Gold an hour on a spot at the player's own pace (F.PerHour on the
-- spot's W.KillValue), nil without a measured pace.
function W.SpotHour(own, v)
	local F = ns.Farming
	if not (F and own and own.pace and v) then return nil end
	return F.PerHour({ { n = own.n, seconds = own.t, per_kill = v.per_kill, cap_kills = v.cap_kills, after_cap = v.after_cap } })
end

-- ---------------------------------------------------------- unit tooltip

-- Whether the game keeps the world from addons now: inside an instance,
-- or while one of its addon restrictions is on (C_RestrictedActions).
local function restricted()
	if IsInInstance then
		local ok, inside = pcall(IsInInstance)
		if ok and inside then return true end
	end
	local R = C_RestrictedActions
	if R and type(R.IsAddOnRestrictionActive) == "function" and Enum and type(Enum.AddOnRestrictionType) == "table" then
		for _, kind in pairs(Enum.AddOnRestrictionType) do
			local ok, on = pcall(R.IsAddOnRestrictionActive, kind)
			if not ok or ns.Secret(on) or on then return true end
		end
	end
	return false
end
W.Restricted = restricted

-- The creature id of a unit's GUID ("Creature-0-…-<id>-…"); nil for
-- anything else or a GUID the game keeps secret.
function W.CreatureID(guid)
	if type(guid) ~= "string" or ns.Secret(guid) then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind ~= "Creature" then return nil end
	return tonumber(id)
end

local function unitGUID(tooltip, d)
	local guid = type(d) == "table" and d.guid or nil
	if guid == nil and tooltip and tooltip.GetUnit then
		local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
		if ok and unit and not ns.Secret(unit) and UnitGUID then guid = UnitGUID(unit) end
	end
	return guid
end

-- «Vale circa 12s a uccisione (su 140 uccisioni)», for a creature whose
-- loot was seen at least MIN_TOOLTIP times; nil otherwise.
function W.UnitLine(npcID)
	local d = W.Ensure()
	local key = npcID and ("c" .. npcID)
	local s = d and d.W[key]
	if type(s) ~= "table" or num(s[7]) < W.MIN_TOOLTIP then return nil end
	local v = W.KillValue(key)
	if not v or v.per_kill <= 0 then return nil end
	local line = string.format(T("Vale circa %s a uccisione (su %d uccisioni)", "Worth about %s a kill (from %d kills)"), ns.Coins(v.per_kill), v.kills)
	-- The player's own kills of it (Sessions.lua).
	local own = ns.Farming and ns.Farming.Own and ns.Farming.Own(key) or 0
	if own > 0 then
		line = line .. " " .. (own == 1 and T("(tu: 1 uccisione)", "(you: 1 kill)") or string.format(T("(tu: %d uccisioni)", "(you: %d kills)"), own))
	end
	return line
end

function W.OnUnit(tooltip, d)
	if not (ns.db and ns.db.settings.tooltip) or not tooltip then return end
	if restricted() then return end
	local id = W.CreatureID(unitGUID(tooltip, d))
	if not id then return end
	local line = W.UnitLine(id)
	if not line then return end
	tooltip:AddLine(line, 0.85, 0.72, 0.4)
end

-- -------------------------------------------------------------- /ac farm

-- The professions the character has, by the addon's key: their skill.
local function professions()
	local out = {}
	if not (GetProfessions and GetProfessionInfo) then return out end
	for _, i in pairs({ GetProfessions() }) do
		local name, _, rank
		if i then name, _, rank = GetProfessionInfo(i) end
		local slug = name and ns.ProfessionSlug and ns.ProfessionSlug(name)
		if slug then out[slug] = tonumber(rank) or 0 end
	end
	return out
end

-- The skill a herb or a vein needs, by its English name (the game's
-- requirements; world.rs `node_skill`, the same table): nil for a node it
-- does not know.
W.NODE_SKILL = {
	["peacebloom"] = 1, ["silverleaf"] = 1, ["earthroot"] = 15, ["mageroyal"] = 50, ["briarthorn"] = 70,
	["stranglekelp"] = 85, ["bruiseweed"] = 100, ["wild steelbloom"] = 115, ["grave moss"] = 120, ["kingsblood"] = 125,
	["liferoot"] = 150, ["fadeleaf"] = 160, ["goldthorn"] = 170, ["khadgar's whisker"] = 185, ["wintersbite"] = 195,
	["firebloom"] = 205, ["purple lotus"] = 210, ["arthas' tears"] = 220, ["sungrass"] = 230, ["blindweed"] = 235,
	["ghost mushroom"] = 245, ["gromsblood"] = 250, ["golden sansam"] = 260, ["dreamfoil"] = 270, ["mountain silversage"] = 280,
	["plaguebloom"] = 285, ["icecap"] = 290, ["black lotus"] = 300,
	["copper vein"] = 1, ["tin vein"] = 65, ["incendicite mineral vein"] = 65, ["silver vein"] = 75, ["ooze covered silver vein"] = 75,
	["lesser bloodstone deposit"] = 75, ["iron deposit"] = 125, ["indurium mineral vein"] = 150, ["gold vein"] = 155,
	["ooze covered gold vein"] = 155, ["mithril deposit"] = 175, ["ooze covered mithril deposit"] = 175, ["truesilver deposit"] = 230,
	["ooze covered truesilver deposit"] = 230, ["dark iron deposit"] = 230, ["small thorium vein"] = 245,
	["ooze covered thorium vein"] = 245, ["rich thorium vein"] = 275, ["ooze covered rich thorium vein"] = 275,
}
-- The skill a gathering profession starts with: the nodes the lever
-- «taking up herbalism» counts (world.rs NEW_GATHERER_SKILL).
W.NEW_SKILL = 1
function W.NodeSkill(name)
	if type(name) ~= "string" then return nil end
	return W.NODE_SKILL[name:lower():match("^%s*(.-)%s*$")]
end

-- The lowest level a zone is for (world.rs `zone_floor`): the game's own
-- (`game` = { lo, hi }, C_Map.GetMapLevels) when it gives one, else the
-- lowest of `mins`, its creatures' in the catalogue; nil: neither.
function W.ZoneFloor(game, mins)
	local lo = type(game) == "table" and tonumber(game[1])
	if lo and lo > 0 then return lo end
	local floor_
	for _, m in ipairs(mins or {}) do
		m = tonumber(m)
		if m and m > 0 and (not floor_ or m < floor_) then floor_ = m end
	end
	return floor_
end

-- Whether a zone is within reach of a character of `level` (world.rs
-- `zone_in_reach`): its lowest level at most W.ABOVE over it, as for its
-- creatures.
function W.InReach(level, floor_)
	return floor_ == nil or floor_ <= num(level) + W.ABOVE
end

-- A zone's lowest level here: the game's levels of the map, else its
-- creatures' in the catalogue (elites left out).
local function zoneFloor(d, m)
	local game
	if C_Map and C_Map.GetMapLevels then
		local ok, lo, hi = pcall(C_Map.GetMapLevels, m)
		if ok and tonumber(lo) then game = { tonumber(lo), tonumber(hi) } end
	end
	local mins, rows = {}, d.F[m] or {}
	for k = 1, #rows - 2, 3 do
		local s = d.W[rows[k]]
		if rows[k]:sub(1, 1) == "c" and type(s) == "table" and num(s[14]) == 0 then mins[#mins + 1] = num(s[5]) end
	end
	return W.ZoneFloor(game, mins)
end

-- The map the player is on, walked up to one the catalogue knows.
local function hereMap(d)
	local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local guard = 0
	while map and guard < 5 do
		if d.F[map] or d.Z[map] then return map end
		local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
		map = type(info) == "table" and num(info.parentMapID) > 0 and info.parentMapID or nil
		guard = guard + 1
	end
	return nil
end

-- The best spots to farm for the character's level: this zone's and the
-- nearby ones', by what a kill (an opening, a cast) is worth here, at
-- most W.TOP; a herb or a vein only when the character's skill gathers it
-- (W.NodeSkill); nothing in a zone out of reach of its level (W.InReach).
-- Returns the list ({ key, map, x, y, v, place }) and what was left out
-- ({ elite, level, skill, zone }). `lacking`: the herbs and veins
-- of a skill the character does not have that a new gatherer gathers
-- (W.NEW_SKILL) are listed too, each with `needs` (the profession's key),
-- for Goal.lua's lever; a fishing spot's skill is not known: none.
function W.FarmSpots(level, map, lacking)
	local d = W.Ensure()
	if not d then return nil end
	level = tonumber(level) or (UnitLevel and UnitLevel("player")) or 1
	map = map or hereMap(d)
	local maps = { map }
	for _, m in ipairs(map and d.Z[map] or {}) do maps[#maps + 1] = m end
	local have = professions()
	local left = { elite = 0, level = 0, skill = 0, nodes = 0, zone = 0 }
	local seen, out = {}, {}
	for _, m in ipairs(maps) do
		local rows = d.F[m] or {}
		local reach = W.InReach(level, zoneFloor(d, m))
		for k = 1, #rows - 2, 3 do
			local key, x, y = rows[k], rows[k + 1], rows[k + 2]
			local s = d.W[key]
			local kind = key:sub(1, 1)
			local ok = type(s) == "table" and not seen[key]
			-- (A source of two zones: listed where it is within reach.)
			if ok and not reach then
				left.zone, ok = left.zone + 1, false
			elseif ok then
				seen[key] = true
			end
			if ok and kind == "c" then
				if num(s[14]) > 0 then
					left.elite, ok = left.elite + 1, false
				elseif num(s[6]) < level - W.BELOW or num(s[5]) > level + W.ABOVE then
					left.level, ok = left.level + 1, false
				end
			end
			local needs
			if ok and kind == "o" then
				local need = num(s[15]) == 1 and "herbalism" or (num(s[15]) == 2 and "mining" or nil)
				local skill = W.NodeSkill(s[1])
				if need and not have[need] and lacking and skill and skill <= W.NEW_SKILL then
					needs = need
				elseif not (need and have[need]) or (skill and skill > have[need]) then
					left.skill, ok = left.skill + 1, false
				elseif not skill then
					left.nodes = left.nodes + 1
				end
			elseif ok and kind == "f" then
				if not have.fishing then left.skill, ok = left.skill + 1, false end
			end
			if ok then
				local v = W.KillValue(key)
				if v and v.per_kill > 0 then
					local name = kind == "f" and (zoneName(m) or "") or s[1]
					out[#out + 1] = { key = key, map = m, x = x, y = y, v = v, place = place(name, m, x, y), needs = needs }
				end
			end
		end
	end
	table.sort(out, function(a, b)
		if a.v.per_kill ~= b.v.per_kill then return a.v.per_kill > b.v.per_kill end
		return a.key < b.key
	end)
	-- The best W.TOP the character can farm (and as many of a skill it
	-- lacks, when asked).
	local kept, own, other = {}, 0, 0
	for _, spot in ipairs(out) do
		if spot.needs then
			if other < W.TOP then kept[#kept + 1], other = spot, other + 1 end
		elseif own < W.TOP then
			kept[#kept + 1], own = spot, own + 1
		end
	end
	return kept, left, map
end

local UNIT = { c = { "a uccisione", "a kill" }, o = { "a raccolta", "a gathering" }, f = { "a lancio", "a cast" } }
local AN_HOUR = { c = { "%d uccisioni l'ora", "%d kills an hour" }, o = { "%d raccolte l'ora", "%d gatherings an hour" }, f = { "%d lanci l'ora", "%d casts an hour" } }
local ONE_AN_HOUR = { c = { "1 uccisione l'ora", "1 kill an hour" }, o = { "1 raccolta l'ora", "1 gathering an hour" }, f = { "1 lancio l'ora", "1 cast an hour" } }

-- «il tuo ritmo qui: 46 uccisioni l'ora, su 2 sessioni: circa 6g 38s
-- l'ora», or, in the words of Today's rows, what to do for one: «farma
-- qui 10 minuti e ti dico quanto rende» (a node or a fishing spot: gather,
-- fish).
local MEASURE = {
	c = { "farma qui 10 minuti e ti dico quanto rende", "farm here 10 minutes and I'll tell you what it pays" },
	o = { "raccogli qui 10 minuti e ti dico quanto rende", "gather here 10 minutes and I'll tell you what it pays" },
	f = { "pesca qui 10 minuti e ti dico quanto rende", "fish here 10 minutes and I'll tell you what it pays" },
}
function W.PaceText(spot)
	local kind = spot.key:sub(1, 1)
	local own = W.OwnPace(spot.key)
	local hour = W.SpotHour(own, spot.v)
	if not hour then
		-- (Farming it now: the minutes left.)
		local F = ns.Farming
		local left = F and F.MinutesToPace and F.MinutesToPace(spot.key) or 10
		if left < 10 then return string.format(T("ancora %d min qui e ti dico quanto rende", "%d more min here and I'll tell you what it pays"), left), false end
		local words = MEASURE[kind] or MEASURE.c
		return T(words[1], words[2]), false
	end
	local pace = floor(own.pace + 0.5)
	local each = (pace == 1 and ONE_AN_HOUR or AN_HOUR)[kind] or AN_HOUR.c
	local sessions = own.k == 1 and T("1 sessione", "1 session") or string.format(T("%d sessioni", "%d sessions"), own.k)
	return string.format(T("il tuo ritmo qui: %s, su %s: circa %s l'ora", "your pace here: %s, from %s: about %s an hour"),
		string.format(T(each[1], each[2]), pace), sessions, ns.Coins(hour)), true
end
local SAMPLE = { c = { "su %d uccisioni", "from %d kills" }, o = { "su %d raccolte", "from %d gatherings" }, f = { "su %d lanci", "from %d casts" } }
local PAST = { c = { " · oltre %d uccisioni al giorno: circa %s", " · past %d kills a day: about %s" },
	o = { " · oltre %d raccolte al giorno: circa %s", " · past %d gatherings a day: about %s" }, f = { " · oltre %d lanci al giorno: circa %s", " · past %d casts a day: about %s" } }

-- The way to a farm spot: a click on the chat link (where the client
-- passes addon links on) or /ac farm <n>.
W.last = {}
local linksOn = false
local function attachLinks()
	if linksOn or not (EventRegistry and EventRegistry.RegisterCallback) then return linksOn end
	local ok = pcall(EventRegistry.RegisterCallback, EventRegistry, "SetItemRef", function(_, link)
		local n = type(link) == "string" and link:match("^addon:AzerothCapital:farm:(%d+)$")
		if n then ns.Safe(W.Go, tonumber(n)) end
	end, W)
	linksOn = ok
	return linksOn
end

function W.Go(n)
	local spot = W.last[tonumber(n) or 0]
	if not spot then
		ns.Print(T("Prima scrivi /ac farm: poi /ac farm 1 ti porta al primo posto.", "Type /ac farm first: then /ac farm 1 takes you to the first spot."))
		return nil
	end
	return ns.Places and ns.Places.Go(spot.place) or nil
end

-- /ac farm, or /ac farm <n> for the way to the n-th spot.
function W.Farm(arg)
	local n = tonumber(arg)
	if n then return W.Go(n) end
	if not W.Ensure() then
		ns.Print(W.Why())
		return nil
	end
	local level = (UnitLevel and UnitLevel("player")) or 1
	local spots, left, map = W.FarmSpots(level)
	W.last = spots or {}
	local where = map and zoneName(map)
	ns.Print(string.format(T("Dove farmare al livello %d%s, ai prezzi di questa casa d'aste:", "Where to farm at level %d%s, at this auction house's prices:"),
		level, where and string.format(T(" (%s e dintorni)", " (%s and nearby)"), where) or ""))
	local priced = (ns.Scan and ns.Scan.Current and ns.Scan.Current()) or (ns.AppData and ns.AppData())
	if not priced then
		print("  " .. GREY .. T("Nessun prezzo di questa casa d'aste: contano solo le monete e i mercanti. Apri la casa d'aste per la scansione.", "No prices of this auction house: only coins and merchants count. Open the auction house to scan it.") .. "|r")
	end
	if #W.last == 0 then
		local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
		print("  " .. ((map and T("Nessun posto noto con abbastanza dati qui per il tuo livello.", "No spot known with enough data here for your level."))
			or (here and T("Il catalogo non ha dati di questa zona.", "The catalogue has no data on this zone."))
			or T("Posizione non disponibile qui.", "Position not available here.")))
	end
	local links = attachLinks()
	local measured = false
	for k, spot in ipairs(W.last) do
		local kind = spot.key:sub(1, 1)
		local u, sample = UNIT[kind] or UNIT.c, SAMPLE[kind] or SAMPLE.c
		local line = string.format("%d. %s · %s %.1f, %.1f · " .. T("circa %s %s", "about %s %s") .. " (" .. T(sample[1], sample[2]) .. ")",
			k, W.SourceText(spot.key, true) or "?", zoneName(spot.map) or "?", spot.x / 10, spot.y / 10, ns.Coins(spot.v.per_kill), T(u[1], u[2]), spot.v.kills)
		if spot.v.cap_kills then
			local past = PAST[kind] or PAST.c
			line = line .. GREY .. string.format(T(past[1], past[2]), spot.v.cap_kills, ns.Coins(spot.v.after_cap or 0)) .. "|r"
		end
		local pace, mine = W.PaceText(spot)
		measured = measured or mine
		line = line .. (mine and GOLD or GREY) .. " · " .. pace .. "|r"
		local go = T("Portami lì", "Take me there")
		if links then
			line = line .. " " .. BLUE .. "|Haddon:AzerothCapital:farm:" .. k .. "|h[" .. go .. "]|h|r"
		else
			line = line .. " " .. GREY .. string.format("(/ac farm %d: %s)", k, go:lower()) .. "|r"
		end
		print("  " .. line)
	end
	local notes = {}
	if left and left.elite > 0 then notes[#notes + 1] = string.format(T("élite e rari esclusi (%d)", "elites and rares left out (%d)"), left.elite) end
	if left and left.nodes > 0 then notes[#notes + 1] = T("nodi: l'abilità richiesta non è nota", "nodes: the skill needed is not known") end
	if measured then
		notes[#notes + 1] = T("l'oro all'ora viene dal tuo ritmo, misurato da solo nelle tue sessioni (almeno 10 minuti attivi)", "gold an hour comes from your own pace, measured by itself in your sessions (10 active minutes at least)")
	else
		notes[#notes + 1] = T("l'oro all'ora si dirà quando il tuo ritmo sarà misurato: uccidi, raccogli o pesca qui almeno 10 minuti e la sessione si registra da sola", "gold an hour comes once your own pace is measured: kill, gather or fish here for 10 minutes at least and the session records itself")
	end
	print("  " .. GREY .. table.concat(notes, "; ") .. ".|r")
	print("  " .. GREY .. W.CreditLine() .. "|r")
	return W.last
end

-- ---------------------------------------------------------------- credit

function W.CreditLine()
	return T(W.CREDIT[1], W.CREDIT[2])
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- What the self-test's notes say of the catalogue: its builds and date
-- when loaded.
function W.Status()
	if data then
		return string.format("world pack: loaded, build %s (%s builds from %s), collected up to %s; %d merchants, %d items with sources, %d zones to farm",
			tostring(data.build), tostring(data.builds), tostring(data.oldest), tostring(data.collected), count(data.V), count(data.S), count(data.F))
	end
	local state = W.state or W.Installed()
	if state == "installed" then return "world pack: installed, loads at first use" end
	local probe = state ~= "unreadable" and W.Probe() or ""
	return "world pack: " .. state .. (probe ~= "" and ("; " .. probe) or "")
end

-- The app's world catalogue (AppData's `world`: { v = build, at = day })
-- when it is newer than the pack loaded: its build and day, else nil.
function W.AppNewer()
	local d = ns.AppData and ns.AppData()
	local w = d and type(d.world) == "table" and d.world
	if not (data and w and type(w.v) == "string" and type(w.at) == "string") then return nil end
	local newer = ns.Resale and ns.Resale.CompareBuilds(w.v, data.build) > 0
	if newer or w.at > tostring(data.collected) then return w.v, w.at end
	return nil
end

-- «, l'app ne ha uno più recente (fino al 2026-12-12)», or "".
local function appNewerText()
	local _, at = W.AppNewer()
	if not at then return "" end
	return string.format(T("; l'app ne ha uno più recente (dati fino al %s): aggiorna l'addon", "; the app holds a newer one (data up to %s): update the addon"), ns.Plain(at))
end

-- The self-test's row: { n, ok, x }.
function W.SelftestRow()
	local label = T("Catalogo del mondo (Efficient Games)", "World catalogue (Efficient Games)")
	if data then
		return { n = label, ok = true, x = string.format(T("caricato: build %s, dati fino al %s", "loaded: build %s, data up to %s"), tostring(data.build), tostring(data.collected)) .. appNewerText() }
	end
	local state = W.state or W.Installed()
	if state == "installed" or state == "combat" then
		return { n = label, ok = true, x = T("installato, si carica al primo uso", "installed, loads at first use") }
	end
	if state == "unreadable" then
		return { n = label, ok = false, x = T("spento: manca C_AddOns.LoadAddOn", "off: missing C_AddOns.LoadAddOn") }
	end
	return { n = label, ok = false, x = W.Why(state) }
end

-- /ac about: what the addon is and where its data comes from.
function W.About()
	ns.Print(string.format("Azeroth Capital %s · %s", tostring(ns.version), ns.APP_URL))
	print("  " .. T("Prezzi: la tua scansione della casa d'aste, l'app desktop (facoltativa) o Auctionator.", "Prices: your scan of the auction house, the desktop app (optional) or Auctionator."))
	local pack = ns.Pack and ns.Pack.CreditLine()
	if pack then print("  " .. pack .. ".") end
	print("  " .. W.CreditLine() .. ".")
	print("  " .. GREY .. "Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0. "
		.. T("I contenuti del gioco appartengono a Blizzard Entertainment.", "Game content belongs to Blizzard Entertainment.") .. "|r")
	if data then
		print("  " .. GREY .. string.format(T("Catalogo: build %s, dati fino al %s", "Catalogue: build %s, data up to %s"), tostring(data.build), tostring(data.collected)) .. appNewerText() .. ".|r")
	end
end

-- ---------------------------------------------------------------- attach

if N then
	N.Define("world:unit", { "Tooltip delle creature: quanto vale un'uccisione", "Creature tooltip: what a kill is worth" },
		{ "si aggancia all'accesso", "attaches at login" })
end

function W.Attach()
	if not N then return end
	N.Try("world:unit", function()
		if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
			-- (The game lays the tooltip out and shows it right after.)
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, d) ns.Safe(W.OnUnit, tooltip, d) end)
			return true
		end
		if GameTooltip and GameTooltip.HookScript then
			GameTooltip:HookScript("OnTooltipSetUnit", function(tooltip)
				ns.Safe(W.OnUnit, tooltip)
				tooltip:Show()
			end)
			return true
		end
		return false, "TooltipDataProcessor (Unit), GameTooltip"
	end)
end

ns.On("PLAYER_LOGIN", function() W.Attach() end)
-- A load put off by combat is tried again after it.
ns.On("PLAYER_REGEN_ENABLED", function()
	if W.state == "combat" then W.state = nil end
end)
