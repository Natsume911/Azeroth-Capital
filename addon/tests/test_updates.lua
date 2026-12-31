-- Tests of knowing a newer version is out (Updates.lua): the app's word,
-- the version heard from other copies on the hidden addon channel (guild,
-- group), the reminder of an old release, the switch that turns it all
-- off, and what is kept (a version and a time, never a name). Lua 5.1:
--
--   cd addon/tests && lua5.1 test_updates.lua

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
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

-- Timers that wait: run only when the clock reaches them.
local timers = {}
C_Timer = { After = function(delay, f) timers[#timers + 1] = { at = mock.now + math.ceil(delay or 0), f = f } end }
local function run(seconds)
	local stop = mock.now + math.ceil(seconds or 0)
	for _ = 1, 10000 do
		local best
		for j, t in ipairs(timers) do
			if t.at <= stop and (not best or t.at < timers[best].at) then best = j end
		end
		if not best then break end
		local t = table.remove(timers, best)
		if t.at > mock.now then mock.now = t.at end
		t.f()
	end
	if stop > mock.now then mock.now = stop end
end
-- The game's clock in seconds (the channel's pause between two sends).
GetTime = function() return mock.now end

local function printedSince(n)
	local out = {}
	for i = n + 1, #mock.printed do out[#out + 1] = mock.printed[i] end
	return out
end
local function anyHas(lines, part)
	for _, l in ipairs(lines) do if has(l, part) then return true end end
	return false
end

mock.guild = true
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
AzerothCapitalAppData = nil
local U = ns.Updates
-- What the addon said since `mark()`: in chat (a command's answer) and in
-- the news feed (a version heard while playing goes there, not in chat).
local function mark() return { #mock.printed, #ns.News.session } end
local function saidSince(m)
	local out = printedSince(m[1])
	for i = m[2] + 1, #ns.News.session do out[#out + 1] = ns.News.session[i].text end
	return out
end
check(U ~= nil and ns.MissingFiles and #ns.MissingFiles() == 0, "the files load")
check(U.On(), "on by default")
check(ns.Options and ns.Options.State("versionCheck"), "the options' New versions switch is on")
local mine = ns.version
check(U.Parse(mine) ~= nil, "the addon's own version reads: " .. tostring(mine))
local p = U.Parse(mine)
local nextMinor = string.format("%d.%d.0", p[1], p[2] + 1)
local nextPatch = string.format("%d.%d.%d", p[1], p[2], p[3] + 1)
local older = p[3] > 0 and string.format("%d.%d.%d", p[1], p[2], p[3] - 1) or string.format("%d.%d.0", p[1], math.max(p[2] - 1, 0))

-- Versions.
check(U.Newer("0.12.1", "0.13.0") and U.Newer("0.12.1", "0.12.2") and U.Newer("0.9.9", "0.10.0"), "newer, by numbers not letters")
check(not U.Newer("0.12.1", "0.12.1") and not U.Newer("0.13.0", "0.12.9"), "the same or older is not newer")
check(not U.Newer("0.12.1", "0.13") and not U.Newer("0.12.1", "x") and not U.Newer("0.12.1", nil), "anything not a version is not newer")
check(U.Plausible(nextMinor) and U.Plausible(nextPatch), "the next versions are believed")
check(not U.Plausible("99.0.0") and not U.Plausible(string.format("%d.%d.0", p[1], p[2] + 9)), "a made-up jump is not believed")
check(not U.Plausible(mine) and not U.Plausible(older), "the same or an older one is no news")

-- Login, a copy from the source (no release time), no app, nobody heard:
-- nothing said; 20 seconds later the version goes to the guild.
local n = mark()
mock.fire("PLAYER_LOGIN")
run(10)
check(not anyHas(saidSince(n), "è uscita") and not anyHas(saidSince(n), "is out") and not anyHas(saidSince(n), "weeks old") and not anyHas(saidSince(n), "settimane"), "nothing to say at login")
check(mock.addonPrefixes[U.PREFIX] == true, "the prefix is registered")
check(#mock.addonSent == 0, "nothing sent before the guild roster is there")
run(15)
check(#mock.addonSent == 1 and mock.addonSent[1].channel == "GUILD" and mock.addonSent[1].text == "v1:" .. mine and mock.addonSent[1].prefix == "AzerothCapital",
	"the version goes to the guild, on the hidden addon channel")
check(#mock.chatSent == 0, "no chat message, ever")

-- The game gives this copy its own message back, with the surname: nobody
-- else in the guild has said anything.
do
	local real = UnitName
	UnitName = function(unit) if unit == "player" then return mock.player.name, "Dale" end return real(unit) end
	local before = mark()
	local sent = #mock.addonSent
	mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. mine, "GUILD", mock.player.name .. " Dale")
	mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. mine, "GUILD", mock.player.name .. " Dale-Silvermoon")
	check(#saidSince(before) == 0 and not ns.db.settings.networkGuild and #mock.addonSent == sent, "one's own message is nobody in the guild")
	UnitName = real
	-- (Told so by mistake by an older version: a real copy is said once.)
	ns.db.settings.networkGuild = true
end

-- Another copy, newer: one line, kept as a version and a time.
n = mark()
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. nextMinor, "GUILD", "Thalor-Silvermoon")
local said = saidSince(n)
-- (A copy in the guild: the crafters' network named too, once; Network.lua.)
check(has(said[1], "Nella tua gilda c'è chi ha già questo addon") and ns.db.settings.networkGuild == 2, "somebody in the guild has it: said")
check(#said == 2 and has(said[2], nextMinor) and has(said[2], mine), "a newer version heard: one line with both versions: " .. table.concat(said, " / "))
check(AzerothCapitalDB.updates.peer.v == nextMinor and AzerothCapitalDB.updates.peer.at == mock.now, "kept: the version and when")
local kept = ""
for k, v in pairs(AzerothCapitalDB.updates) do kept = kept .. tostring(k) .. "=" .. (type(v) == "table" and (tostring(v.v) .. "@" .. tostring(v.at)) or tostring(v)) .. ";" end
check(not has(kept, "Thalor") and not has(kept, "Silvermoon"), "no name kept: " .. kept)
n = mark()
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. nextMinor, "PARTY", "Brenna")
check(#saidSince(n) == 0, "the same version again: nothing more this session")
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. nextPatch, "GUILD", "Brenna")
check(AzerothCapitalDB.updates.peer.v == nextMinor, "an older one heard after does not replace the newest")

-- Not believed, not ours, not for us.
n = mark()
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:99.0.0", "GUILD", "Prank")
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. nextMinor .. "; rm", "GUILD", "Prank")
mock.fire("CHAT_MSG_ADDON", "OtherAddon", "v1:" .. string.format("%d.%d.0", p[1], p[2] + 2), "GUILD", "Someone")
check(#saidSince(n) == 0 and AzerothCapitalDB.updates.peer.v == nextMinor, "a made-up version, a broken message, another addon's prefix: ignored")
-- Anyone can whisper an addon: only the guild and the group are heard.
local three = string.format("%d.%d.0", p[1], p[2] + 3)
for _, channel in ipairs({ "WHISPER", "CHANNEL", "SAY", "YELL", "UNKNOWN" }) do mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. three, channel, "Prank") end
check(#saidSince(n) == 0 and AzerothCapitalDB.updates.peer.v == nextMinor, "a stranger's whisper is not heard")
-- A patch number no release has, a new one each time.
for i = 1, 20 do mock.fire("CHAT_MSG_ADDON", "AzerothCapital", string.format("v1:%d.%d.%d", p[1], p[2], 5000 + i), "GUILD", "Prank") end
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", string.format("v1:%d.%d.99999999", p[1], p[2] + 1), "GUILD", "Prank")
check(#saidSince(n) == 0 and AzerothCapitalDB.updates.peer.v == nextMinor, "a made-up patch number is not believed")
-- A value the game keeps secret is left alone, without an error.
local secret, errors = {}, #(AzerothCapitalDB.errors or {})
issecretvalue = function(v) return v == secret end
mock.fire("CHAT_MSG_ADDON", secret, secret, secret, secret)
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", secret, "GUILD", "Someone")
issecretvalue = nil
check(#saidSince(n) == 0 and #(AzerothCapitalDB.errors or {}) == errors, "a secret message: ignored")
local sends = #mock.addonSent
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. older, "GUILD", mock.player.name .. "-Silvermoon")
check(#mock.addonSent == sends, "its own message is not answered")

-- An older copy in the group: it is told ours, once in a while.
mock.group = "party"
sends = #mock.addonSent
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. older, "PARTY", "Oldtimer")
check(#mock.addonSent == sends + 1 and mock.addonSent[#mock.addonSent].channel == "PARTY", "an older copy is answered on its channel")
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. older, "PARTY", "Oldtimer2")
check(#mock.addonSent == sends + 1, "not again within the pause")
run(120)
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. older, "PARTY", "Oldtimer3")
check(#mock.addonSent == sends + 2, "again after the pause")
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. older, "WHISPER", "Oldtimer4")
check(#mock.addonSent == sends + 2, "never on a whisper or another channel")

-- The group grows: the newcomers hear it, in a raid on the raid.
run(120)
mock.group, mock.groupSize = "raid", 6
sends = #mock.addonSent
mock.fire("GROUP_ROSTER_UPDATE")
run(10)
check(#mock.addonSent == sends + 1 and mock.addonSent[#mock.addonSent].channel == "RAID", "a bigger group: the version goes to the raid")
mock.groupSize = 5
mock.fire("GROUP_ROSTER_UPDATE")
run(10)
check(#mock.addonSent == sends + 1, "someone leaving: nothing sent")

-- In combat, a newer version waits for the end of the fight.
local inCombat = true
InCombatLockdown = function() return inCombat end
local twoAhead = string.format("%d.%d.0", p[1], p[2] + 2)
n = mark()
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. twoAhead, "RAID", "Healer")
check(#saidSince(n) == 0, "nothing said in combat")
inCombat = false
mock.fire("PLAYER_REGEN_ENABLED")
check(#saidSince(n) == 1 and has(saidSince(n)[1], twoAhead), "said after the fight")
InCombatLockdown = function() return false end

-- The next login: the newest heard lately is said with the others; one that
-- a single player said does not hide one that two did, until another says it.
check(has(U.LoginLine(), nextMinor) and not has(U.LoginLine(), twoAhead), "one player alone does not take the place of a version two said")
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. twoAhead, "RAID", "Healer")
check(not has(U.LoginLine(), twoAhead), "nor by saying it twice")
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. twoAhead, "RAID", "Tank")
check(has(U.LoginLine(), twoAhead), "the login line names the newest version heard")

-- The app's word: AppData `latest`.
AzerothCapitalDB.updates.peer = nil
AzerothCapitalAppData = { version = 3, generated = mock.now, latest = nextPatch, prices = {} }
local v, from = U.Latest()
check(v == nextPatch and from == "app", "the app's latest is known")
n = #mock.printed
ns.Command("version")
check(#printedSince(n) == 1 and has(printedSince(n)[1], nextPatch), "/ac version says it")
AzerothCapitalAppData = { version = 3, generated = mock.now, latest = mine, prices = {} }
check(U.Latest() == nil, "the app's latest is this one: nothing newer")
n = #mock.printed
ns.Command("version")
check(#printedSince(n) == 1 and has(printedSince(n)[1], mine), "/ac version: this one, none newer")

-- Two made-up characters in one group are «two players»: what the app does
-- not know days later was made up; what it could not know yet stays.
for _, who in ipairs({ "Prank", "Prankster" }) do mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. nextMinor, "RAID", who) end
check(U.Latest() == nextMinor, "two players say a newer one, the app does not know it yet: said")
mock.now = mock.now + 86400
AzerothCapitalAppData.generated = mock.now
check(U.Latest() == nextMinor, "(the app looks once a day: a day later still said)")
mock.now = mock.now + 2 * 86400
check(U.Latest() == nextMinor, "(the app closed since: still said)")
AzerothCapitalAppData.generated = mock.now
check(U.Latest() == nil, "three days later the app knows of none: not said for two months")
AzerothCapitalAppData.latest = nil
check(U.Latest() == nextMinor, "(an app that says no version decides nothing)")
AzerothCapitalDB.updates.peer = nil

-- What the game refuses (too many messages at once, a boss fight) is said
-- a little later, a few times and no more.
do
	run(200)
	local real, asked, refuse = C_ChatInfo.SendAddonMessage, 0, 2
	C_ChatInfo.SendAddonMessage = function(...)
		asked = asked + 1
		if asked <= refuse then return 3 end
		real(...)
		return 0
	end
	sends = #mock.addonSent
	check(U.Send("RAID") == false and #mock.addonSent == sends, "refused")
	run(300)
	check(asked == 3 and #mock.addonSent == sends + 1, "said at the third try: " .. asked)
	run(600)
	check(asked == 3, "and not again")
	asked, refuse = 0, 1000
	U.Send("RAID")
	run(5000)
	check(asked == 6, "always refused: given up: " .. asked)
	C_ChatInfo.SendAddonMessage = real
	run(200)
end

-- The reminder of an old release.
AzerothCapitalAppData = nil
ns.released = mock.now - 40 * 86400
AzerothCapitalDB.updates.nag = nil
local line = U.LoginLine()
check(has(line, mine) and (has(line, "5 weeks") or has(line, "5 settimane")), "40 days old: reminded, with the weeks: " .. tostring(line))
check(U.LoginLine() == nil, "not again the same week")
mock.now = mock.now + 8 * 86400
check(U.LoginLine() ~= nil, "again a week later")
mock.now = mock.now + 8 * 86400
AzerothCapitalAppData = { version = 3, generated = mock.now - 86400, prices = {} }
check(U.LoginLine() == nil, "the app checked yesterday and found nothing newer: no reminder")
AzerothCapitalAppData = nil
ns.released = mock.now - 10 * 86400
AzerothCapitalDB.updates.nag = nil
check(U.LoginLine() == nil, "ten days old: no reminder")
ns.released = nil

-- Off: nothing sent, nothing listened to, nothing said.
check(ns.Options.Toggle("versionCheck") == false and AzerothCapitalDB.settings.versionCheck == false, "the switch turns it off")
sends = #mock.addonSent
n = mark()
mock.fire("CHAT_MSG_ADDON", "AzerothCapital", "v1:" .. string.format("%d.%d.0", p[1], p[2] + 3), "GUILD", "Someone")
U.Announce()
run(200)
mock.fire("GROUP_ROSTER_UPDATE")
run(10)
check(#mock.addonSent == sends and #saidSince(n) == 0, "off: nothing sent, nothing said")
check(U.LoginLine() == nil, "off: no login line")
ns.Command("version")
check(has(mock.printed[#mock.printed], "off") or has(mock.printed[#mock.printed], "spenti"), "/ac version says the notices are off")
check(ns.Options.Toggle("versionCheck") == true and AzerothCapitalDB.settings.versionCheck == nil, "and back on")

check(#mock.chatSent == 0, "SendChatMessage never called")

io.write(string.format("test_updates: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
