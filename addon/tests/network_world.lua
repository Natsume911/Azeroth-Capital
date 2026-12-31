-- A small world for the tests of the crafters' network: several copies of
-- the addon talk through a stand-in of the game's hidden channel (its
-- limits, its rooms, its result codes, a channel that does not answer), each
-- with its own data and its own clockwork. Used by test_network.lua and
-- test_orders.lua.

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function eq(a, b, msg) check(a == b, msg .. " (" .. tostring(a) .. " / " .. tostring(b) .. ")") end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
eq(#mock.addonSent, 0, "at login, off: nothing sent (the version notice aside, alone)")

local VEST, REAPER, POTION = 18456, 16994, 2330
local NAMES = { [VEST] = "Truefaith Vestments", [REAPER] = "Arcanite Reaper", [POTION] = "Minor Healing Potion" }
local MAKES = { [VEST] = "tailoring", [REAPER] = "blacksmithing", [POTION] = "alchemy" }
local SHOWN = { alchemy = "Alchemy", blacksmithing = "Blacksmithing", tailoring = "Tailoring", enchanting = "Enchanting" }

-- ------------------------------------------------------------ the world

local W = {}
local function newWorld()
	for k in pairs(W) do W[k] = nil end
	for k, v in pairs({ now = 1000, timers = {}, clients = {}, sent = {}, order = 0, limit = true, custom = true, broken = {}, system = {} }) do W[k] = v end
	math.randomseed(7)
end
local EPOCH = 1765000000

local function at(seconds, fn)
	W.order = W.order + 1
	W.timers[#W.timers + 1] = { at = W.now + seconds, n = W.order, fn = fn }
end
-- Runs the clock for so many seconds.
local function run(seconds)
	local stop = W.now + seconds
	while true do
		local k
		for i, t in ipairs(W.timers) do
			if t.at <= stop and (not k or t.at < W.timers[k].at or t.at == W.timers[k].at and t.n < W.timers[k].n) then k = i end
		end
		if not k then break end
		local t = table.remove(W.timers, k)
		W.now = math.max(W.now, t.at)
		mock.now = EPOCH + math.floor(W.now)
		t.fn()
	end
	W.now = stop
	mock.now = EPOCH + math.floor(W.now)
end

local R = { Success = 0, InvalidPrefix = 1, InvalidMessage = 2, AddonMessageThrottle = 3, InvalidChatType = 4, NotInGroup = 5, TargetRequired = 6,
	InvalidChannel = 7, ChannelThrottle = 8, GeneralError = 9, NotInGuild = 10, AddOnMessageLockdown = 11, TargetOffline = 12 }

local function deliver(to, prefix, text, chat, from)
	at(0.1, function()
		if to.online and not to.away and not to.deaf and to.registered[prefix] then to.N.Heard(prefix, text, chat, from.name) end
	end)
end

-- The game's SendAddonMessage for a client.
local function sendFor(c)
	return function(prefix, text, chat, target)
		assert(#prefix <= 16 and #text <= 255 and not text:find("[|%c]"), "a message the game takes")
		if not c.registered[prefix] then return R.InvalidPrefix end
		if W.refuse == chat then return R.GeneralError end
		if W.limit then
			c.tokens = math.min(10, c.tokens + (W.now - c.tokenAt))
			c.tokenAt = W.now
			if c.tokens < 1 then
				c.throttled = c.throttled + 1
				return R.AddonMessageThrottle
			end
			c.tokens = c.tokens - 1
		end
		W.sent[#W.sent + 1] = { from = c.name, text = text, chat = chat, target = target, at = W.now }
		c.sent = c.sent + 1
		if chat == "CHANNEL" then
			local name = c.channels[target]
			if not name then return R.InvalidChannel end
			for _, o in ipairs(W.clients) do
				if o.numbers[name] and o.room == c.room and not W.broken[name] then deliver(o, prefix, text, chat, c) end
			end
			return R.Success
		elseif chat == "GUILD" then
			if not c.guild then return R.NotInGuild end
			for _, o in ipairs(W.clients) do if o.guild == c.guild then deliver(o, prefix, text, chat, c) end end
			return R.Success
		elseif chat == "WHISPER" then
			for _, o in ipairs(W.clients) do
				if o.name == target and o.online and not o.away then
					deliver(o, prefix, text, chat, c)
					return R.Success
				end
			end
			W.system[#W.system + 1] = target
			-- (The game's line, in two chat windows.)
			at(0.2, function()
				local line = "No player named '" .. target .. "' is currently playing."
				if c.filter then c.held = { c.filter(nil, "CHAT_MSG_SYSTEM", line) == true, c.filter(nil, "CHAT_MSG_SYSTEM", line) == true } end
			end)
			return c.oldClient and R.Success or R.TargetOffline
		end
		return R.InvalidChatType
	end
end

local ZONES = { [1453] = "Stormwind City", [1455] = "Ironforge" }

-- A player with the addon: { name, guild, room, profs = { slug = skill },
-- recipes = { spell… }, before = true (on since before the page asked by
-- itself) }. (`online` = false: the game closed; `away` =
-- true: out of reach for a while, with its clockwork going on; `deaf` =
-- true: what is sent to it is lost, and the sender does not know.)
local function player(name, o)
	o = o or {}
	local c = { name = name, guild = o.guild, room = o.room or 1, online = true, registered = {}, channels = {}, numbers = {}, tokens = 10, tokenAt = W.now,
		sent = 0, throttled = 0, notes = {}, on = {}, ignored = {}, locked = false, oldClient = o.oldClient }
	W.clients[#W.clients + 1] = c
	local guid = "Player-1-" .. name:gsub("%W", "")
	local professions, recipes = {}, {}
	for slug, skill in pairs(o.profs or {}) do professions[#professions + 1] = { name = SHOWN[slug], rank = skill } end
	for _, spell in ipairs(o.recipes or {}) do recipes[spell] = true end
	local first, surname = name:match("^(%S+) (%S+)$")
	c.db = { settings = { network = o.on ~= false and true or nil, networkLook = o.on ~= false and not o.before and true or nil }, characters = { [guid] = { name = first or name, surname = surname, professions = professions, recipes = recipes, faction = "Alliance" } }, schematics = {} }
	for spell, n in pairs(NAMES) do c.db.schematics[spell] = { name = n, r = { { 1, 1 } }, p = SHOWN[MAKES[spell]] } end
	local env = setmetatable({
		UnitGUID = function() return guid end,
		UnitName = function(unit) if unit == "player" or unit == nil then return first or name, surname end end,
		C_Map = { GetBestMapForUnit = function() return c.map end, GetMapInfo = function(id) return ZONES[id] and { name = ZONES[id] } or nil end },
		IsInInstance = function() return c.inside == true end,
		GetTime = function() return W.now end,
		IsInGuild = function() return c.guild ~= nil end,
		IsInGroup = function() return false end,
		IsInRaid = function() return false end,
		Ambiguate = function(x) return (x:gsub("%-Our Realm$", "")) end,
		GetChannelList = function() return 1, "General", false end,
		GetChannelName = function(x) return c.numbers[x] or 0, x end,
		JoinTemporaryChannel = function(x)
			c.joined = (c.joined or 0) + 1
			-- (Locked with a password: the game asks for it in a window.)
			if W.password and W.password[x] then
				return at(0.5, function()
					c.popup = x
					c.asked = (c.asked or 0) + 1
					if c.on.CHANNEL_PASSWORD_REQUEST then c.on.CHANNEL_PASSWORD_REQUEST(nil, x) end
				end)
			end
			if not W.custom or W.locked == x then return end
			at(W.joinDelay or 1, function() local n = #c.channels + 1 c.channels[n], c.numbers[x] = x, n end)
		end,
		LeaveChannelByName = function(x) if c.numbers[x] then c.channels[c.numbers[x]] = false c.numbers[x] = nil end end,
		C_ChatInfo = { SendAddonMessage = sendFor(c), RegisterAddonMessagePrefix = function(p) c.registered[p] = true return true end },
		StaticPopup_Hide = function(which, data) if which == "CHAT_CHANNEL_PASSWORD" and data == c.popup then c.popup = nil end end,
		C_FriendList = { IsIgnored = function(x) return c.ignored[x] == true end },
		C_Timer = { After = function(s, f) at(s, function() if c.online then f() end end) end,
			NewTicker = function(s, f)
				local function tick() if c.online then f() end at(s, tick) end
				at(s, tick)
				return { Cancel = function() end }
			end },
		Enum = { SendAddonMessageResult = R },
		ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing.",
		ChatFrame_AddMessageEventFilter = function(_, f) c.filter = f end,
	}, { __index = _G })
	-- Its own namespace over the loaded addon's: its data, events, notices.
	local services = setmetatable({ Blocked = function() return c.locked and "chat" or nil end, OpenWhisper = function(to, text) c.box = { to = to, text = text } return true end }, { __index = ns.Services })
	local own = setmetatable({ db = c.db, Services = services, News = false, ArtisansUI = false, OrdersUI = false, Terminal = false, PlayerPosition = function() return c.map, c.x, c.y end,
		On = function(event, f)
			local before = c.on[event]
			c.on[event] = before and function(...)
				before(...)
				f(...)
			end or f
		end,
		Notify = function(kind, text, x) c.notes[#c.notes + 1] = { kind = kind, text = text, key = x and x.key } end,
		Debounce = function(_, _, f) f() end,
		ProfessionSlug = function(n) for slug, s in pairs(SHOWN) do if s == n then return slug end end end,
		Safe = function(f, ...)
			local ok, err = pcall(f, ...)
			if not ok then check(false, name .. ": " .. tostring(err)) end
		end }, { __index = ns })
	if o.old then own.Orders = false end -- (0.22: no orders)
	-- (Rivals: which names are characters of its own account.)
	for _, path in ipairs(o.old and { "Rivals", "Artisans", "Network" } or { "Rivals", "Artisans", "Network", "Orders" }) do
		local chunk = setfenv(assert(loadfile("../AzerothCapital/" .. path .. ".lua")), env)
		chunk("AzerothCapital", own)
	end
	c.ns, c.A, c.N, c.O = own, own.Artisans, own.Network, own.Orders
	if c.on.PLAYER_LOGIN then c.on.PLAYER_LOGIN() end
	return c
end
local function E(spell) return { spell = spell, name = NAMES[spell], slug = MAKES[spell] } end
local function names(list) local o = {} for _, x in ipairs(list) do o[#o + 1] = x.name end return table.concat(o, ", ") end
local function count(text) local n = 0 for _, m in ipairs(W.sent) do if m.text:find(text) then n = n + 1 end end return n end


return { mock = mock, ns = ns, W = W, newWorld = newWorld, at = at, run = run, player = player, check = check, eq = eq, has = has, E = E, names = names, count = count,
	NAMES = NAMES, MAKES = MAKES, sendFor = sendFor, R = R, VEST = VEST, REAPER = REAPER, POTION = POTION, EPOCH = EPOCH,
	finish = function(what)
		io.write(string.format("%s tests: %d passed, %d failed\n", what, passed, failures))
		os.exit(failures == 0 and 0 or 1)
	end }
