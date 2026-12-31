-- Azeroth Capital — the crafters' network: the copies of the addon find
-- each other on the game's hidden addon channel, so that who looks for a
-- craft hears at once who is online and can make it. Off until the player
-- turns it on (its card in Services › Crafters, /ac network on), and off
-- it sends nothing, listens to nothing and joins nothing.
--
-- What travels, numbers and one letter codes only (never a free text, and
-- none is ever shown):
--   1H<n|k|o>;<list>        hello: just arrived, still here, going; the
--                           professions as letters with the skill («t300,e285»)
--   1Q<id>;<spell>          who can make this recipe?
--   1A<id>;<spell>;<list>   I can (whispered to who asked, nobody else)
--   1E<number>              one's own echo: does the hidden channel work?
-- and, from one player to one other, on their clicks, the orders: 1O, 1Y,
-- 1P, 1R, 1S (Orders.lua says them; the zone the player is in travels only
-- there). A copy that does not know a letter leaves the message alone.
-- The name is the one the game puts on the message: none is written in it,
-- none is passed on.
--
-- How it travels: a hidden channel joined after the game's own (its own
-- echo proves it works), the guild and the group; and a whisper, also
-- hidden, to the crafters met on the network before. If the channel does
-- not answer, the others still work, and it is tried again later.
--
-- What it cannot be: secret or certain. The channel is open like Trade:
-- whoever joins it reads it, and a modified copy may say what it likes. So
-- nothing said here is taken as proof, one player can take only a little
-- of the list and of the line, and what people type in the channel by hand
-- goes in the window that shows it (OrdersUI.lua) and nowhere else: not in
-- the crafter book, not in the requests (N.OwnChannel).
--
-- Its answers go in the crafter book (Artisans.lua), its questions to the
-- account in the book's requests. What is heard here is kept in memory.

local _, ns = ...
local N = {}
ns.Network = N

local floor, max, min = math.floor, math.max, math.min

N.PREFIX = "AzCapNet"
N.PROTO = "1"
-- The channel's names, tried in this order (one can be locked by whoever
-- opened it first).
N.NAMES = { "AzCapNet", "AzCapNet2", "AzCapNet3" }
N.LOGIN, N.JOIN, N.ECHO, N.RETRY = 12, 3, 10, 600 -- seconds: before joining, for the join (three times), for the echo, before trying again
N.HOME = 7200 -- on a spare channel the first one is tried again after RETRY, then each time later, up to this
N.BEAT, N.PER_USER = 600, 2 -- a hello every ten minutes, or two seconds for each copy heard
N.OPEN, N.AGAIN = 1800, 120 -- a question stays open half an hour; asked again after two minutes
N.GAP, N.QUEUE, N.TRIES = 1.2, 40, 5 -- seconds between two messages, how many wait, how often one is tried
N.FIRST = 3600 -- the player's own question goes before what waited less than this
N.FLOOD, N.MUTE = 30, 600 -- messages a minute from one sender, and for how long more are ignored
N.COPY = 10 -- the same words from the same player in so many seconds are one message (channel, guild and group bring each its copy)
N.ANSWERS, N.WAITING = 10, 3 -- answers a minute to one player, the hello back among them; how many of them wait together
N.TELL = 4 -- seconds after the first answer before it is said: the others answer too
N.SOON = 8 -- seconds in which most of the answers are here
N.LATER = 3 -- seconds before the page tries again, while the network connects
N.WAITS = 7200 -- a question that has not left yet is kept this long
N.LOOKS = 6 -- times a minute the Crafters page asks by itself, one for each thing chosen
N.LOCKED = 86400 -- a channel somebody locked with a password is left alone this long
N.SKILL = 300 -- the game's highest: more than this is not written
N.HELLOS = 25 -- up to this many copies, each answers a newcomer's hello
N.KNOWN = 15 -- whispers to crafters met before, for one question
N.MOST = 2000 -- names in memory
N.SURE = 120 -- heard this many seconds ago or less: online; longer ago, only seen
N.JUST = 600 -- an answer this old or less is said as one

local CODE = { alchemy = "a", blacksmithing = "b", cooking = "c", enchanting = "e", engineering = "g", leatherworking = "l", tailoring = "t" }
local SLUG = {}
for slug, c in pairs(CODE) do SLUG[c] = slug end

N.heard = {}   -- name → { at, profs, group (heard on the hidden channel, the guild or the group) }
N.open = {}    -- spell → { id, spell, name, slug, at, who = { [name] = when }, n, op = Q asked by the player | K looked at, loud = when they asked, wait, out, room }
N.queue = {}
N.state = "off" -- off, joining, channel, fallback
N.stats = { sent = 0, heard = 0, answers = 0, asked = 0 }

local function T(it, en) return ns.T(it, en) end
local function clock() return GetTime and GetTime() or ns.Now() end
local function after(seconds, fn)
	if C_Timer and C_Timer.After then C_Timer.After(seconds, function() ns.Safe(fn) end) end
end
local function changed()
	if ns.Artisans and ns.Artisans.Changed then ns.Artisans.Changed() end
	if ns.OrdersUI and ns.OrdersUI.Refresh then ns.OrdersUI.Refresh() end
end

-- Turned on by the player, and the book with it.
function N.On()
	return ns.db ~= nil and ns.db.settings.network == true and ns.Artisans ~= nil and ns.Artisans.On()
end

local function blocked()
	return ns.Services ~= nil and ns.Services.Blocked ~= nil and ns.Services.Blocked() ~= nil and ns.Services.Blocked() ~= false
end
N.Held = blocked -- the game keeps the addons' messages back (a boss fight)

-- ------------------------------------------------------- what is written

-- The character's professions that make something for others: « t300,e285 ».
function N.Mine()
	local guid = UnitGUID and UnitGUID("player")
	local c = ns.db and type(ns.db.characters) == "table" and ns.db.characters[guid] or nil
	local out = {}
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		local code = CODE[ns.ProfessionSlug(p.name) or ""]
		if code then out[#out + 1] = code .. max(0, min(999, floor(tonumber(p.rank) or 0))) end
	end
	table.sort(out)
	return table.concat(out, ",")
end

local function hello(kind) return N.PROTO .. "H" .. kind .. ";" .. (kind == "o" and "" or N.Mine()) end

-- A list of professions as it came: { [slug] = skill }; nil when it is
-- anything else.
function N.Professions(list)
	if type(list) ~= "string" or #list > 40 then return nil end
	local out, n = {}, 0
	if list == "" then return out end
	for part in (list .. ","):gmatch("([^,]*),") do
		local c, skill = part:match("^(%l)(%d%d?%d?)$")
		n = n + 1
		if not (c and SLUG[c]) or n > 7 then return nil end
		out[SLUG[c]] = min(N.SKILL, tonumber(skill))
	end
	return out
end

-- A message as it came: { op = "H", kind, profs }, { op = "Q", id, spell },
-- { op = "A", id, spell, profs }, { op = "E", id }, and an order's { op =
-- "O", id, spell, n, side, pay, map }, { op = "Y", id, pay, map }, { op =
-- "P", id, pay }, { op = "R", id, code }, { op = "S", id, k, map, x, y };
-- nil for anything else.
function N.Parse(text)
	if type(text) ~= "string" or #text > 80 then return nil end
	local op, rest = text:match("^" .. N.PROTO .. "(%u)(.*)$")
	if op == "H" then
		local kind, list = rest:match("^([nko]);(.*)$")
		local profs = kind and N.Professions(list)
		return profs and { op = "H", kind = kind, profs = profs } or nil
	elseif op == "E" then
		local n = rest:match("^(%d+)$")
		return n and #n <= 6 and { op = "E", id = tonumber(n) } or nil
	elseif op == "Q" or op == "K" then
		local id, spell = rest:match("^(%d%d?%d?%d?);([1-9]%d*)$")
		if id and #spell <= 7 then return { op = op, id = tonumber(id), spell = tonumber(spell) } end
	elseif op == "A" then
		local id, spell, list = rest:match("^(%d%d?%d?%d?);([1-9]%d*);(.*)$")
		local profs = id and #spell <= 7 and N.Professions(list)
		if profs then return { op = "A", id = tonumber(id), spell = tonumber(spell), profs = profs } end
	elseif op == "O" then
		local id, spell, n, side, pay, map = rest:match("^(%d%d?%d?%d?);([1-9]%d*);([1-9]%d?);([bc]);(%d+);(%d+)$")
		if id and #spell <= 7 and tonumber(n) <= 20 and #pay <= 9 and #map <= 5 then
			return { op = "O", id = tonumber(id), spell = tonumber(spell), n = tonumber(n), side = side, pay = tonumber(pay), map = tonumber(map) }
		end
	elseif op == "Y" then
		local id, pay, map = rest:match("^(%d%d?%d?%d?);(%d+);(%d+)$")
		if id and #pay <= 9 and #map <= 5 then return { op = "Y", id = tonumber(id), pay = tonumber(pay), map = tonumber(map) } end
	elseif op == "P" then
		local id, pay = rest:match("^(%d%d?%d?%d?);(%d+)$")
		if id and #pay <= 9 then return { op = "P", id = tonumber(id), pay = tonumber(pay) } end
	elseif op == "R" then
		local id, code = rest:match("^(%d%d?%d?%d?);([raunxd])$")
		if id then return { op = "R", id = tonumber(id), code = code } end
	elseif op == "S" then
		local id, k, map, x, y = rest:match("^(%d%d?%d?%d?);([1-9]);(%d+);(%d+);(%d+)$")
		if id and #map <= 5 and #x <= 4 and #y <= 4 and tonumber(x) <= 1000 and tonumber(y) <= 1000 then
			return { op = "S", id = tonumber(id), k = tonumber(k), map = tonumber(map), x = tonumber(x), y = tonumber(y) }
		end
	end
	return nil
end

-- ------------------------------------------------------------ the sending

local function groupChannel()
	if IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
	if IsInRaid and IsInRaid() then return "RAID" end
	if IsInGroup and IsInGroup() then return "PARTY" end
	return nil
end

-- The hidden channel's number now, nil when it is not joined.
local function channelNumber(name)
	name = name or N.channel
	if not (name and GetChannelName) then return nil end
	local ok, id = pcall(GetChannelName, name)
	id = ok and not ns.Secret(id) and tonumber(id) or 0
	return id > 0 and id or nil
end

local whispered = {} -- name → { till (an addon whisper just left for them: its «no player named …» may come until then), done (it came) }
local given = {} -- name → { from, n }: what this copy sent one player in a minute

-- One message to the game: "sent", "wait" (its limits, the lockdown: later),
-- "gone" (the player is not there), "no" (it cannot go).
local function send(m)
	local C = C_ChatInfo
	if not (C and C.SendAddonMessage) then return "no" end
	local target = m.target
	if m.to == "CHANNEL" then
		target = channelNumber()
		if not target then return "no" end
	elseif m.to == "GUILD" then
		if not (IsInGuild and IsInGuild()) then return "no" end
	elseif m.to == "GROUP" then
		m.group = groupChannel()
		if not m.group then return "no" end
	elseif m.to == "WHISPER" then
		whispered[target] = { till = clock() + 10 }
	end
	local ok, r = pcall(C.SendAddonMessage, N.PREFIX, m.text, m.group or m.to, target)
	if not ok then return "no" end
	local R = Enum and Enum.SendAddonMessageResult or {}
	if r == nil or r == true or r == (R.Success or 0) then return "sent" end
	if r == false or r == (R.AddonMessageThrottle or 3) or r == (R.ChannelThrottle or 8) or r == (R.AddOnMessageLockdown or 11) then return "wait" end
	if r == (R.TargetOffline or 12) then
		if whispered[target] then whispered[target].till = clock() + 3 end
		return "gone"
	end
	return "no"
end

-- One message at a time, the first due, GAP seconds apart; what the game
-- puts off is tried again, each time later. One timer at a time counts: a
-- nearer one takes the place of the other.
local due, turn, free = nil, 0, 0
local pump
local function wake()
	local first
	for _, m in ipairs(N.queue) do first = min(first or m.at, m.at) end
	if not first then return end
	first = max(first, free)
	if due and due <= first then return end
	due, turn = first, turn + 1
	local mine = turn
	after(max(0.05, first - clock()), function()
		if turn ~= mine then return end
		due = nil
		pump()
	end)
end

-- Which of two goes first: the player's own, then the answer to who was
-- sent less in this minute, then the first due.
local function ahead(a, b)
	if (a.own or false) ~= (b.own or false) then return a.own or false end
	if a.to == "WHISPER" and b.to == "WHISPER" then
		local x, y = given[a.target], given[b.target]
		x, y = x and x.n or 0, y and y.n or 0
		if x ~= y then return x < y end
	end
	return a.at < b.at
end

function pump()
	local now, best = clock(), nil
	for i, m in ipairs(N.queue) do
		if m.at <= now and (not best or ahead(m, N.queue[best])) then best = i end
	end
	if not best then return wake() end
	if blocked() then
		free = now + 15
		return wake()
	end
	local m = table.remove(N.queue, best)
	if m.still and not m.still() then
		if m.done then m.done(false) end
		return wake()
	end
	local r = N.On() and send(m) or "no"
	free = now + N.GAP
	if r == "sent" then
		N.stats.sent = N.stats.sent + 1
		if m.done then m.done(true) end
	elseif r == "wait" then
		m.tries = (m.tries or 0) + 1
		free = now + 2 ^ m.tries
		if m.tries < N.TRIES then
			if not m.own then m.at = free end
			N.queue[#N.queue + 1] = m
		elseif m.done then
			m.done(false)
		end
	else
		if r == "gone" then N.gone(m.target) end
		if m.done then m.done(false, r == "gone") end
	end
	wake()
end

-- A message put in the line, `delay` seconds from now; the same one to the
-- same place waits once. The player's own question (`own`) goes before the
-- answers to the others, and with the line full it takes the last one's place.
-- `done` hears whether it left, and, if not, whether the player is not in
-- the game. `still`: asked as it is about to leave (it may have waited for
-- the end of a fight), whether it still has something to say.
local function post(to, text, target, delay, own, done, still)
	local theirs = 0
	for _, m in ipairs(N.queue) do
		if m.to == to and m.target == target then
			if m.text == text then return false end
			theirs = theirs + 1
		end
	end
	if to == "WHISPER" and not own and theirs >= N.WAITING then return false end
	local at, put = clock() + (delay or 0) - (own and N.FIRST or 0), nil
	if #N.queue >= N.QUEUE then
		local last = 1
		for i, m in ipairs(N.queue) do if m.at >= N.queue[last].at then last = i end end
		if not own or N.queue[last].at <= at then return false end
		put = table.remove(N.queue, last)
	end
	N.queue[#N.queue + 1] = { to = to, text = text, target = target, at = at, own = own, done = done, still = still }
	if put and put.done then put.done(false) end
	wake()
	return true
end

-- A message to one player on the player's click (Orders.lua): it goes
-- before the answers to the others; `done` hears whether it left, `still`
-- says whether it still should. False with the network off, or when the same
-- one is waiting already.
function N.To(name, text, done, still)
	if not N.On() or N.state == "off" then return false end
	return post("WHISPER", N.PROTO .. text, name, 0, true, done, still)
end

-- To every copy that can hear: the hidden channel, the guild, the group.
local function broadcast(text, all, own, done)
	if N.state == "channel" then post("CHANNEL", text, nil, 0, own, done) end
	if all or N.state ~= "channel" then
		if IsInGuild and IsInGuild() then post("GUILD", text, nil, 0, own) end
		if groupChannel() then post("GROUP", text, nil, 0, own) end
	end
end

-- ------------------------------------------------------------- the peers

function N.Interval()
	return max(N.BEAT, N.PER_USER * (N.count or 0))
end

-- Whether a player's copy was heard lately: between two hellos it may have
-- gone without a word, so this counts who may be there and says it of
-- nobody (N.Seen does).
function N.Online(name)
	local h = N.heard[name]
	return h ~= nil and N.On() and clock() - h.at <= N.Interval() * 1.5 + 60 or false
end

-- Seconds since a player's copy was heard; nil when it was not lately.
function N.Seen(name)
	return N.Online(name) and max(0, clock() - N.heard[name].at) or nil
end

-- Seconds since a player answered the question open for a recipe; nil when
-- they did not, it was longer than N.JUST ago, or they left since.
function N.Answered(name, spell)
	local q = N.Online(name) and N.open[spell or 0]
	local at = q and q.who[name]
	return at and clock() - at <= N.JUST and max(0, clock() - at) or nil
end

-- How many may be online (N.Online); the others are forgotten.
function N.Count()
	local n, now, keep = 0, clock(), N.Interval() * 1.5 + 60
	for name, h in pairs(N.heard) do
		if now - h.at <= keep then n = n + 1 else N.heard[name] = nil end
	end
	N.count = n
	return n
end

-- At once and past the line: the last word before the network goes off.
function N.Straight(name, text)
	if N.On() and N.state ~= "off" then send({ to = "WHISPER", text = N.PROTO .. text, target = name }) end
end

-- A player is not in the game.
function N.gone(name)
	N.heard[name] = nil
	ns.Artisans.Left(name)
	if ns.Orders and ns.Orders.Gone then ns.Orders.Gone(name) end
end

local rates = {} -- name → { from, n, muted }

-- Whether a sender may be listened to: not one the player ignores or took
-- off the book, nor one that floods.
local function ignored(name)
	local F = C_FriendList
	if not (F and type(F.IsIgnored) == "function") then return false end
	local ok, on = pcall(F.IsIgnored, name)
	return ok and not ns.Secret(on) and on and true or false
end
local function allowed(name)
	local A = ns.Artisans
	if A.Hidden(name) then
		ns.db.craftersHidden[name] = ns.Now() -- (still seen: still hidden)
		return false
	end
	if ignored(name) then return false end
	local now = clock()
	local r = rates[name]
	if not r or now - r.from >= 60 and not (r.muted and now < r.muted) then
		r = { from = now, n = 0 }
		rates[name] = r
	end
	if r.muted then return false end
	r.n = r.n + 1
	if r.n > N.FLOOD then
		r.muted = now + N.MUTE
		return false
	end
	return true
end
N.Allowed = allowed

-- A copy heard: online, and in the book with its professions (while the
-- book has room: an answer always has).
local function note(name, profs, shared, spell)
	local h = N.heard[name]
	if not h then
		if (N.count or 0) >= N.MOST and not spell then return end -- (an answer always has a place)
		h = {}
		N.heard[name] = h
		N.count = (N.count or 0) + 1
	end
	h.at = clock()
	h.shared = shared or h.shared
	if profs then h.profs = profs end
	local A = ns.Artisans
	if (spell or profs and next(profs)) and (spell or A.Book()[name] or A.Count() < A.MAX) then
		A.Note(name, { offer = true, profs = profs, all = true, spells = spell and { spell } or nil, net = true })
	end
	A.Here(name)
end

local function random(a, b) return a + math.random() * (b - a) end

-- Whether one more message may go to a player who asks: nobody can keep the
-- line busy for the others.
local function spare(name)
	local now = clock()
	local g = given[name]
	if not g or now - g.from >= 60 then
		g = { from = now, n = 0 }
		given[name] = g
	end
	g.n = g.n + 1
	return g.n <= N.ANSWERS
end

-- The addon's own answer to a player's message (an order received), counted
-- with the others.
function N.Back(name, text) return spare(name) and post("WHISPER", N.PROTO .. text, name, 0) or false end

local function isMe(name)
	local first, surname = nil, nil
	if UnitName then first, surname = UnitName("player") end
	if first and (name == first or type(surname) == "string" and name == first .. " " .. surname) then return true end
	return ns.Artisans.IsMine(name)
end
N.IsMe = isMe

local ORDER = { O = true, Y = true, P = true, R = true, S = true }
local last = {} -- name → { text, at }: the message heard last from a player
local answered = {} -- name .. id .. spell → when, so a question heard twice is answered once
local known = {} -- the same, for as long as it is open: one request, though it is said again in the channel after the guild

-- A message of the hidden kind.
local function hear(prefix, text, channel, sender)
	if ns.Secret(prefix) or prefix ~= N.PREFIX or not N.On() then return end
	if ns.Secret(text) or ns.Secret(channel) or ns.Secret(sender) or type(sender) ~= "string" then return end
	local name = ns.Rivals.Clean(Ambiguate and Ambiguate(sender, "none") or sender)
	if not name then return end
	local m = N.Parse(text)
	-- One's own words back: the hidden channel works.
	if m and m.op == "E" then
		if channel == "CHANNEL" and m.id == N.probe then N.probe, N.echo = nil, true end
		return
	end
	-- (And the hello of every ten minutes: it still does.)
	if channel == "CHANNEL" and text == N.said then N.back = true end
	if isMe(name) then return end
	local l = last[name]
	if l and l.text == text and clock() - l.at < N.COPY then return end
	last[name] = { text = text, at = clock() }
	if not allowed(name) or not m then
		-- (Taken off the book with an order open: that it is off reaches them,
		-- if they missed it.)
		if m and channel == "WHISPER" and (m.op == "Y" or m.op == "P" or m.op == "S") and ns.Artisans.Hidden(name) and not ignored(name) then N.Back(name, "R" .. m.id .. ";x") end
		return
	end
	N.stats.heard = N.stats.heard + 1
	local shared = channel ~= "WHISPER"
	local A = ns.Artisans
	if m.op == "H" then
		if m.kind == "o" then
			if N.heard[name] then
				N.gone(name)
				changed()
			end
			return
		end
		local new = N.heard[name] == nil
		note(name, m.profs, shared)
		if m.kind == "n" then
			if (N.count or 0) <= N.HELLOS and spare(name) then post("WHISPER", hello("k"), name, random(1, 15)) end
			-- What the player still looks for, and this crafter may make.
			for _, q in pairs(N.open) do
				if q.loud and clock() - q.loud <= N.OPEN and q.slug and m.profs[q.slug] and not q.who[name] and spare(name) then post("WHISPER", string.format("%sQ%d;%d", N.PROTO, q.id, q.spell), name, random(1, 5)) end
			end
		end
		if new then changed() end
	elseif m.op == "Q" or m.op == "K" then
		note(name, nil, shared)
		local key = name .. ":" .. m.id .. ":" .. m.spell
		local now = clock()
		if answered[key] and now - answered[key] < N.AGAIN / 2 then return end
		-- Whom the account cannot help is no news to anybody.
		local can, me = A.Own(m.spell)
		if #can == 0 or ns.Orders and not ns.Orders.Taking() then return end
		answered[key] = now
		-- (Who only looks at a thing asks nothing of anybody: no request.)
		if m.op == "Q" and not known[key] then
			known[key] = now
			A.Asked(name, m.spell)
		end
		if me and spare(name) then
			N.stats.answers = N.stats.answers + 1
			-- (Spread over more seconds when many may answer.)
			post("WHISPER", string.format("%sA%d;%d;%s", N.PROTO, m.id, m.spell, N.Mine()), name, random(0.3, max(3, min(30, (N.count or 0) / 5))))
		end
	elseif m.op == "A" and channel == "WHISPER" then
		local q = N.open[m.spell]
		-- (Who can make it has the profession: no list, no answer.)
		if not q or q.id ~= m.id or q.slug and not m.profs[q.slug] then return end
		if not q.who[name] then q.n = q.n + 1 end
		-- (One answer to each asking: said again, it is no newer.)
		if q.got[name] ~= q.id then q.who[name], q.got[name] = clock(), q.id end
		note(name, m.profs, false, m.spell)
		-- Said a little later, with how many and no name: the first to answer
		-- is no better than the others, and the news are saved.
		-- (Once a question, and only for one the player asked.)
		if q.loud and not q.told then
			q.told = true
			after(N.TELL, function() if N.On() and N.open[q.spell] == q then N.Tell(q) end end)
		end
		changed()
	elseif ORDER[m.op] and channel == "WHISPER" and ns.Orders then
		note(name, nil, false)
		ns.Orders.Heard(name, m)
	end
	return name
end
function N.Heard(...)
	local name = hear(...)
	-- (They are there: an order's word that they missed goes again.)
	if name and ns.Orders and ns.Orders.Seen then ns.Orders.Seen(name) end
end

function N.Tell(q)
	if not ns.Notify or ns.ArtisansUI and ns.ArtisansUI.Showing and ns.ArtisansUI.Showing(q.spell) then return end
	ns.Notify("crafters", q.n == 1 and string.format(T("Sulla rete uno in linea dice di saper fare %s.", "On the network one player online says they can make %s."), q.name)
		or string.format(T("Sulla rete %d in linea dicono di saper fare %s.", "On the network %d players online say they can make %s."), q.n, q.name), { key = "craftanswer", action = "crafters" })
end

-- ---------------------------------------------------------- the question

-- N.open[spell] is said (`out`) once it left; `wait` until then; `room` when
-- it left with the hidden channel not there, so not heard in it.

-- Whether somebody else's copy can hear what is said now.
local function reach()
	return N.state == "channel" and channelNumber() ~= nil or N.state == "fallback" and (N.CanInvite() or groupChannel() ~= nil)
end

-- Whether a question can leave now, and, when it cannot, whether it is
-- because nobody is there to hear it.
function N.Free() return reach() and not blocked(), N.state == "fallback" and not reach() end

-- Seconds in which most of the answers are here (they are spread over more
-- of them when many may answer).
local function moment()
	return max(N.SOON, min(30, (N.count or 0) / 5) + 3)
end

-- A question said: to every copy that can hear it; the player's own word
-- (`q.op` is Q) also to the crafters met on the network before who did not
-- just hear it. Until it has left it waits (sayWaiting): the network still
-- connecting, a boss fight, the channel lost meanwhile.
local function say(q)
	q.wait, q.out = true, nil
	if N.state ~= "channel" and N.state ~= "fallback" then return end
	local there = N.state == "channel"
	q.room = not there or nil
	local id, text, places = q.id, string.format("%s%s%d;%d", N.PROTO, q.op, q.id, q.spell), 0
	local function done(left)
		if q.id ~= id or not q.wait then return end
		places = places - 1
		if left then
			q.wait, q.out, q.at = nil, true, clock()
			if q.op == "Q" then q.loud = q.at end
			N.stats.asked = N.stats.asked + 1
			after(moment(), changed)
		elseif q.op == "K" and places <= 0 then
			q.wait = nil -- (the page asks it again: N.Due)
		end
		changed()
	end
	local function put(to, target, delay, own, counts)
		if post(to, text, target, delay, true, own) and counts then places = places + 1 end
	end
	if there then put("CHANNEL", nil, 0, done, true) end
	-- (The guild and the group hear a question once, however many times the
	-- channel has to be tried. For a look, one place heard is enough.)
	local counts = not there or q.op == "K"
	local function near(left)
		if left and q.id == id then q.near = id end
		if counts then done(left) end
	end
	if q.near ~= id then
		if N.CanInvite() then put("GUILD", nil, 0, near, counts) end
		if groupChannel() then put("GROUP", nil, 0, near, counts) end
	end
	if q.op ~= "Q" then
		if places == 0 then q.wait = nil end
		return
	end
	if q.wrote == id then return end
	q.wrote = id
	local A, list = ns.Artisans, {}
	for name, r in pairs(A.Book()) do
		if type(r) == "table" and tonumber(r.n) and (A.HasNumber(r.r, q.spell) or q.slug and type(r.p) == "table" and r.p[q.slug]) then
			local h = N.heard[name]
			if not (there and h and h.shared and N.Online(name)) then list[#list + 1] = { name = name, at = r.n } end
		end
	end
	table.sort(list, function(a, b) if a.at ~= b.at then return a.at > b.at end return a.name < b.name end)
	for i = 1, min(#list, N.KNOWN) do put("WHISPER", list[i].name, 0.5 + i * 0.1, not there and done or nil, not there) end
end

-- What has not left yet, or not in the hidden channel, leaves now that the
-- network is there. (A look does not wait: the page asks it again by itself,
-- if the player is still on that thing.) `minute`: the player's own alone,
-- what the game did not let leave.
local function sayWaiting(minute)
	for _, q in pairs(N.open) do
		local again = q.wait or q.room and N.state == "channel" and clock() - q.at <= N.OPEN
		if again and q.op == "Q" then say(q) elseif again and not minute then q.wait, q.out, q.room = nil, nil, nil end
	end
end

local function question(e, op)
	local q = N.open[e.spell]
	if not q then
		q = { spell = e.spell, name = e.name or "", slug = e.slug, who = {}, got = {}, n = 0 }
		N.open[e.spell] = q
	end
	q.id, q.op, q.at = math.random(1, 9999), op, clock()
	return q
end

-- «Who can make it?» for a recipe ({ spell, name, slug }), on the player's
-- click: those who can make it have it among their requests. Returns the
-- question, new or the one still open.
function N.Ask(e)
	if not (N.On() and e and tonumber(e.spell)) then return nil end
	local q = N.open[e.spell]
	if q and select(3, N.Asked(e.spell)) then return q, false end
	q = question(e, "Q")
	q.loud = q.at
	say(q)
	changed()
	return q, true
end

-- Whether the Crafters page is to look by itself for who can make a recipe:
-- not before the player was told (N.Told), not for what this character
-- makes, not twice. `again`: chosen anew, two minutes later it is.
function N.Due(e, again)
	if not (N.On() and N.state ~= "off" and ns.db.settings.networkLook and e and tonumber(e.spell)) then return false end
	local q = N.open[e.spell]
	if q and (q.wait or q.out and not (again and clock() - q.at >= N.AGAIN)) then return false end
	-- (The player's own, still to be said in the hidden channel: not lost for
	-- a look.)
	if q and q.op == "Q" and q.room then return false end
	return not select(2, ns.Artisans.Own(e.spell))
end

-- The question of the page itself, for the recipe the player has stopped on:
-- who can make it answers, and nothing shows on their side. A few a minute
-- at most. True when it is in the line; else false, and in how many seconds
-- to try again, when it is worth it.
local looks = {}
function N.Look(e)
	if not N.Due(e, true) then return false end
	if not reach() or blocked() then return false, N.LATER end
	local now = clock()
	while looks[1] and now - looks[1] >= 60 do table.remove(looks, 1) end
	if #looks >= N.LOOKS then return false, max(1, 60 - (now - looks[1])) end
	looks[#looks + 1] = now
	say(question(e, "K"))
	changed()
	return true
end

-- The question open for a recipe, how many answered, whether the player
-- asked it a moment ago, and whether who is there may still be answering.
function N.Asked(spell)
	local q = N.open[spell or 0]
	if not (q and N.On()) then return nil end
	return q, q.n, q.loud ~= nil and (q.op == "Q" and q.wait or clock() - q.loud < N.AGAIN) or false, q.wait == true or q.out == true and clock() - q.at < moment()
end

-- ------------------------------------------------------ on, off, the line

local run = 0 -- turned off and on again: what the old one had pending stops

-- Whether a chat channel is one of the network's: what is typed there shows
-- only in the network's window (OrdersUI.lua), and the crafter book and the
-- requests never read it.
function N.OwnChannel(name)
	if ns.Secret(name) or type(name) ~= "string" then return false end
	name = name:lower()
	for _, own in ipairs(N.NAMES) do if name == own:lower() then return true end end
	return false
end

-- The names somebody locked: { [name] = when } in the saved data, so that a
-- new login does not ask for the password again.
local function lockedNow(name)
	local locked = ns.db and ns.db.networkLocked
	local t = type(locked) == "table" and tonumber(locked[name])
	return t and ns.Now() - t >= 0 and ns.Now() - t < N.LOCKED or false
end

-- The game asks for a channel's password: one of the network's was locked
-- by whoever opened it. The question the player never asked for is closed,
-- and that name left alone for a day.
function N.PasswordAsked(name)
	if not N.joining or ns.Secret(name) or type(name) ~= "string" or name:lower() ~= N.joining:lower() then return end
	local locked = type(ns.db.networkLocked) == "table" and ns.db.networkLocked or {}
	locked[N.joining] = ns.Now()
	ns.db.networkLocked = locked
	-- (After the game's own code has opened it.)
	after(0, function() if StaticPopup_Hide then StaticPopup_Hide("CHAT_CHANNEL_PASSWORD", name) end end)
end

-- Leaves the network's channels, all but `keep`: a join the game finished
-- late, or the ones tried before the good one.
local function leave(keep)
	for _, name in ipairs(N.NAMES) do
		if name ~= keep and LeaveChannelByName and channelNumber(name) then pcall(LeaveChannelByName, name) end
	end
end

-- The hello just sent must come back like every word said in the channel:
-- when it does not (the channel was silenced, or the player in it), the
-- network looks for another way.
function N.Watch(text)
	local mine = run
	N.said, N.back = text, false
	after(N.ECHO, function()
		if run ~= mine or N.said ~= text then return end
		N.said = nil
		if N.back or not N.On() or N.state ~= "channel" then return end
		leave()
		N.channel = nil
		N.Connect()
	end)
end

local function fallback()
	N.state, N.channel, N.hello = "fallback", nil, clock()
	broadcast(hello("n"), true)
	sayWaiting()
	changed()
	if not JoinTemporaryChannel then return end -- (a client without them: nothing to try again)
	local mine = run
	after(N.RETRY, function() if run == mine and N.On() and N.state == "fallback" then N.Connect() end end)
end

-- Joins the hidden channel: the names one after the other, until one gives
-- back the addon's own words.
function N.Connect(k, waited)
	if not N.On() then return end
	k, waited = k or 1, waited or 0
	local mine = run
	local function later(seconds, fn) after(seconds, function() if run == mine and N.On() then fn() end end) end
	N.state = "joining"
	changed()
	if blocked() then return later(30, function() N.Connect(k, waited) end) end
	-- The game's own channels first: they keep their usual numbers.
	if waited < 6 and GetChannelList and select("#", GetChannelList()) == 0 then
		return later(5, function() N.Connect(k, waited + 1) end)
	end
	while N.NAMES[k] and lockedNow(N.NAMES[k]) do k = k + 1 end
	local name = N.NAMES[k]
	if not (name and JoinTemporaryChannel) then return fallback() end
	if not channelNumber(name) then
		N.joining = name
		pcall(JoinTemporaryChannel, name)
	end
	local tries = 0
	local function joined()
		if not channelNumber(name) then
			tries = tries + 1
			if tries < 3 and not lockedNow(name) then return later(N.JOIN, joined) end
			return N.Connect(k + 1, waited)
		end
		N.channel, N.echo, N.probe = name, nil, math.random(100000, 999999)
		local function heard()
			if N.echo then
				N.state, N.hello, N.joining = "channel", clock(), nil
				leave(name)
				-- (Everybody meets on the first one: from another the way back
				-- is looked for, more and more seldom.)
				N.pause = k > 1 and min(N.HOME, (N.pause or N.RETRY / 2) * 2) or nil
				N.home = N.pause and clock() + N.pause or nil
				-- (In the guild and the group too: they may be in another
				-- room of the channel.)
				broadcast(hello("n"), true)
				sayWaiting()
				changed()
			else
				leave()
				N.channel = nil
				N.Connect(k + 1, waited)
			end
		end
		-- (Before every answer to the others, and the time runs from when it
		-- leaves: a busy or a silent minute is no sign that it does not work.)
		post("CHANNEL", string.format("%sE%d", N.PROTO, N.probe), nil, 0, true, function(left) later(left and N.ECHO or 0.1, heard) end)
	end
	later(N.JOIN, joined)
end

-- Every minute: who left is forgotten, the hello when due, the channel
-- joined again if it was left.
function N.Tick()
	if not N.On() or N.state == "off" then return end
	local before = N.count
	N.Count()
	local now = clock()
	for spell, q in pairs(N.open) do if now - q.at > (q.wait and N.WAITS or N.OPEN) then N.open[spell] = nil end end
	for key, at in pairs(answered) do if now - at > N.AGAIN then answered[key] = nil end end
	for key, at in pairs(known) do if now - at > N.OPEN then known[key] = nil end end
	for name, r in pairs(rates) do if now - r.from > 60 and not (r.muted and now < r.muted) then rates[name] = nil end end
	for name, w in pairs(whispered) do if now > w.till then whispered[name] = nil end end
	for name, l in pairs(last) do if now - l.at > N.COPY then last[name] = nil end end
	for name, g in pairs(given) do if now - g.from > 60 then given[name] = nil end end
	if N.state ~= "joining" then leave(N.channel) end
	if N.state == "channel" and not channelNumber() then
		N.Connect()
	elseif N.state == "channel" and N.home and now >= N.home then
		leave()
		N.channel, N.home = nil, nil
		N.Connect()
	elseif N.state ~= "joining" and now - (N.hello or now) >= N.Interval() then
		N.hello = now
		local text = hello("k")
		broadcast(text, nil, nil, function(left) if left then N.Watch(text) end end)
	end
	if N.state ~= "joining" and not blocked() then sayWaiting(true) end
	if before ~= N.count then changed() end
end

local registered, ticking, filtering = false, false, false

-- The game's line «no player named …» for a hidden whisper of the addon's
-- own is noise: only that one is held back.
local function quiet(_, _, text)
	if ns.Secret(text) or type(text) ~= "string" then return end
	for name, w in pairs(whispered) do
		-- (One line for one whisper, in every chat window that shows it: the
		-- next one answers the player's own.)
		if clock() < w.till and (not w.done or w.done == clock()) and type(ERR_CHAT_PLAYER_NOT_FOUND_S) == "string" and text == string.format(ERR_CHAT_PLAYER_NOT_FOUND_S, name) then
			w.done = clock()
			N.gone(name)
			return true
		end
	end
end
N.Quiet = quiet

function N.Start(delay)
	if not N.On() or N.state ~= "off" then return end
	run = run + 1
	if not registered and C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
		registered = pcall(C_ChatInfo.RegisterAddonMessagePrefix, N.PREFIX) and true or false
	end
	local add = type(ChatFrameUtil) == "table" and ChatFrameUtil.AddMessageEventFilter or ChatFrame_AddMessageEventFilter
	if not filtering and add then filtering = pcall(add, "CHAT_MSG_SYSTEM", quiet) end
	if not ticking and C_Timer and C_Timer.NewTicker then
		ticking = true
		C_Timer.NewTicker(60, function() ns.Safe(N.Tick) end)
	end
	N.state = "joining"
	local mine = run
	after(delay or 0.1, function() if run == mine then N.Connect() end end)
	changed()
end

-- «Going», at once and past what waits: turned off, or out of the game
-- (which may close before it leaves: the others then find out by the
-- silence, N.Online). Nothing more leaves after it.
function N.Bye()
	if N.state == "off" then return end
	N.queue = {}
	local text = hello("o")
	if N.state == "channel" then send({ to = "CHANNEL", text = text }) end
	if IsInGuild and IsInGuild() then send({ to = "GUILD", text = text }) end
	if groupChannel() then send({ to = "GROUP", text = text }) end
end

function N.Stop()
	if N.state == "off" then return end
	run = run + 1
	N.Bye()
	leave()
	-- (A join still on its way comes after: it is left too.)
	for _, seconds in ipairs({ 5, 15, 30 }) do after(seconds, function() if N.state == "off" then leave() end end) end
	N.pause, N.home = nil, nil
	if ns.News and ns.News.Forget then ns.News.Forget("craftanswer") end
	N.state, N.channel, N.echo, N.probe, N.hello, N.said, N.count = "off", nil, nil, nil, nil, nil, 0
	N.heard, N.open = {}, {}
	if ns.Orders and ns.Orders.Forget then
		ns.Orders.Unsaid()
		ns.Orders.Forget()
	end
	changed()
end

-- The hidden channel's number in the chat («/5 …»); nil when the network is
-- not on it.
function N.ChannelNumber() return N.state == "channel" and channelNumber() or nil end

-- On or off, on the player's word; on turns the crafter book on too.
function N.SetOn(on)
	if not ns.db then return false end
	if on then
		local s = ns.db.settings
		s.network, s.networkLook, s.networkAsked, ns.db.networkLocked = true, true, nil, nil
		if not ns.Artisans.On() then ns.Artisans.SetOn(true) end
		N.Start()
	else
		-- (Turned off on purpose: its question does not come back by itself.)
		if ns.db.settings.network then ns.db.settings.networkAsked = true end
		N.Stop()
		ns.db.settings.network = nil
	end
	changed()
	return N.On()
end

-- ------------------------------------------------------- what is said of it

-- What the others see, in a sentence.
function N.Shares()
	return T("Gli altri sulla rete vedono che sei in linea, il tuo nome, le tue professioni con il livello, cosa cerchi fra gli artigiani e, se lo chiedono loro, se sai fare una ricetta. La zona in cui sei la vede solo chi riceve un tuo ordine o quello che accetti. Nient'altro.",
		"The others on the network see that you are online, your name, your professions with their skill, what you look for among the crafters and, when they ask, whether you can make a recipe. The zone you are in is seen only by whom you order from, or whose order you accept. Nothing else.")
end

-- The one question that turns it on (ArtisansUI.lua): its title, what it
-- does and what the others see. `e`: the recipe looked at, asked at once.
function N.Question(e)
	return e and e.spell and T("Vuoi chiederlo a chi ha questo addon?", "Ask the players who have this addon?") or T("Accendere la rete degli artigiani?", "Turn on the crafters' network?"),
		T("Chi lo sa fare ed è in linea compare qui, e lo ordini con due clic. Resta accesa finché non la spegni, da questa pagina.", "Whoever can make it and is online shows up here, and you order it in two clicks. It stays on until you turn it off, on this page."),
		N.Shares()
end

-- Whether the question shows by itself: off, and never answered.
function N.Unasked()
	return ns.db ~= nil and not N.On() and not ns.db.settings.networkAsked
end

-- «Not now»: from then on it shows on a click only.
function N.NotNow()
	if ns.db then ns.db.settings.networkAsked = true end
	changed()
end

-- The card of the Crafters view: its title, its button and what it says.
function N.Card()
	if not N.On() then
		return T("Rete degli artigiani: spenta", "Crafters' network: off"), T("Accendi", "Turn on"),
			T("Chi ha questo addon e sa fare quello che cerchi risponde da solo, se è in linea.", "Players with this addon who can make what you look for answer by themselves, when online.")
	end
	local label = T("Spegni", "Turn off")
	if N.state ~= "channel" and N.state ~= "fallback" then
		return T("Rete degli artigiani: si collega", "Crafters' network: connecting"), label, T("Ci vuole mezzo minuto.", "It takes half a minute.")
	end
	local n = N.Count()
	return n == 0 and T("Rete: nessun altro in linea", "Network: nobody else online") or string.format(T("Rete: circa %d in linea", "Network: about %d online"), n), label,
		N.state ~= "channel" and T("Il canale nascosto non risponde: passa dalla gilda, dal gruppo e da chi hai già incontrato.", "The hidden channel does not answer: it goes through the guild, the group and those you met before.")
		or n == 0 and N.CanInvite() and T("Funziona appena la accendete in due: comincia dalla tua gilda.", "It works as soon as two of you turn it on: start with your guild.")
		or T("Scegli una cosa e clicca chi la sa fare: l'ordine è già pronto.", "Choose a thing and click who can make it: the order is ready.")
end

function N.CardTip()
	local out = { T("Rete degli artigiani", "Crafters' network"),
		T("Chi ha questo addon con la rete accesa si trova da solo: cerchi una cosa, chi la sa fare ed è in linea risponde; e chi cerca ciò che sai fare compare qui.",
			"Players with this addon and the network on find each other: search a thing, those online who can make it answer; and those looking for what you can make show up here."),
		N.Shares(),
		T("Il canale è aperto come Commercio: chi ci entra lo legge, e una risposta può essere falsa. Concorda il prezzo e dai i materiali solo a chi ti fidi.",
			"The channel is open like Trade: whoever joins it reads it, and an answer may be false. Agree on the price, and give materials only to someone you trust."),
		T("I messaggi sono nascosti, solo numeri: niente compare in chat e nessun sussurro parte da solo. Spenta, non manda e non ascolta niente.",
			"The messages are hidden, numbers only: nothing shows in the chat and no whisper leaves by itself. Off, it sends nothing and listens to nothing.") }
	return out
end

-- ------------------------------------------------------------- the guild

function N.CanInvite()
	return IsInGuild ~= nil and IsInGuild() and true or false
end

-- The line for the guild's chat, written in the chat box and never sent:
-- the player reads it, changes it if they like and presses Enter.
function N.InviteText()
	return T("Uso Azeroth Capital, un addon gratuito: con la sua rete degli artigiani ci troviamo da soli quando a qualcuno serve una creazione. È su CurseForge; in gioco scrivi /ac crafters e accendi la rete.",
		"I use Azeroth Capital, a free addon: its crafters' network lets us find each other when somebody needs something made. It is on CurseForge; in game type /ac crafters and turn the network on.")
end

function N.InviteGuild()
	return N.CanInvite() and ns.Services.OpenChat("/g " .. N.InviteText()) or false
end

-- A copy in the guild was heard (Updates.lua, the version it says): with
-- the network off, said once that there is somebody to find on it. (Said is
-- 2: before 0.29 it was `true`, and one's own message was enough for it.)
function N.Guildmate()
	if not N.Unasked() or ns.db.settings.networkGuild == 2 then return false end
	ns.db.settings.networkGuild = 2
	ns.Notify("crafters", T("Nella tua gilda c'è chi ha già questo addon: con la rete degli artigiani vi trovate da soli quando serve una creazione.",
		"Somebody in your guild already has this addon: with the crafters' network you find each other when something needs making."), { key = "craftguild", action = "network" })
	return true
end

-- Who had it on before the page asked by itself (N.Look) is told so first,
-- once; until then it does not.
function N.Told()
	if not N.On() or ns.db.settings.networkLook then return false end
	ns.db.settings.networkLook = true
	ns.Notify("crafters", T("Rete degli artigiani: ora basta scegliere una cosa, e chi la sa fare ed è in linea compare da solo. Per questo gli altri vedono cosa cerchi fra gli artigiani. Si spegne dalla pagina Artigiani.",
		"Crafters' network: now you only choose a thing, and whoever can make it and is online shows up by themselves. For this the others see what you look for among the crafters. It turns off on the Crafters page."), { key = "craftlook", action = "crafters" })
	return true
end

-- /ac network status, and the self-test's detail.
function N.Status()
	if not N.On() then return T("spenta", "off") end
	local where = N.state == "channel" and T("canale nascosto", "hidden channel") or N.state == "fallback" and T("gilda, gruppo e sussurri nascosti", "guild, group and hidden whispers") or T("si collega", "connecting")
	return string.format(T("accesa (%s): circa %d in linea, messaggi mandati %d, ricevuti %d", "on (%s): about %d online, messages sent %d, received %d"), where, N.Count(), N.stats.sent, N.stats.heard)
end

function N.SelftestRow()
	return { n = T("Rete degli artigiani", "Crafters' network"), ok = true, x = N.Status() }
end

ns.On("CHAT_MSG_ADDON", function(_, prefix, text, channel, sender) N.Heard(prefix, text, channel, sender) end)
ns.On("CHANNEL_PASSWORD_REQUEST", function(_, name) N.PasswordAsked(name) end)
ns.On("PLAYER_LOGIN", function()
	if not N.On() then return end
	N.Told()
	N.Start(N.LOGIN)
end)
ns.On("PLAYER_LOGOUT", function() ns.Safe(N.Bye) end)
