-- The crafters' network (Network.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_network.lua
--
-- Several copies of the addon talk through a stand-in of the game's hidden
-- channel (its limits, its rooms, its result codes, a channel that does not
-- answer), each with its own data and its own clockwork. Off, not one
-- message leaves; on, only numbers do; what comes malformed, too often, from
-- somebody ignored or in place of somebody else changes nothing.

local X = dofile("network_world.lua")
local mock, ns, W, newWorld, at, run, player = X.mock, X.ns, X.W, X.newWorld, X.at, X.run, X.player
local check, eq, has, E, names, count = X.check, X.eq, X.has, X.E, X.names, X.count
local VEST, REAPER, POTION, NAMES, MAKES, sendFor = X.VEST, X.REAPER, X.POTION, X.NAMES, X.MAKES, X.sendFor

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
	check(has(title, "off") and label == "Turn on" and has(text, "answer by themselves"), "its card, off")
	local question, what, shares = off.N.Question()
	check(question == "Turn on the crafters' network?" and has(what, "stays on until you turn it off") and has(shares, "see that you are online, your name") and has(shares, "what you look for"), "the question says what is shared before it is turned on")
	check(off.N.Question(E(VEST)) == "Ask the players who have this addon?", "with a thing looked at: that")
	check(off.N.SetOn(true) == true and off.db.settings.network == true, "yes turns it on")
	run(60)
	eq(off.N.state, "channel", "and it connects")
	check(on.N.Online("Quiet Player") and off.N.Online("Open Player"), "they see each other")
	check(off.N.SetOn(false) == false and off.db.settings.network == nil, "and off")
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
	local two = names(buyer.A.For(E(VEST)))
	check((two == "Sews Little, Sews Well" or two == "Sews Well, Sews Little") and two == names(buyer.A.For(E(VEST))), "two tailors, neither sure yet: by lot, the same all evening")
	check(buyer.A.For(E(VEST))[1].online, "online")
	eq(tailor.N.Mine(), "e285,t300", "the professions as they travel")
	local q, new = buyer.N.Ask(E(VEST))
	check(q and new, "asked")
	run(10)
	eq(names(buyer.A.For(E(VEST))), "Sews Well, Sews Little", "the tailor who can comes first")
	check(buyer.A.For(E(VEST))[1].sure and not buyer.A.For(E(VEST))[2].sure, "sure")
	eq(select(2, buyer.N.Asked(VEST)), 1, "one answer")
	eq(#buyer.notes, 1, "said once")
	check(has(buyer.notes[1].text, "one player online says they can make Truefaith Vestments") and not has(buyer.notes[1].text, "Sews"), "what, and no name in the saved news: " .. tostring(buyer.notes[1].text))
	eq(#tailor.A.Asks(), 1, "the tailor has the request")
	check(tailor.A.Asks()[1].name == "Asks Around" and tailor.A.Asks()[1].net and has(tailor.A.AskText(tailor.A.Asks()[1]), "Asks Around wants Truefaith Vestments made") and tailor.notes[1].text == "Somebody wants Truefaith Vestments made.", "with who asks, on the page only")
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

-- ----------------------- a thing chosen: who can make it, by itself

do
	newWorld()
	local buyer = player("Looks Around", {})
	local tailor = player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } })
	local before = player("From Before", { before = true })
	-- Asked while the network is still connecting: it waits, and leaves.
	buyer.N.Ask(E(REAPER))
	local _, _, waiting, soon = buyer.N.Asked(REAPER)
	check(waiting and soon and buyer.N.open[REAPER].wait and count("^1Q") == 0, "still connecting: the question waits")
	run(90)
	check(buyer.N.open[REAPER].wait == nil and count("^1Q%d+;" .. REAPER .. "$") == 1, "connected: it leaves, once")
	-- Looked at only: the tailor answers and is asked nothing.
	check(buyer.N.Look(E(VEST)) == true, "a thing chosen on the page")
	check(select(3, buyer.N.Asked(VEST)) == false and select(4, buyer.N.Asked(VEST)), "not a question of the player's, and a moment to wait")
	run(10)
	eq(select(2, buyer.N.Asked(VEST)), 1, "who can make it answers")
	check(not select(4, buyer.N.Asked(VEST)) and buyer.A.For(E(VEST))[1].answered and buyer.A.For(E(VEST))[1].sure, "first on the page, sure")
	eq(#tailor.A.Asks() + #tailor.notes + #buyer.notes, 0, "no request, no news, on either side")
	eq(count("^1K%d+;" .. VEST .. "$"), 1, "one message")
	check(buyer.N.Look(E(VEST)) == false, "not again within two minutes")
	-- Then asked for good: now it is a request.
	check(select(2, buyer.N.Ask(E(VEST))) == true, "the player asks everybody")
	run(10)
	check(#tailor.A.Asks() == 1 and select(3, buyer.N.Asked(VEST)), "the tailor has the request")
	check(#buyer.notes == 1, "and the answer is said, as before")
	-- A few a minute, however many are looked at; none for what one makes.
	run(200)
	local n = count("^1K")
	for i = 1, 20 do
		buyer.N.Look({ spell = 500000 + i, name = "Thing " .. i, slug = "tailoring" })
		run(2.5)
	end
	eq(count("^1K") - n, buyer.N.LOOKS, "six a minute at most")
	check(tailor.N.Look(E(VEST)) == false, "not for what this character makes")
	-- (A question that still waits for the network is not lost for a look.)
	local slow = player("Slow Line", {})
	slow.locked = true
	slow.N.Ask(E(VEST))
	run(300)
	check(slow.N.open[VEST].wait and slow.N.Look(E(VEST)) == false, "a boss fight: it waits")
	slow.locked = false
	n = count("^1Q%d+;" .. VEST)
	run(120)
	check(count("^1Q%d+;" .. VEST) > n and #tailor.A.Asks() == 2, "then it leaves as the player's own")
	-- A look does not wait in the line: the page asks it again by itself.
	local quick = player("Quick Hand", {})
	quick.locked = true
	local ok, later = quick.N.Look(E(VEST))
	check(ok == false and later == quick.N.LATER and quick.N.open[VEST] == nil, "connecting: not asked, to try again")
	quick.locked = false
	run(120)
	quick.locked = true
	ok, later = quick.N.Look(E(POTION))
	check(ok == false and later == quick.N.LATER and #quick.N.queue == 0, "a boss fight: the same")
	quick.locked = false
	check(quick.N.Look(E(POTION)) == true, "then it is asked")
	run(60)
	for k = 1, quick.N.LOOKS - 1 do quick.N.Look({ spell = 600000 + k, name = "Thing " .. k, slug = "tailoring" }) end
	quick.N.Look({ spell = 600010, name = "Thing", slug = "tailoring" })
	ok, later = quick.N.Look(E(VEST))
	check(ok == false and later > 50 and later <= 60, "too many in a minute: later, and when: " .. tostring(later))
	run(later)
	check(quick.N.Look(E(VEST)) == true, "and then it is")
	run(60)
	-- Whoever comes later hears the questions, not what was looked at.
	n = count("^1Q")
	player("Comes Later", { profs = { tailoring = 280 } })
	run(60)
	check(count("^1Q") - n == 2, "a newcomer hears the two questions asked, not the looks: " .. count("^1Q") - n)
	-- Off: nothing. And who had it on before is told first, once.
	check(#before.notes == 1 and has(before.notes[1].text, "the others see what you look for") and before.db.settings.networkLook == true, "on since before: told, once")
	before.on.PLAYER_LOGIN()
	eq(#before.notes, 1, "not at every login")
	buyer.N.SetOn(false)
	check(buyer.N.Look(E(VEST)) == false, "off: nothing is asked")
	-- (A 0.23 copy does not know the word: it says nothing, and stays up.)
	check(tailor.N.Parse("1K12;18456").op == "K" and tailor.N.Parse("1K12;0") == nil, "read as strictly as the others")
end

-- ----------------------------------- the guild: told, and invited

do
	newWorld()
	local c = player("In Guild", { on = false, guild = "G" })
	check(c.N.Guildmate() == true and #c.notes == 1 and has(c.notes[1].text, "Somebody in your guild already has this addon"), "a copy in the guild: said")
	check(c.N.Guildmate() == false and #c.notes == 1, "once")
	eq(c.sent, 0, "and nothing sent")
	local d = player("Said No", { on = false, guild = "G" })
	check(d.N.Unasked(), "never asked")
	d.N.NotNow()
	check(not d.N.Unasked() and d.N.Guildmate() == false and #d.notes == 0, "who said not now is left alone")
	check(player("Is On", { guild = "G" }).N.Guildmate() == false, "and who has it on")
	-- The invitation: written in the guild's chat, never sent.
	mock.chatOpened = {}
	check(c.N.InviteGuild() == true and #mock.chatOpened == 1, "the chat box opens")
	local line = mock.chatOpened[1].text
	check(line:sub(1, 3) == "/g " and has(line, "free addon") and has(line, "/ac crafters") and #line <= 255, "on the guild's chat: " .. #line)
	eq(#mock.chatSent, 0, "the player sends it")
	local alone = player("No Guild", {})
	check(alone.N.CanInvite() == false and alone.N.InviteGuild() == false and #mock.chatOpened == 1, "no guild: nothing")
	-- (In every language it fits the chat box, whole.)
	local english = c.N.InviteText()
	ns.SetLanguage("it")
	check(#c.N.InviteText() <= 252, "it: the invitation fits: " .. #c.N.InviteText())
	ns.SetLanguage("en")
	for _, lang in ipairs({ "de", "fr", "es" }) do
		local texts
		assert(loadfile("../AzerothCapital/Locales/" .. lang .. ".lua"))("AzerothCapital", { LocaleWanted = function() return true end, AddCatalogue = function(_, t) texts = t end })
		check(type(texts[english]) == "string" and #texts[english] <= 252, lang .. ": the invitation fits: " .. #(texts[english] or ""))
	end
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
	check(a.held and a.held[1] and a.held[2], "the game's «no player named» line of the addon's own whisper is held back, in every chat window")
	check(not a.filter(nil, "CHAT_MSG_SYSTEM", "No player named 'Gone Tailor' is currently playing."), "the next one answers the player's own whisper: shown")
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

-- ------------------------------------------------ who wants to do harm

-- The channels locked with a password by whoever opened them: the game's
-- window for it is closed at once, and none is tried again for a day.
newWorld()
do
	W.password = { AzCapNet = true, AzCapNet2 = true }
	local a = player("Locked One", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(60)
	check(a.popup == nil and a.asked == 2, "a password asked for: the window the player never asked for is closed")
	eq(a.N.channel, "AzCapNet3", "and the third name serves")
	W.password.AzCapNet3 = true
	a.channels[a.numbers.AzCapNet3], a.numbers.AzCapNet3 = false, nil
	run(4 * 3600)
	eq(a.N.state, "fallback", "all three locked: the guild, the group, those met before")
	check(a.asked == 3 and a.popup == nil, "in four hours nobody asks for the password again (" .. a.asked .. ")")
	a.N.Connect()
	run(60)
	eq(a.asked, 3, "nor at the next login")
	W.password = nil
	run(86400)
	eq(a.N.state, "channel", "a day later it is tried again")
	-- Another channel's password is the player's own business.
	a.popup = "Friends"
	a.on.CHANNEL_PASSWORD_REQUEST(nil, "Friends")
	run(5)
	eq(a.popup, "Friends", "the window of another channel is not touched")
end

-- A channel silenced after it worked: its own hello no longer comes back.
newWorld()
do
	local a = player("Silenced One", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(60)
	eq(a.N.channel, "AzCapNet", "it works")
	local joined = a.joined
	run(3600)
	check(a.N.channel == "AzCapNet" and a.joined == joined, "and is left alone while it does")
	W.broken.AzCapNet = true
	run(700)
	check(a.N.state == "channel" and a.N.channel == "AzCapNet2", "silenced: the next one serves")
end

-- Everybody meets on the first channel: a busy or a silent minute at login
-- does not leave a copy alone on another one.
newWorld()
do
	local tailor = player("Busy Tailor", { profs = { tailoring = 300 }, recipes = { VEST } })
	local buyer = player("Some Buyer", {})
	at(15.5, function() for i = 1, 20 do tailor.N.Heard("AzCapNet", "1Q" .. i .. ";" .. VEST, "WHISPER", "Lone Attacker") end end)
	run(90)
	eq(tailor.N.channel, "AzCapNet", "twenty questions while it connects: on the first channel all the same")
	check(buyer.N.Online("Busy Tailor"), "with the others")
	newWorld()
	local a, b = player("Raider One", {}), player("Raider Two", {})
	at(14, function() a.locked = true end)
	at(134, function() a.locked = false end)
	run(200)
	check(a.N.channel == "AzCapNet" and b.N.Online("Raider One"), "a boss fight just after the login: the same")
	-- Put out of the first one (its owner can), back when it can be.
	W.locked = "AzCapNet"
	a.channels[a.numbers.AzCapNet], a.numbers.AzCapNet = false, nil
	run(180)
	eq(a.N.channel, "AzCapNet2", "put out of the first: on the second")
	local joined = a.joined
	run(3 * 3600)
	check(a.joined - joined <= 20, "the way back is tried more and more seldom (" .. a.joined - joined .. " joins in three hours)")
	W.locked = nil
	run(2 * 3600 + 60)
	check(a.N.channel == "AzCapNet" and b.N.Online("Raider One") and a.N.Online("Raider Two"), "and found")
	check(not a.numbers.AzCapNet2, "the other one left")
end

-- A slow game: a join that ends late is waited for, and off is off.
newWorld()
do
	W.joinDelay = 5
	local a = player("Slow Joiner", {})
	run(60)
	check(a.N.channel == "AzCapNet" and not a.numbers.AzCapNet2 and not a.numbers.AzCapNet3, "waited for: one channel, not three")
	a.N.SetOn(false)
	check(not a.numbers.AzCapNet, "off: left")
	a.N.SetOn(true)
	run(1.5)
	a.N.SetOn(false)
	run(60)
	check(not (a.numbers.AzCapNet or a.numbers.AzCapNet2 or a.numbers.AzCapNet3), "off while it joins: left as soon as it is in")
end

-- A question brings its copies (channel, guild): they count once.
newWorld()
do
	local many = {}
	for i = 1, 25 do
		many[i] = 31000 + i
		NAMES[many[i]], MAKES[many[i]] = "Belt " .. i, "tailoring"
	end
	local a = player("Guild Tailor", { guild = "G", profs = { tailoring = 300 }, recipes = many })
	local b = player("Guild Buyer", { guild = "G" })
	run(120)
	for i = 1, 20 do
		b.N.Ask(E(many[i]))
		run(2.9)
	end
	run(60)
	b.N.Ask(E(many[25]))
	run(30)
	eq(select(2, b.N.Asked(many[25])), 1, "twenty questions in a minute from a guildmate: still heard")
	for i = 1, 25 do NAMES[many[i]], MAKES[many[i]] = nil, nil end
end

-- A name with this realm's own is the same player.
newWorld()
do
	local b = player("Same Realm", {})
	run(60)
	b.A.OnChat("CHAT_MSG_CHANNEL", "tailor 300 LFW your mats", "Stitch-Our Realm")
	b.N.Heard("AzCapNet", "1Hk;t300", "CHANNEL", "Stitch")
	eq(names(b.A.For({ slug = "tailoring" })), "Stitch", "one line, not two")
	b.A.Hide("Stitch")
	b.N.Heard("AzCapNet", "1Hk;t300", "CHANNEL", "Stitch-Our Realm")
	eq(names(b.A.For({ slug = "tailoring" })), "", "and hidden under both")
end

-- What a liar says: without the profession it is no answer, and being the
-- first to say it gives no place of honour.
newWorld()
do
	local b = player("Trusting Buyer", {})
	run(60)
	local q = b.N.Ask(E(REAPER))
	b.N.Heard("AzCapNet", "1A" .. q.id .. ";" .. REAPER .. ";", "WHISPER", "Aa Liar")
	b.N.Heard("AzCapNet", "1A" .. q.id .. ";" .. REAPER .. ";c300", "WHISPER", "Bb Liar")
	run(10)
	check(q.n == 0 and #b.notes == 0, "«I can» without the profession is no answer")
	for i = 1, 3 do b.N.Heard("AzCapNet", "1A" .. q.id .. ";" .. REAPER .. ";b300", "WHISPER", "Smith Num" .. i) end
	run(10)
	check(#b.notes == 1 and has(b.notes[1].text, "3 players online say they can make Arcanite Reaper"), "said once, with how many")
	b.N.SetOn(false)
end

-- What people type in the hidden channel nobody sees: it is not read.
newWorld()
do
	local a = player("Reading Smith", { profs = { blacksmithing = 300 }, recipes = { REAPER } })
	run(60)
	local function line(base) return a.on.CHAT_MSG_CHANNEL(nil, "WTB [Arcanite Reaper]", "Some Body", "", "5. " .. base, "", "", 0, 5, base, 0, 1, "Player-1-X") end
	line("AzCapNet")
	line("azcapnet2")
	eq(#a.A.Asks() + #a.notes, 0, "a line typed in the network's channel is no request")
	line("Trade")
	eq(#a.A.Asks(), 1, "the same one in Trade is")
end

-- One player, however busy, takes a little of the list and of the line.
newWorld()
do
	local many = {}
	for i = 1, 40 do
		many[i] = 30000 + i
		NAMES[many[i]], MAKES[many[i]] = "Robe " .. i, "tailoring"
	end
	local a = player("Popular Tailor", { profs = { tailoring = 300 }, recipes = many })
	local b = player("Honest Buyer", { profs = { alchemy = 100 } })
	run(60)
	b.N.Ask(E(many[40]))
	run(10)
	local sent = a.sent
	for i = 1, 39 do
		a.N.Heard("AzCapNet", string.format("1Q%d;%d", i, many[i]), "CHANNEL", "Greedy Asker")
		run(1.5)
	end
	local of = {}
	for _, x in ipairs(a.A.Asks()) do of[x.name] = (of[x.name] or 0) + 1 end
	eq(of["Greedy Asker"], a.A.ASKS_EACH, "39 questions of one player: five in the list")
	eq(of["Honest Buyer"], 1, "and who asked before is still there")
	check(a.sent - sent <= 2 * a.N.ANSWERS + 1, "and few answers leave for them (" .. a.sent - sent .. ")")
	sent = a.sent
	run(120)
	for i = 1, 30 do
		a.N.Heard("AzCapNet", "1Hn;c1", "CHANNEL", "Greedy Asker")
		run(1.5)
	end
	check(a.sent - sent <= a.N.ANSWERS + 1, "nor does saying hello again and again get more (" .. a.sent - sent .. ")")
	-- An answer said again is no newer, and nobody is above the highest skill.
	local q = b.N.Ask(E(VEST))
	b.N.Heard("AzCapNet", "1A" .. q.id .. ";" .. VEST .. ";t999", "WHISPER", "Greedy Asker")
	run(500)
	b.N.Heard("AzCapNet", "1A" .. q.id .. ";" .. VEST .. ";t999", "WHISPER", "Greedy Asker")
	check((b.N.Answered("Greedy Asker", VEST) or 0) >= 499, "an answer repeated keeps its first time")
	eq(b.A.Book()["Greedy Asker"].p.tailoring, 300, "a skill over the game's highest is not written")
	run(200)
	b.N.Ask(E(VEST))
	b.N.Heard("AzCapNet", "1A" .. q.id .. ";" .. VEST .. ";t300", "WHISPER", "Greedy Asker")
	check((b.N.Answered("Greedy Asker", VEST) or 999) < 5, "asked again and answered again: that is new")
	for i = 1, 40 do NAMES[many[i]], MAKES[many[i]] = nil, nil end
end

-- Three who ask without end, and an honest one: the honest one is answered.
newWorld()
do
	local many = {}
	for i = 1, 60 do
		many[i] = 32000 + i
		NAMES[many[i]], MAKES[many[i]] = "Cloak " .. i, "tailoring"
	end
	local a = player("Wanted Tailor", { profs = { tailoring = 300 }, recipes = many })
	local got, asked = 0, 0
	run(60)
	for i = 1, 240 do
		for k = 1, 4 do a.N.Heard("AzCapNet", string.format("1Q%d;%d", i * 4 + k, many[i % 59 + 1]), "WHISPER", "Greedy Num" .. k) end
		if i % 20 == 0 then
			asked = asked + 1
			a.N.Heard("AzCapNet", string.format("1Q%d;%d", 9000 + i, many[60]), "CHANNEL", "Honest Num" .. i)
		end
		run(2.5)
	end
	run(30)
	for _, x in ipairs(W.sent) do if x.chat == "WHISPER" and x.target:find("^Honest") and x.text:find("^1A") then got = got + 1 end end
	eq(got, asked, "with four who ask without end, the honest ones are all answered")
	for i = 1, 60 do NAMES[many[i]], MAKES[many[i]] = nil, nil end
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

-- ------------------------------ a question is said when it has left, not before

do
	local function pair()
		newWorld()
		return player("Buyer One", {}), player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } })
	end
	local function lose(c) for i, n in pairs(c.channels) do if n then c.numbers[n], c.channels[i] = nil, false end end end
	local function heard(t, b, what)
		local q = b.N.open[VEST]
		check(#t.A.Asks() == 1 and q and not q.wait and q.n == 1, what .. ": the tailor has it, once, and answers (" .. #t.A.Asks() .. ", " .. tostring(q and q.wait) .. ", " .. tostring(q and q.n) .. ")")
	end
	local b, t = pair()
	run(60)
	b.locked = true
	b.N.Ask(E(VEST))
	run(5)
	lose(b)
	run(100)
	check(select(3, b.N.Asked(VEST)), "still waiting, and the page knows")
	b.locked = false
	run(300)
	heard(t, b, "asked in a boss fight, the channel lost meanwhile")
	b, t = pair()
	run(90)
	lose(b)
	b.N.Ask(E(VEST))
	run(300)
	heard(t, b, "the channel gone and not noticed yet")
	newWorld()
	W.locked = "AzCapNet"
	b, t = player("Buyer One", {}), player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(120)
	W.locked = nil
	run(b.N.home - W.now - 20)
	b.locked = true
	b.N.Ask(E(VEST))
	run(100)
	b.locked = false
	run(400)
	heard(t, b, "on a spare channel, the way back due in a fight")
	-- The channel does not answer and nobody else is there: it stays, and
	-- leaves once the channel works.
	newWorld()
	t = player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(60)
	W.custom = false
	b = player("Buyer One", {})
	b.N.Ask(E(VEST))
	run(120)
	local ok, later = b.N.Look(E(REAPER))
	check(b.N.state == "fallback" and b.N.open[VEST].wait and ok == false and later ~= nil, "no channel, no guild, no group: it waits, and nothing is looked for")
	W.custom = true
	run(900)
	heard(t, b, "the channel back")
	-- In the guild first, then in the channel once it is there.
	newWorld()
	t = player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(60)
	W.custom = false
	b = player("Buyer One", { guild = "G" })
	b.N.Ask(E(VEST))
	run(120)
	check(not b.N.open[VEST].wait and b.N.open[VEST].room and #t.A.Asks() == 0, "said in the guild alone")
	check(b.N.Look(E(VEST)) == false and b.N.open[VEST].op == "Q", "chosen again meanwhile: still the player's own question")
	run(200)
	check(b.N.Look(E(VEST)) == false and b.N.open[VEST].op == "Q", "minutes later too")
	W.custom = true
	run(900)
	heard(t, b, "then in the channel")
	eq(count("^1Q%d+;" .. VEST .. "$"), 2, "once in the guild, once in the channel")
	-- Who had it in the guild and took it off does not get it again from the
	-- channel; asked anew, they do.
	newWorld()
	W.custom = false
	b, t = player("Buyer One", { guild = "G" }), player("Sews Well", { guild = "G", profs = { tailoring = 300 }, recipes = { VEST } })
	b.N.Ask(E(VEST))
	run(120)
	check(#t.A.Asks() == 1, "heard in the guild")
	t.A.Dismiss(t.A.Asks()[1])
	W.custom = true
	run(900)
	check(b.N.state == "channel" and count("^1Q") >= 2 and #t.A.Asks() == 0, "said again in the channel: not asked twice")
	b.N.Ask(E(VEST))
	run(20)
	eq(#t.A.Asks(), 1, "asked anew: a request")
	-- The channel refuses the messages, the guild does not: said there once.
	newWorld()
	b, t = player("Buyer One", { guild = "G" }), player("Sews Well", { guild = "G", profs = { tailoring = 300 }, recipes = { VEST } })
	run(90)
	W.refuse = "CHANNEL"
	local before = #W.sent
	b.N.Ask(E(VEST))
	run(600)
	local said = 0
	for i = before + 1, #W.sent do if W.sent[i].chat == "GUILD" and W.sent[i].text:find("^1Q") then said = said + 1 end end
	eq(said, 1, "a question the channel refuses: once in the guild")
	check(b.N.Look(E(REAPER)) == true, "a look")
	run(20)
	check(b.N.open[REAPER].out and not b.N.Due(E(REAPER)), "heard in the guild: enough")
	W.refuse = nil
	-- A long fight or battleground: kept, up to two hours.
	b, t = pair()
	b.locked = true
	b.N.Ask(E(VEST))
	run(2100)
	check(select(3, b.N.Asked(VEST)) and b.N.open[VEST].wait, "thirty-five minutes: still there")
	b.locked = false
	run(200)
	heard(t, b, "and then it leaves")
	-- The book off and on, the network never used: its question is still to come.
	local c = player("Book Only", { on = false })
	c.A.SetOn(false)
	c.A.SetOn(true)
	check(c.N.Unasked() and not c.N.On(), "never asked: still to be asked")
	-- (And a network left on with the book off starts with the book.)
	c.db.settings.network, c.db.settings.crafters = true, false
	c.A.SetOn(true)
	run(60)
	eq(c.N.state, "channel", "the book on: the network connects")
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
	local Blocked = ns.Services.Blocked
	ns.Services.Blocked = function(...) if me.blocked then return "chat" end return Blocked(...) end

	eq(N.state, "off", "the addon's own copy is off")
	local function said(cmd)
		mock.printed = {}
		ns.Command(cmd)
		return table.concat(mock.printed, "\n")
	end
	local status = said("network status")
	check(has(status, "Crafters' network: off.") and has(status, "The others on the network see"), "/ac network status: off, and what it would share: " .. status)
	check(not N.On(), "asking does not turn it on")
	U.Open("")
	local p = T.panes.crafters
	check(T.tab == "crafters" and p.netButton:IsShown() and p.netButton:GetText() == "Turn on" and has(p.net:GetText(), "answer by themselves"), "the page's card, off")
	check(not p.question:IsShown(), "nothing chosen: no question")
	-- A thing chosen: the question, by itself, with what the others will see.
	U.Choose(E(VEST))
	run(1)
	local Q = p.question
	check(Q:IsShown() and has(Q.title:GetText(), "Ask the players who have this addon?") and has(Q.shares:GetText(), "see that you are online, your name") and Q.yes:GetText() == "Yes, ask", "a thing chosen: the question, and what is shared")
	check(not p.askNet:IsShown() and p.ask:IsShown(), "in the place of its button; the chat's is there")
	eq(me.sent, 0, "nothing sent so far")
	Q.no:Click()
	run(1)
	check(not Q:IsShown() and not N.On() and p.askNet:IsShown(), "not now: gone, off, its button there")
	U.Choose(nil)
	U.Choose(E(VEST))
	run(1)
	check(not Q:IsShown(), "and no more by itself")
	p.askNet:Click()
	run(1)
	check(Q:IsShown() and not N.On(), "asked by a click: the question again, still off")
	U.Choose(nil)
	run(1)
	check(not Q:IsShown(), "something else chosen: closed")
	p.netButton:Click()
	run(1)
	check(Q:IsShown() and Q.yes:GetText() == "Turn on" and has(Q.title:GetText(), "Turn on the crafters' network?") and not N.On(), "from the card: the question alone")
	U.Choose(E(VEST))
	p.askNet:Click()
	run(1)
	eq(me.sent, 0, "still nothing sent")
	Q.yes:Click()
	check(N.On() and ns.db.settings.network == true and ns.db.settings.networkLook == true, "yes turns it on")
	run(1)
	check(has(p.netTitle:GetText(), "connecting") and p.netButton:GetText() == "Turn off" and not Q:IsShown(), "connecting: " .. tostring(p.netTitle:GetText()))
	eq(p.askNet:GetText(), "Connecting", "and the question waits")
	run(60)
	check(has(p.netTitle:GetText(), "1 online"), "one online: " .. tostring(p.netTitle:GetText()))
	eq(p.askNet:GetText(), "Answers: 1", "asked by itself once connected, and answered")
	check(#tailor.A.Asks() == 1, "the tailor has the request")
	-- With the network on, choosing is enough.
	run(200)
	N.open[VEST], ns.Artisans.Book()["Sews Well"].r = nil, nil
	tailor.A.Dismiss(tailor.A.Asks()[1])
	U.Choose(nil)
	run(3)
	U.Choose(E(VEST))
	run(1)
	check(p.askNet:IsShown() and p.askNet:GetText() == "Ask the network", "and its question's button")
	run(8)
	local seen = U.CrafterLines(10)
	check(has(seen[1][1], "Sews Well") and has(seen[1][2], "has answered") and #tailor.A.Asks() == 0, "chosen: who can make it is there, and was asked nothing")
	local opened
	local Orders = ns.Orders.Open
	ns.Orders.Open = function(who, e) opened = who .. " " .. tostring(e and e.spell) end
	seen[1][5]()
	ns.Orders.Open = Orders
	eq(opened, "Sews Well " .. VEST, "a click on them: the order")
	-- Something nobody has: said to be looked for at once, then nobody.
	run(200)
	U.Choose(E(REAPER))
	run(0.5)
	local none, head, empty = U.CrafterLines(10)
	check(#none == 0 and has(head, "looking for who is online") and has(empty, "shows up here"), "just chosen: looking, not «nobody»: " .. tostring(head) .. tostring(empty))
	run(12)
	none, head, empty = U.CrafterLines(10)
	check(not has(head, "looking") and has(empty, "Nobody has answered yet"), "then nobody has answered: " .. tostring(empty))
	-- Down a list: only what the player stops on is asked, however fast.
	run(200)
	local before = count("^1K")
	for i = 1, 20 do
		U.Choose({ spell = 700000 + i, name = "Thing " .. i, slug = "tailoring" })
		run(0.5)
	end
	N.open[REAPER] = nil
	U.Choose(E(REAPER))
	run(10)
	check(count("^1K") - before == 1 and W.sent[#W.sent].text:find("^1K%d+;" .. REAPER), "twenty passed by, one asked: " .. count("^1K") - before)
	-- The seventh of a minute is asked too, a little later, if it is still there.
	run(120)
	before = count("^1K")
	for i = 1, 7 do
		U.Choose({ spell = 710000 + i, name = "Thing " .. i, slug = "tailoring" })
		run(4)
	end
	eq(count("^1K") - before, 6, "six in half a minute")
	check(U.looking == 710007, "the seventh still to be looked for")
	run(40)
	check(count("^1K") - before == 7 and W.sent[#W.sent].text:find(";710007$"), "and then it is")
	-- The window closed before it was asked (a fight): asked when it is back.
	run(100)
	before = count("^1K")
	U.Choose({ spell = 720001, name = "Thing", slug = "tailoring" })
	run(0.5)
	T.frame:Hide()
	run(10)
	eq(count("^1K") - before, 0, "closed: not asked")
	me.blocked = true
	T.frame:Show()
	U.Refresh()
	run(5)
	none, head = U.CrafterLines(10)
	check(count("^1K") == before and has(head, "waiting"), "a fight: it waits, and says so: " .. tostring(head))
	me.blocked = nil
	run(5)
	eq(count("^1K") - before, 1, "after it: asked")
	run(130)
	before = count("^1K")
	U.Choose({ spell = 720002, name = "Thing", slug = "tailoring" })
	run(0.5)
	T.frame:Hide()
	run(10)
	T.frame:Show()
	U.Refresh()
	run(5)
	check(count("^1K") - before == 1, "open again: asked")
	-- What this character makes itself: nobody is looked for, and it says so.
	local own = A.Own
	A.Own = function() return { "Page Player" }, true end
	U.Choose(E(POTION))
	none, head = U.CrafterLines(10)
	check(U.looking == nil and has(head, "you can make it") and not has(head, "looking"), "one's own: " .. tostring(head))
	A.Own = own
	U.Choose(E(VEST))
	run(200)
	N.open[VEST] = nil
	local function first() local b = p.crafters.rows[1] return b.left and b.left:GetText() or b.text and b.text:GetText() or "" end
	p.askNet:Click()
	run(1)
	check(p.askNet:GetText() == "Asked" or p.askNet:GetText() == "Answers: 1", "asked: " .. tostring(p.askNet:GetText()))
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
	check(p.netButton:GetText() == "Turn on" and not p.netChat:IsShown() and not p.netGuild:IsShown(), "the page follows")
	local sent = me.sent
	run(3000)
	eq(me.sent, sent, "and nothing leaves")
	U.Choose(nil)
	U.Choose(E(VEST))
	run(3)
	check(not p.question:IsShown() and p.askNet:IsShown() and me.sent == sent, "turned off on purpose: the question does not come back by itself")
	check(ns.News.Run("network") ~= false, "a click on the guild's news")
	run(1)
	check(p.question:IsShown() and p.question.yes:GetText() ~= nil and not N.On(), "the page with the question open")
	U.Answer(false)
	run(1)
	check(not p.question:IsShown(), "closed")
	-- The command alone, off: the question, not the network on.
	said("network")
	run(1)
	check(p.question:IsShown() and not N.On() and me.sent == sent, "/ac network, off: the page with its question")
	-- In a low window it takes the place of what is around it, whole.
	local ask = N.Question
	for _, long in ipairs({ 1, 1.5 }) do
		N.Question = function(e)
			local title, what, shares = ask(e)
			return title, what .. what:sub(1, math.floor(#what * (long - 1))), shares .. shares:sub(1, math.floor(#shares * (long - 1)))
		end
		for _, size in ipairs({ { 640, 420 }, { 700, 460 }, { 760, 480 }, { 900, 600 }, { 1200, 800 } }) do
			T.Resize(size[1], size[2])
			U.Refresh()
			local q = p.question
			check(q:IsShown() and q.top + q.tall <= p.h and q.top >= 28, string.format("%dx%d: the question fits: %d + %d in %d", size[1], size[2], q.top, q.tall, p.h))
			local free = q.top >= 160
			check((p.crafters.title:GetText() ~= "") == free and p.ask:IsShown() == (q.top >= 112), "and nothing shows under it")
		end
	end
	N.Question = ask
	U.Answer(false)
	run(1)
	check(p.ask:IsShown() and p.cost:IsShown() and p.verdict:IsShown() and p.crafters.title:GetText() ~= "", "closed: everything back")
	-- The question opened, the network turned on elsewhere: it is answered.
	p.netButton:Click()
	said("network on")
	run(100)
	check(count("^1K%d+;" .. VEST) > 0 and U.asked == nil and N.Asked(VEST) ~= nil, "turned on by the command: what is on the page is looked for")
	p.netButton:Click()
	run(1)
	check(not N.On() and not p.question:IsShown(), "turned off: no question")
	check(first() ~= nil, "the list drawn")
end

-- --------------------------------------- «tell me when they are back»

do
	newWorld()
	local buyer = player("Looks Around", {})
	local tailor = player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(60)
	local function told() local n = 0 for _, x in ipairs(buyer.notes) do if x.key == "crafterback" then n = n + 1 end end return n end
	check(buyer.A.Book()["Sews Well"] ~= nil, "in the book")
	tailor.N.Bye()
	tailor.online = false
	run(5)
	buyer.A.Wait("Sews Well", VEST)
	local sent = #W.sent
	run(1200)
	check(told() == 0 and buyer.A.Waits("Sews Well"), "not there: still waited for")
	local asked = 0
	for i = sent + 1, #W.sent do if W.sent[i].text:find("^1Q") or W.sent[i].text:find("^1K") then asked = asked + 1 end end
	eq(asked, 0, "waiting asks nobody anything")
	-- The game started again: a new copy, the same player.
	W.clients[2] = nil
	player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } })
	run(60)
	check(told() == 1 and not buyer.A.Waits("Sews Well"), "back in the game: told, once")
	run(1500)
	eq(told(), 1, "and never again")
end

X.finish("network")
