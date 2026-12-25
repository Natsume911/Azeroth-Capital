-- The crafters' network (Network.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_network.lua
--
-- Several copies of the addon talk through a stand-in of the game's hidden
-- channel (its limits, its rooms, its result codes, a channel that does not
-- answer), each with its own data and its own clockwork. Off, not one
-- message leaves; on, only numbers do; what comes malformed, too often, from
-- somebody ignored or in place of somebody else changes nothing.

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

local W
local function newWorld()
	W = { now = 1000, timers = {}, clients = {}, sent = {}, order = 0, limit = true, custom = true, broken = {}, system = {} }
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
		if to.online and to.registered[prefix] then to.N.Heard(prefix, text, chat, from.name) end
	end)
end

-- The game's SendAddonMessage for a client.
local function sendFor(c)
	return function(prefix, text, chat, target)
		assert(#prefix <= 16 and #text <= 255 and not text:find("[|%c]"), "a message the game takes")
		if not c.registered[prefix] then return R.InvalidPrefix end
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
				if o.name == target and o.online then
					deliver(o, prefix, text, chat, c)
					return R.Success
				end
			end
			W.system[#W.system + 1] = target
			return c.oldClient and R.Success or R.TargetOffline
		end
		return R.InvalidChatType
	end
end

local ART = assert(loadfile("../AzerothCapital/Artisans.lua"))
local NET = assert(loadfile("../AzerothCapital/Network.lua"))
assert(ART and NET)

-- A player with the addon: { name, guild, room, profs = { slug = skill },
-- recipes = { spell… } }.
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
	c.db = { settings = { network = o.on ~= false and true or nil }, characters = { [guid] = { name = first or name, surname = surname, professions = professions, recipes = recipes, faction = "Alliance" } }, schematics = {} }
	for spell, n in pairs(NAMES) do c.db.schematics[spell] = { name = n, r = { { 1, 1 } }, p = SHOWN[MAKES[spell]] } end
	local env = setmetatable({
		UnitGUID = function() return guid end,
		UnitName = function() return first or name end,
		GetTime = function() return W.now end,
		IsInGuild = function() return c.guild ~= nil end,
		IsInGroup = function() return false end,
		IsInRaid = function() return false end,
		Ambiguate = function(x) return x end,
		GetChannelList = function() return 1, "General", false end,
		GetChannelName = function(x) return c.numbers[x] or 0, x end,
		JoinTemporaryChannel = function(x)
			c.joined = (c.joined or 0) + 1
			if not W.custom or W.locked == x then return end
			at(1, function() local n = #c.channels + 1 c.channels[n], c.numbers[x] = x, n end)
		end,
		LeaveChannelByName = function(x) if c.numbers[x] then c.channels[c.numbers[x]] = false c.numbers[x] = nil end end,
		C_ChatInfo = { SendAddonMessage = sendFor(c), RegisterAddonMessagePrefix = function(p) c.registered[p] = true return true end },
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
	local own = setmetatable({ db = c.db, Services = services, News = false, ArtisansUI = false, Terminal = false,
		On = function(event, f) c.on[event] = f end,
		Notify = function(kind, text, x) c.notes[#c.notes + 1] = { kind = kind, text = text, key = x and x.key } end,
		Debounce = function(_, _, f) f() end,
		ProfessionSlug = function(n) for slug, s in pairs(SHOWN) do if s == n then return slug end end end,
		Safe = function(f, ...)
			local ok, err = pcall(f, ...)
			if not ok then check(false, name .. ": " .. tostring(err)) end
		end }, { __index = ns })
	for _, path in ipairs({ "Artisans", "Network" }) do
		local chunk = setfenv(assert(loadfile("../AzerothCapital/" .. path .. ".lua")), env)
		chunk("AzerothCapital", own)
	end
	c.ns, c.A, c.N = own, own.Artisans, own.Network
	if c.on.PLAYER_LOGIN then c.on.PLAYER_LOGIN() end
	return c
end
local function E(spell) return { spell = spell, name = NAMES[spell], slug = MAKES[spell] } end
local function names(list) local o = {} for _, x in ipairs(list) do o[#o + 1] = x.name end return table.concat(o, ", ") end
local function count(text) local n = 0 for _, m in ipairs(W.sent) do if m.text:find(text) then n = n + 1 end end return n end

-- ------------------------------------------------------- off, by default

newWorld()
do
	local off = player("Quiet Player", { on = false, guild = "G", profs = { tailoring = 300 }, recipes = { VEST } })
	local on = player("Open Player", { guild = "G", profs = { blacksmithing = 250 }, recipes = { REAPER } })
	run(120)
	check(off.N.state == "off" and off.sent == 0 and not off.joined and next(off.registered) == nil and not off.filter, "off: nothing sent, joined, registered or filtered")
	on.N.Ask(E(VEST))
	run(60)
	-- (Even a message that reached it says nothing.)
	off.N.Heard("AzCapNet", "1Q1;18456", "GUILD", "Open Player")
	eq(off.N.stats.heard, 0, "off: nothing listened to")
	eq(#off.A.Asks() + off.A.Count(), 0, "off: nothing kept")
	check(off.N.Ask(E(REAPER)) == nil and off.sent == 0, "off: no question leaves")
	eq(on.N.Count(), 0, "who is off is not seen")
	local title, label, text = off.N.Card()
	check(has(title, "off") and label == "Turn on" and has(text, "Those who have it on see your name"), "its card says what is shared before it is turned on")
	check(off.N.Press() == true and off.db.settings.network == true, "its button turns it on")
	run(60)
	eq(off.N.state, "channel", "and it connects")
	check(on.N.Online("Quiet Player") and off.N.Online("Open Player"), "they see each other")
	check(off.N.Press() == false and off.db.settings.network == nil, "the button turns it off")
	run(5)
	check(not on.N.Online("Quiet Player"), "the others are told at once")
	local sent = off.sent
	run(3600)
	eq(off.sent, sent, "off again: nothing more in an hour")
	check(next(off.N.heard) == nil and not off.numbers.AzCapNet, "nobody remembered, the channel left")
	off.N.SetOn(true)
	run(60)
	off.A.SetOn(false)
	check(not off.N.On() and off.db.settings.network == nil, "the crafter book off turns the network off")
	off.N.SetOn(true)
	check(off.A.On(), "and the network on turns the book on")
end

-- --------------------------------------------- the question, the answers

newWorld()
do
	local buyer = player("Asks Around", {})
	local tailor = player("Sews Well", { profs = { tailoring = 300, enchanting = 285 }, recipes = { VEST } })
	local novice = player("Sews Little", { profs = { tailoring = 120 } })
	local smith = player("Hammers Hard", { profs = { blacksmithing = 300 }, recipes = { REAPER } })
	run(90)
	for _, c in ipairs(W.clients) do eq(c.N.state, "channel", c.name .. " is on the hidden channel") end
	eq(buyer.N.Count(), 3, "three online")
	eq(names(buyer.A.For(E(VEST))), "Sews Little, Sews Well", "two tailors, neither sure yet")
	check(buyer.A.For(E(VEST))[1].online, "online")
	eq(tailor.N.Mine(), "e285,t300", "the professions as they travel")
	local q, new = buyer.N.Ask(E(VEST))
	check(q and new, "asked")
	run(10)
	eq(names(buyer.A.For(E(VEST))), "Sews Well, Sews Little", "the tailor who can comes first")
	check(buyer.A.For(E(VEST))[1].sure and not buyer.A.For(E(VEST))[2].sure, "sure")
	eq(select(2, buyer.N.Asked(VEST)), 1, "one answer")
	eq(#buyer.notes, 1, "said once")
	check(has(buyer.notes[1].text, "Sews Well is online and can make Truefaith Vestments"), "who and what: " .. tostring(buyer.notes[1].text))
	eq(#tailor.A.Asks(), 1, "the tailor has the request")
	check(tailor.A.Asks()[1].name == "Asks Around" and tailor.A.Asks()[1].net and has(tailor.notes[1].text, "Asks Around wants Truefaith Vestments made"), "with who asks")
	tailor.A.Reply(tailor.A.Asks()[1])
	check(tailor.box and tailor.box.to == "Asks Around" and has(tailor.box.text, "Truefaith Vestments"), "the reply is written in the chat box, not sent")
	eq(#novice.A.Asks() + #smith.A.Asks(), 0, "who cannot is not bothered")
	eq(count("^1A"), 1, "only who can answers")
	local n = #W.sent
	check(select(2, buyer.N.Ask(E(VEST))) == false, "asked again at once: the same question")
	run(5)
	eq(#W.sent, n, "nothing more leaves")
	run(130)
	buyer.N.Ask(E(VEST))
	run(10)
	eq(#tailor.A.Asks(), 1, "asked again later: still one request")
	eq(select(2, buyer.N.Asked(VEST)), 1, "and one answer")
	eq(#buyer.notes, 1, "not said twice")
	-- One who comes online while the question is open.
	local late = player("Comes Later", { profs = { tailoring = 290 }, recipes = { VEST } })
	run(60)
	check(buyer.A.For(E(VEST))[1].sure and buyer.A.For(E(VEST))[2].sure and buyer.N.open[VEST].who["Comes Later"], "a crafter who comes later answers too")
	eq(#late.A.Asks(), 1, "and has the request")
	run(buyer.N.OPEN)
	check(buyer.N.Asked(VEST) == nil, "half an hour later it is closed")
	-- Every word on the wire: numbers and codes, no name, no text.
	local strange
	for _, m in ipairs(W.sent) do
		if not (m.text:match("^1H[nko];[%l%d,]*$") or m.text:match("^1Q%d+;%d+$") or m.text:match("^1A%d+;%d+;[%l%d,]*$") or m.text:match("^1E%d+$")) then strange = m.text end
		if m.text:match("^1A") and m.chat ~= "WHISPER" then strange = "answer aloud" end
	end
	check(not strange, "only numbers and codes travel: " .. tostring(strange))
	eq(#mock.chatSent, 0, "no chat line was ever sent")
	-- Who left a profession: the others learn it at the next hello.
	local mine = smith.db.characters["Player-1-HammersHard"]
	mine.professions = { { name = "Tailoring", rank = 5 } }
	run(buyer.N.Interval() + 60)
	local r = buyer.A.Book()["Hammers Hard"]
	check(r and r.p.blacksmithing == nil and r.p.tailoring == 5, "a profession left is no longer theirs")
	-- Heard a moment ago: online. Later: only seen, and never above who is.
	check(buyer.A.For(E(VEST))[1].heard ~= nil, "when they were heard")
	novice.N.Tick()
	-- Out of the game: the others are told.
	local before = #W.sent
	late.N.Bye()
	run(2)
	check(#W.sent == before + 1 and W.sent[#W.sent].text == "1Ho;" and buyer.N.Seen("Comes Later") == nil and not buyer.N.Online("Comes Later"), "who leaves the game says so, and is no longer there")
	late.online = false
	-- Leaving, back, silence.
	tailor.online = false
	run(buyer.N.Interval() * 1.5 + 200)
	check(not buyer.N.Online("Sews Well") and buyer.N.Online("Hammers Hard"), "who goes silent is no longer online; the others are")
	check(buyer.A.For(E(VEST))[1].sure, "still in the book")
end

-- ----------------------------------------- the channel that fails

newWorld()
do
	W.custom = false
	local a = player("Guild Buyer", { guild = "G" })
	local b = player("Guild Tailor", { guild = "G", profs = { tailoring = 300 }, recipes = { VEST } })
	local c = player("Lone Tailor", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(90)
	eq(a.N.state, "fallback", "no custom channel: the guild")
	check(a.N.Online("Guild Tailor") and not a.N.Online("Lone Tailor"), "the guild's copies are seen")
	check(has(select(3, a.N.Card()), "hidden channel does not answer"), "the card says so")
	a.N.Ask(E(VEST))
	run(10)
	check(a.A.For(E(VEST))[1].name == "Guild Tailor" and a.A.For(E(VEST))[1].sure, "the guild's tailor answers")
	-- One met on the network before, out of the guild: whispered.
	a.A.Note("Lone Tailor", { profs = { tailoring = 300 }, net = true })
	a.A.Note("Gone Tailor", { profs = { tailoring = 300 }, net = true })
	a.A.Note("Chat Tailor", { profs = { tailoring = 300 } })
	run(130)
	a.N.Ask(E(VEST))
	run(8)
	check(a.N.open[VEST].who["Lone Tailor"], "one met before answers a hidden whisper")
	check(c.A.Asks()[1] and c.A.Asks()[1].name == "Guild Buyer", "and has the request")
	local chat, gone = false, 0
	for _, x in ipairs(W.sent) do
		if x.target == "Chat Tailor" then chat = true end
		if x.target == "Gone Tailor" then gone = gone + 1 end
	end
	check(not chat, "never one only seen in chat: they may not have the addon")
	eq(gone, 1, "one offline is tried once")
	check(a.filter(nil, "CHAT_MSG_SYSTEM", "No player named 'Gone Tailor' is currently playing.") == true, "the game's «no player named» line of the addon's own whisper is held back")
	check(not a.filter(nil, "CHAT_MSG_SYSTEM", "No player named 'Somebody Else' is currently playing."), "nobody else's")
	run(30)
	check(not a.filter(nil, "CHAT_MSG_SYSTEM", "No player named 'Gone Tailor' is currently playing."), "nor later the player's own")
	-- The channel comes back.
	W.custom = true
	run(700)
	eq(a.N.state, "channel", "tried again every ten minutes: back on the channel")
	eq(b.N.state, "channel", "everybody")
	check(a.N.Online("Lone Tailor"), "and those out of the guild are seen")
	-- Kicked out of the channel by the player's own hand.
	a.channels[a.numbers.AzCapNet] = false
	a.numbers.AzCapNet = nil
	run(120)
	eq(a.N.state, "channel", "the channel left by hand is joined again")
end

newWorld()
do
	-- The first name is locked by somebody, the second gives nothing back.
	W.locked, W.broken.AzCapNet2 = "AzCapNet", true
	local a, b = player("Second Name", { profs = { alchemy = 1 } }), player("Second Too", {})
	run(120)
	check(a.N.state == "channel" and a.N.channel == "AzCapNet3" and b.N.channel == "AzCapNet3" and a.N.Online("Second Too"), "the next name: " .. tostring(a.N.channel))
	check(not a.numbers.AzCapNet2, "the silent one left")
end

newWorld()
do
	-- Two rooms of one channel: apart, but for the guild and who met before.
	local a = player("Room One", { guild = "G" })
	local b = player("Room Two", { guild = "G", room = 2, profs = { tailoring = 300 }, recipes = { VEST } })
	local c = player("Room Three", { room = 2, profs = { tailoring = 300 }, recipes = { VEST } })
	run(90)
	check(a.N.state == "channel" and a.N.Online("Room Two") and not a.N.Online("Room Three"), "another room: seen through the guild")
	a.A.Note("Room Three", { profs = { tailoring = 300 }, net = true })
	a.N.Ask(E(VEST))
	run(15)
	eq(a.N.open[VEST].n, 2, "both answer")
	check(#b.A.Asks() == 1 and #c.A.Asks() == 1, "both have the request")
end

-- --------------------------------------------- the game's limits, combat

newWorld()
do
	local a = player("Slow Sender", { profs = { alchemy = 300 }, recipes = { POTION } })
	run(60)
	a.locked = true
	local before = a.sent
	a.N.Ask(E(VEST))
	run(300)
	eq(a.sent, before, "in a boss fight nothing leaves")
	a.locked = false
	run(60)
	check(a.sent > before, "after it, the question does")
	a.tokens, a.tokenAt = -4, W.now
	a.N.Ask(E(REAPER))
	run(60)
	check(a.throttled > 0 and count("^1Q%d+;16994$") == 1, "put off by the game: tried again until it leaves, once")
end

-- ---------------------------------------- what is not to be believed

newWorld()
do
	local a = player("Careful One", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(60)
	a.N.Ask(E(REAPER))
	local id = a.N.open[REAPER].id
	local function hear(text, from, chat, prefix) a.N.Heard(prefix or "AzCapNet", text, chat or "CHANNEL", from or "Trick Ster") end
	for _, text in ipairs({ "", "1", "2Hn;t300", "1Hx;t300", "1Hn", "1Hn;z300", "1Hn;t3000", "1Hn;t300,", "1Hn;t300;x", "1Hn;|cffff0000t300", "1Q;18456", "1Q1;0", "1Q1;-5", "1Q1;1e9", "1Q1;99999999", "1Q99999;18456",
		"1A1;16994", "1A" .. id .. ";16994;t300;http", "1A" .. id .. ";16994;b9999", ("1Hn;" .. ("t300,"):rep(30)), "1Hn;a1,b1,c1,e1,g1,l1,t1,a1" }) do
		check(a.N.Parse(text) == nil, "not a message: " .. text:sub(1, 30))
		hear(text)
	end
	for _, x in ipairs({ 5, true, {}, function() end }) do hear(x) end
	hear(nil)
	eq(a.N.Count() + a.A.Count() + #a.A.Asks(), 0, "none of them did anything")
	hear("1A" .. id .. ";16994;b300", "Aloud Liar", "CHANNEL")
	hear("1A" .. (id % 9999 + 1) .. ";16994;b300", "Wrong Number", "WHISPER")
	hear("1A" .. id .. ";2330;b300", "Never Asked", "WHISPER")
	eq(a.N.open[REAPER].n, 0, "answers aloud, to another question or never asked for: ignored")
	hear("1Hn;t300", "Other Addon", "CHANNEL", "AzerothCapital")
	hear("1Hn;t300", "Bad|cffName", "CHANNEL")
	hear("1Hn;t300", "Careful One", "CHANNEL")
	hear("1E123456", "Echo Faker", "CHANNEL")
	eq(a.N.Count(), 0, "another prefix, a name with codes, one's own, a false echo: nobody")
	-- Ignored by the player, off their book.
	a.ignored["Rude Person"] = true
	hear("1Q5;18456", "Rude Person")
	a.A.Hide("Hidden Person")
	hear("1Q5;18456", "Hidden Person")
	hear("1Hn;t300", "Hidden Person")
	eq(#a.A.Asks() + a.N.Count(), 0, "who the player ignores or hid is not heard")
	-- A flood from one: silenced, the others still heard.
	local answers = a.N.stats.answers
	for i = 1, 500 do hear("1Q" .. (i % 9999) .. ";18456", "Floods Much") end
	check(a.N.stats.answers - answers <= a.N.FLOOD and #a.N.queue <= a.N.QUEUE, "five hundred questions from one: at most a few answered (" .. a.N.stats.answers - answers .. ")")
	eq(#a.A.Asks(), 1, "one request in the list")
	hear("1Q7;18456", "Polite Person")
	eq(#a.A.Asks(), 2, "the others are heard")
	check(#a.notes <= 2, "and few notices")
	-- A crowd: memory and the book stay small.
	for i = 1, 3000 do hear("1Hk;t" .. (i % 300), "Crowd " .. i) end
	check(a.N.Count() <= a.N.MOST and a.A.Count() <= a.A.MAX, "a crowd of three thousand: " .. a.N.Count() .. " in memory, " .. a.A.Count() .. " in the book")
	check(a.N.Interval() >= 2 * 1900, "and the hellos grow rare")
	check(#a.N.queue <= a.N.QUEUE, "the line stays short")
	-- (A crafter who answers has a place all the same.)
	run(5)
	hear("1A" .. id .. ";16994;b300", "True Smith", "WHISPER")
	check(a.A.For(E(REAPER))[1].name == "True Smith" and a.A.For(E(REAPER))[1].sure, "an answer goes in the full book")
end

-- Everybody asks at once: the player's own question leaves first, even when
-- the line is full, and what is asked of them still gets its answers after.
newWorld()
do
	local a = player("Wanted Tailor", { profs = { tailoring = 300 }, recipes = { VEST } })
	local b = player("Far Smith", { profs = { blacksmithing = 300 }, recipes = { REAPER } })
	run(60)
	for i = 1, 200 do a.N.Heard("AzCapNet", "1Q" .. i .. ";18456", "CHANNEL", "Asks " .. i) end
	eq(#a.N.queue, a.N.QUEUE, "the line is full of answers")
	local q = a.N.Ask(E(REAPER))
	check(#a.N.queue <= a.N.QUEUE, "it stays as long")
	run(8)
	eq(q.n, 1, "the player's question left first and has its answer")
	check(b.A.Asks()[1] and b.A.Asks()[1].name == "Wanted Tailor", "who can make it saw it")
	local before = a.sent
	run(120)
	check(a.sent - before > 30, "the others have their answers after: " .. a.sent - before)
end

-- Secret values (Midnight's rules) change nothing and raise nothing.
newWorld()
do
	local a = player("Reads Secrets", {})
	run(60)
	local real = ns.Secret
	ns.Secret = function(x) return x == "SECRET" end
	a.N.Heard("SECRET", "1Hn;t300", "CHANNEL", "Some One")
	a.N.Heard("AzCapNet", "SECRET", "CHANNEL", "Some One")
	a.N.Heard("AzCapNet", "1Hn;t300", "SECRET", "Some One")
	a.N.Heard("AzCapNet", "1Hn;t300", "CHANNEL", "SECRET")
	check(a.filter(nil, "CHAT_MSG_SYSTEM", "SECRET") == nil, "nor in the filter")
	ns.Secret = real
	eq(a.N.Count(), 0, "secret values: ignored")
end

-- ------------------------------------------------------ a crowded evening

newWorld()
do
	local crafters = 0
	for i = 1, 60 do
		local can = i % 6 == 0
		if can then crafters = crafters + 1 end
		player("Player N" .. i, { profs = { tailoring = 200 + i }, recipes = can and { VEST } or {} })
	end
	run(180)
	local buyer = W.clients[1]
	eq(buyer.N.Count(), 59, "sixty copies: each sees the others")
	local n = #W.sent
	buyer.N.Ask(E(VEST))
	run(40)
	eq(buyer.N.open[VEST].n, crafters, "all who can answer")
	eq(#W.sent - n, crafters + 1, "one question, one answer each")
	eq(#buyer.notes, 1, "one notice for all")
	n = #W.sent
	run(3600)
	local each = (#W.sent - n) / 60
	check(each >= 4 and each <= 8, "an hour of rest: some messages each (" .. each .. ")")
	eq(buyer.N.Count(), 59, "and still all online")
end

-- ----------------------------------------- the real addon: page and command

do
	local N, A, T, U = ns.Network, ns.Artisans, ns.Terminal, ns.ArtisansUI
	newWorld()
	GetTime = function() return W.now end
	C_Timer = { After = function(s, f) at(s, f) end, NewTicker = function(s, f)
		local function tick() f() at(s, tick) end
		at(s, tick)
		return { Cancel = function() end }
	end }
	-- The page's player, on the simulated channel with a tailor.
	local me = { name = "Page Player", room = 1, online = true, registered = {}, channels = {}, numbers = {}, tokens = 10, tokenAt = W.now, sent = 0, throttled = 0, N = N }
	W.clients[1] = me
	UnitName = function() return "Page", "Player" end
	C_ChatInfo.SendAddonMessage = sendFor(me)
	C_ChatInfo.RegisterAddonMessagePrefix = function(p) me.registered[p] = true return true end
	GetChannelList = function() return 1, "General", false end
	GetChannelName = function(x) return me.numbers[x] or 0, x end
	JoinTemporaryChannel = function(x) at(1, function() local n = #me.channels + 1 me.channels[n], me.numbers[x] = x, n end) end
	LeaveChannelByName = function(x) me.channels[me.numbers[x]], me.numbers[x] = false, nil end
	local names = C_Spell.GetSpellName
	C_Spell.GetSpellName = function(id) return NAMES[id] or names and names(id) or nil end
	A.Index = function() end
	local find = A.Find
	A.Find = function(text) if has(text:lower(), "vestments") then return { E(VEST) } end return find(text) end
	local tailor = player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } })
	tailor.online = true

	eq(N.state, "off", "the addon's own copy is off")
	local function said(cmd)
		mock.printed = {}
		ns.Command(cmd)
		return table.concat(mock.printed, "\n")
	end
	local status = said("network status")
	check(has(status, "Crafters' network: off.") and has(status, "Those who have it on"), "/ac network status: off, and what it would share: " .. status)
	check(not N.On(), "asking does not turn it on")
	U.Open("")
	local p = T.panes.crafters
	check(T.tab == "crafters" and p.netButton:IsShown() and p.netButton:GetText() == "Turn on" and has(p.net:GetText(), "Those who have it on see your name"), "the page's card, off")
	U.Choose(E(VEST))
	run(1)
	check(not p.askNet:IsShown() and p.ask:IsShown(), "off: no «Ask the network» button, the chat's is there")
	eq(me.sent, 0, "nothing sent so far")
	p.netButton:Click()
	check(N.On() and ns.db.settings.network == true, "the page's button turns it on")
	run(1)
	check(has(p.netTitle:GetText(), "connecting") and p.netButton:GetText() == "Turn off", "connecting: " .. tostring(p.netTitle:GetText()))
	run(60)
	check(has(p.netTitle:GetText(), "1 online"), "one online: " .. tostring(p.netTitle:GetText()))
	check(p.askNet:IsShown() and p.askNet:GetText() == "Ask the network", "and its question's button")
	local function first() local b = p.crafters.rows[1] return b.left and b.left:GetText() or b.text and b.text:GetText() or "" end
	p.askNet:Click()
	run(1)
	eq(p.askNet:GetText(), "Asked", "asked")
	run(10)
	eq(p.askNet:GetText(), "Answers: 1", "one answer")
	local lines = U.CrafterLines(10)
	check(has(lines[1][1], "Sews Well") and has(lines[1][1], "can make it") and has(lines[1][2], "has answered"), "the tailor first, sure and has answered: " .. tostring(lines[1][1]))
	check(#tailor.A.Asks() == 1, "the tailor has the request")
	-- Who answers and then leaves the game is not there any more.
	check(N.Answered("Sews Well", 18456) ~= nil, "answered a moment ago")
	local kept = N.heard["Sews Well"]
	N.heard["Sews Well"] = nil
	check(N.Answered("Sews Well", 18456) == nil, "answered and left: not said to be there")
	N.heard["Sews Well"] = kept
	-- Ten minutes later the answer is old and nothing was heard since: not
	-- said to be online, but when they were heard.
	tailor.online = false
	run(700)
	lines = U.CrafterLines(10)
	check(lines[1][2] == "11 min ago" and has(lines[1][4][3], "Heard on the network: 11 min ago") and has(lines[1][4][3], "Maybe still online"), "heard, not promised: " .. tostring(lines[1][2]) .. " " .. tostring(lines[1][4][3]))
	check(has(p.netTitle:GetText(), "about 1 online"), "the count is an about")
	run(400)
	U.Refresh()
	check(has(p.netTitle:GetText(), "nobody else online"), "and then nobody: " .. tostring(p.netTitle:GetText()))
	-- Off by the command; the option says the same.
	check(has(said("network off"), "network: off") and not N.On() and ns.db.settings.network == nil, "/ac network off")
	run(1)
	check(not p.askNet:IsShown() and p.netButton:GetText() == "Turn on", "the page follows")
	local sent = me.sent
	run(3000)
	eq(me.sent, sent, "and nothing leaves")
	check(first() ~= nil, "the list drawn")
end

io.write(string.format("network tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
