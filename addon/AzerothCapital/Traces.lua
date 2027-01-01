-- Azeroth Capital — every piece of the game this addon touches, found by
-- looking, not from a list: part of the full check (/ac check,
-- Checkup.lua).
--
-- The client remembers which addon wrote each field of its tables, and
-- holds what the game does after reading one of them to be that addon's
-- doing (Clean.lua). R.Walk goes through all that the game's tables hold,
-- field by field, and lists those this addon wrote: its own globals (which
-- carry its name) apart from what it left in the game's own windows, and
-- how many the other addons wrote. R.Left does the same on one window of
-- the game a while after its first visit of the session.
--
-- Reading writes nothing and marks nothing: each table is gone through
-- with next, no method of the game's is called but those that say a
-- frame's name and its children. What other addons made is not entered.
--
-- It cannot see: what the game keeps in its functions' own variables,
-- fields under a number (the client answers for names alone), and who
-- watches a function: the addon's own hooks are noted as they are made
-- (ns.HookGame, Core.lua).

local _, ns = ...
local R = { TABLES = 500000, STATION = 6000, MOST = 120 }
ns.Traces = R

-- Names that are this addon's, wherever they are: globals, windows, slash
-- commands, key bindings.
function R.Ours(text)
	text = tostring(text):lower()
	return text:find("azeroth", 1, true) ~= nil or text == "/ac"
end

-- Never entered from one window: everything hangs from them.
local function roots()
	local out = {}
	for _, t in ipairs({ _G, UIParent or false, WorldFrame or false, GameTooltip or false, }) do if t then out[t] = true end end
	return out
end

local function frameName(t)
	local ok, name = pcall(function()
		local get = type(rawget(t, 0)) == "userdata" and t.GetName
		return type(get) == "function" and get(t) or nil
	end)
	return ok and type(name) == "string" and name or nil
end

local function children(t)
	if type(rawget(t, 0)) ~= "userdata" then return nil end
	local get = t.GetChildren
	if type(get) ~= "function" or type(t.IsForbidden) == "function" and t:IsForbidden() then return nil end
	return { get(t) }
end

-- The names of a table's fields, all at once into `keys`; returns how many.
-- (Gone through field by field over many frames, one that another addon
-- changes meanwhile would stop half way, or skip some unseen.)
local function fields(t, keys)
	local n = 0
	for k in next, t do
		n = n + 1
		keys[n] = k
	end
	return n
end

-- Goes through what hangs from `from` ({ name = table }, all of the game's
-- tables when nil): { fields, tables, mine = { { path }, … } (the fields
-- of the game's tables this addon wrote; with a second value, a table all
-- its own, and how many fields it has), frames = the same for its own
-- frames in the game's windows, own (its own names, a count), others =
-- { addon = count }, cut (stopped at R.TABLES or `most`), failed (tables
-- that could not be read) }. nil when the client does not say who wrote a
-- field. `pause` between pieces.
function R.Walk(from, pause, most)
	if type(issecurevariable) ~= "function" then return nil end
	local me, who, step = ns.name, issecurevariable, pause or function() end
	local out = { fields = 0, tables = 0, mine = {}, frames = {}, own = 0, others = {}, cut = false, failed = 0 }
	-- The tables still to look at, each with the one it was found in and
	-- its key there: a path is put together only for what is told.
	local queue, parent, key, seen, last, at = {}, {}, {}, {}, 0, 0
	most = most or R.TABLES
	local function add(t, p, k)
		if seen[t] then return end
		seen[t] = true
		if last >= most then out.cut = true return end
		last = last + 1
		queue[last], parent[last], key[last] = t, p, k
	end
	local function path(i, k)
		local parts = { k }
		while i and i > 0 do
			local name = frameName(queue[i])
			-- (Of the globals' own table there is nothing to say.)
			if name or key[i] then table.insert(parts, 1, name or key[i]) end
			if name then break end
			i = parent[i]
		end
		for n, p in ipairs(parts) do parts[n] = tostring(p) end
		return (table.concat(parts, "."):gsub("%.([%[:])", "%1"))
	end
	if from then
		seen = roots()
		for name, t in pairs(from) do add(t, 0, name) end
	else
		add(_G, 0, nil)
		key[1] = nil
	end
	local since, top, keys = 0, not from, {}
	while at < last do
		at = at + 1
		local t = queue[at]
		local found, named, written = {}, 0, 0
		-- (A window of the addon's, in one of the game's.)
		local name = frameName(t)
		local mine = name ~= nil and R.Ours(name)
		if mine then out.frames[#out.frames + 1] = { path(parent[at], name) } end
		local open = not mine and not (issecrettable and issecrettable(t) or canaccesstable and not canaccesstable(t))
		local n = 0
		if open then
			local ok, count = pcall(fields, t, keys)
			if ok then n = count else out.failed = out.failed + 1 end
		end
		since = since + 1
		for i = 1, n do
			local k = keys[i]
			local v = rawget(t, k)
			out.fields, since = out.fields + 1, since + 1
			local told, clean, addon = true, true
			if type(k) == "string" then
				named = named + 1
				told, clean, addon = pcall(who, t, k)
				if told and not clean then
					written = written + 1
					if addon == me then
						if R.Ours(k) then out.own = out.own + 1 else found[#found + 1] = k end
					else
						addon = type(addon) == "string" and addon or "?"
						out.others[addon] = (out.others[addon] or 0) + 1
					end
				end
			elseif type(k) == "table" and not ns.Secret(k) then
				add(k, at, "[key]")
			end
			if told and clean and type(v) == "table" and not ns.Secret(v) then add(v, at, type(k) == "string" and k or type(k) == "number" and "[" .. k .. "]" or "[?]") end
			if since >= 400 then
				since = 0
				step(nil, "traces")
			end
		end
		if since >= 400 then
			since = 0
			step(nil, "traces")
		end
		-- (All of its fields: the addon made it.)
		local game = top and at == 1
		if #found > 0 and #found == named and not game then
			local list = name == nil and type(rawget(t, 0)) == "userdata" and out.frames or out.mine
			list[#list + 1] = { path(parent[at], name or key[at]), named }
		elseif #found > 0 then
			table.sort(found)
			for _, k2 in ipairs(found) do out.mine[#out.mine + 1] = { game and k2 or path(at, k2) } end
		end
		if open and (named == 0 or written < named) then
			local got, list = pcall(children, t)
			for i, c in ipairs(got and list or {}) do if not ns.Secret(c) and type(c) == "table" then add(c, at, ":" .. i) end end
		end
	end
	out.tables = last
	return out
end

-- Fields that weigh: the game reads them on its way to what it keeps for
-- itself (an item used from the bags, a bank tab, the next opening of the
-- auction house: Clean.lua), or they tell what ran in the addon's name.
R.WEIGH = { "bankType", "bagID", "displayMode", "itemLocation", "currentRecipeInfo", "durationIndex", "currentValue", "selectedTab", "size", "bagsShown", "ignoreInLayout", }

-- The fields found, in words: those that weigh first, at most R.MOST, as
-- many again counted.
function R.Say(list)
	local lines, seen, weighs = {}, {}, {}
	for n, k in ipairs(R.WEIGH) do weighs[k] = n end
	for _, m in ipairs(list) do
		-- (Ten rows of one list are one line, and the ten buttons of one
		-- window: MerchantItem#ItemButton.)
		local text = (m[1]:gsub("%[%d+%]", "[n]"):gsub(":%d+", ":n"):gsub("%d+", "#")) .. (m[2] and " (made by the addon)" or "")
		if seen[text] then
			seen[text].n = seen[text].n + 1
		else
			seen[text] = { text = text, n = 1, at = #lines + 1, first = weighs[m[1]:match("([%w_]+)$") or ""] or 99 }
			lines[#lines + 1] = seen[text]
		end
	end
	table.sort(lines, function(a, b)
		if a.first ~= b.first then return a.first < b.first end
		return a.at < b.at
	end)
	local out = {}
	for i, l in ipairs(lines) do
		if i > R.MOST then out[#out + 1] = string.format("and %d more", #lines - R.MOST) break end
		out[#out + 1] = l.text .. (l.n > 1 and (" x" .. l.n) or "")
	end
	return out
end

-- ------------------------------------------------------ after a visit

-- What the addon leaves in a window of the game after a visit, once a
-- session: a few seconds after it closed (Clean.lua has cleaned by then),
-- in the frames after, never in a fight. `R.left[key]` = the lines.
R.left, R.WAIT = {}, 6
local asked = {}
function R.Left(station)
	if asked[station.key] or type(issecurevariable) ~= "function" or not (C_Timer and C_Timer.After) then return end
	asked[station.key] = true
	C_Timer.After(R.WAIT, function()
		-- (Open again: after the next visit.)
		if ns.Trail.open[station.key] then asked[station.key] = nil return end
		local from, any = {}, false
		for _, name in ipairs(station.frames) do if type(_G[name]) == "table" then from[name], any = _G[name], true end end
		if not any then return end
		ns.Later("check", function(pause)
			local found = R.Walk(from, pause, R.STATION)
			R.left[station.key] = found and R.Say(found.mine) or nil
		end)
	end)
end
