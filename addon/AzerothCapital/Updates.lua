-- Azeroth Capital — knowing that a newer version is out. The game gives an
-- addon no way to reach the internet, so it learns of one three ways:
--
--  * the app, when there is one: AppData's `latest`, the newest release its
--    own check found;
--  * other players with the addon, in the guild and the group: each copy
--    says its version on the addon channel (hidden: no chat line, only the
--    number, nothing about the player, no name kept), and a newer one is
--    noted;
--  * its own age: a release more than five weeks old reminds, at most once
--    a week, to look for a new one, unless the app checked lately.
--
-- One line in chat, once a session for a version, never in combat. The
-- options' "New versions" switch (`versionCheck` = false) turns all of it
-- off: nothing is sent and nothing listened to.

local _, ns = ...
local U = {}
ns.Updates = U

U.PREFIX = "AzerothCapital"
U.PROTO = "v1"
local OLD = 35 * 86400 -- a release this old reminds
local NAG = 7 * 86400 -- at most once in this time
local APP_FRESH = 7 * 86400 -- an app export this recent checked for us
local PEER_KEEP = 60 * 86400 -- a version heard from two players or more, kept this long
local PEER_ONE = 7 * 86400 -- and from one alone: anybody can say a number
local APP_AFTER = 2 * 86400 -- the app looks once a day: what it does not know so long after was made up
local PEER_LINES = 3 -- lines a session about versions only players say
local PATCHES = 20 -- patch numbers believed past this copy's
local GAP = 90 -- seconds between two sends on one channel
local RETRIES = 5 -- how often one the game refused is tried again
local CHANNELS = { GUILD = true, PARTY = true, RAID = true, INSTANCE_CHAT = true }

-- ns.released is the release's time (unix), stamped by the packaging
-- script; nil in a copy from the source.

-- What is kept (SavedVariables `updates`): read without making it, made
-- only to write in it.
local function kept()
	local db = ns.db
	return db and type(db.updates) == "table" and db.updates or {}
end
local function keep()
	local db = ns.db
	if not db then return {} end
	if type(db.updates) ~= "table" then db.updates = {} end
	return db.updates
end

function U.On()
	return ns.db ~= nil and ns.db.settings.versionCheck ~= false
end

function U.Toggle()
	local s = ns.db.settings
	if s.versionCheck == false then s.versionCheck = nil else s.versionCheck = false end
	if U.On() then U.Register() end
	return U.On()
end

-- "1.12.3" → { 1, 12, 3 }; nil for anything else.
function U.Parse(v)
	if type(v) ~= "string" or #v > 16 then return nil end
	local a, b, c = v:match("^(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	return { tonumber(a), tonumber(b), tonumber(c) }
end

-- Whether version `b` is newer than version `a`.
function U.Newer(a, b)
	local x, y = U.Parse(a), U.Parse(b)
	if not (x and y) then return false end
	for i = 1, 3 do
		if y[i] ~= x[i] then return y[i] > x[i] end
	end
	return false
end

-- A version another player says: newer than this copy, and within reach
-- of it (a made-up "99.0.0", or a patch no release has, is not believed).
function U.Plausible(v)
	local mine, p = U.Parse(ns.version), U.Parse(v)
	if not (mine and p) or not U.Newer(ns.version, v) then return false end
	if p[3] > mine[3] + PATCHES then return false end
	if p[1] == mine[1] then return p[2] <= mine[2] + 3 end
	return p[1] == mine[1] + 1 and p[2] <= 2
end

-- The newest version known to be out, and where it was learnt ("app" or
-- "players"); nil when none is newer than this copy.
function U.Latest()
	local best, from
	local d = ns.AppFile and ns.AppFile()
	local app = d and d.latest
	if U.Newer(ns.version, app) then best, from = app, "app" end
	local peer = kept().peer
	local at = type(peer) == "table" and tonumber(peer.at) or 0
	local wrong = U.Parse(app) and (tonumber(d.generated) or 0) - at > APP_AFTER
	if type(peer) == "table" and U.Plausible(peer.v) and not wrong and ns.Now() - at < (peer.sure and PEER_KEEP or PEER_ONE)
		and (not best or U.Newer(best, peer.v)) then
		best, from = peer.v, "players"
	end
	return best, from
end

local function outLine(v)
	return string.format(ns.T("È uscita Azeroth Capital %s (questo addon è la %s): aggiornalo con l'app o da CurseForge.",
		"Azeroth Capital %s is out (this addon is %s): update it with the app or from CurseForge."), v, ns.version)
end

-- The reminder of an old release, when it is due (and then not again for
-- a week); nil otherwise.
function U.AgeLine()
	local released = tonumber(ns.released)
	if not released then return nil end
	local now = ns.Now()
	if now - released < OLD then return nil end
	-- The app checked lately and found nothing newer: nothing to remind.
	local d = ns.AppFile and ns.AppFile()
	if d and tonumber(d.generated) and now - tonumber(d.generated) < APP_FRESH then return nil end
	if tonumber(kept().nag) and now - kept().nag < NAG then return nil end
	keep().nag = now
	local weeks = math.floor((now - released) / (7 * 86400))
	return string.format(ns.T("Questo Azeroth Capital (%s) ha %d settimane: guarda se ne è uscito uno nuovo, con l'app o su CurseForge.",
		"This Azeroth Capital (%s) is %d weeks old: see whether a newer one is out, with the app or on CurseForge."), ns.version, weeks)
end

local told = {} -- versions said this session

-- The login's line about versions (Session.lua prints it with the others):
-- a newer one out, else the age reminder when due; nil for none.
function U.LoginLine()
	if not U.On() then return nil end
	local v = U.Latest()
	if v then
		told[v] = true
		return outLine(v)
	end
	return U.AgeLine()
end

-- /ac version: this copy, and what is known of a newer one.
function U.Report()
	local v, from = U.Latest()
	if not U.On() then
		ns.Print(string.format(ns.T("questa è la versione %s; gli avvisi delle nuove versioni sono spenti (Opzioni › Avanzate › Nuove versioni).",
			"this is version %s; new version notices are off (Options › Advanced › New versions)."), ns.version))
	elseif v then
		local where = from == "app" and ns.T("lo dice l'app", "the app says so") or ns.T("l'ha chi usa l'addon in gilda o nel gruppo", "players using the addon in the guild or the group have it")
		ns.Print(outLine(v) .. " (" .. where .. ")")
	else
		ns.Print(string.format(ns.T("questa è la versione %s: nessuna più recente, per quanto sanno l'app e chi usa l'addon in gilda e nel gruppo.",
			"this is version %s: none newer, as far as the app and players using the addon in the guild and the group know."), ns.version))
	end
end

-- A newer version heard while playing: once, in the news feed, after
-- combat.
local pending
local lines = 0
local function say(v)
	if told[v] or not U.On() or lines >= PEER_LINES then return end
	if InCombatLockdown and InCombatLockdown() then
		pending = v
		return
	end
	told[v], lines = true, lines + 1
	ns.Notify("update", outLine(v), { key = "update" })
end

ns.On("PLAYER_REGEN_ENABLED", function()
	if pending then
		local v = pending
		pending = nil
		say(v)
	end
end)

-- ---------------------------------------------------------------- the channel

local sent = {} -- channel → when this copy last said its version there

local function clock()
	if GetTime then return GetTime() end
	return ns.Now()
end

-- `again`: how many times the game has refused it already.
function U.Send(channel, again)
	if not (U.On() and CHANNELS[channel]) then return false end
	if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return false end
	local now = clock()
	if sent[channel] and now - sent[channel] < GAP then return false end
	sent[channel] = now
	local ok, r = pcall(C_ChatInfo.SendAddonMessage, U.PREFIX, U.PROTO .. ":" .. ns.version, channel)
	if ok and (r == nil or r == true or r == 0) then return true end
	-- (Too many messages at once, or a boss fight: said later, a few times.)
	again = (again or 0) + 1
	if again <= RETRIES and C_Timer and C_Timer.After then C_Timer.After(GAP + 1, function() ns.Safe(U.Send, channel, again) end) end
	return false
end

local function groupChannel()
	if IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
	if IsInRaid and IsInRaid() then return "RAID" end
	if IsInGroup and IsInGroup() then return "PARTY" end
	return nil
end

local registered = false
function U.Register()
	if registered or not (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) then return end
	registered = pcall(C_ChatInfo.RegisterAddonMessagePrefix, U.PREFIX) and true or false
end

-- Says the version to the guild and the group it is in.
function U.Announce()
	if not U.On() then return end
	U.Register()
	if IsInGuild and IsInGuild() then U.Send("GUILD") end
	local g = groupChannel()
	if g then U.Send(g) end
end

local saidBy = {} -- version → who said it first, this session (in memory only)

-- A message on the addon channel: another copy's version. Only from the
-- guild and the group: anyone can whisper an addon.
function U.Heard(prefix, text, channel, sender)
	if ns.Secret(prefix) or ns.Secret(text) or ns.Secret(channel) or ns.Secret(sender) then return end
	if prefix ~= U.PREFIX or not CHANNELS[channel] or not U.On() or type(text) ~= "string" then return end
	local v = text:match("^" .. U.PROTO .. ":(%d+%.%d+%.%d+)$")
	if not v then return end
	local who = sender
	if Ambiguate and type(sender) == "string" then who = Ambiguate(sender, "none") end
	-- (The game gives this copy its own message back, with the surname.)
	if ns.Network and ns.Network.IsMe(who) or UnitName and who == UnitName("player") then return end
	if channel == "GUILD" and ns.Network then ns.Network.Guildmate() end
	if U.Plausible(v) then
		-- Kept: the newest heard lately (an older one does not replace it).
		-- One said by two players is sure; one said by a single player never
		-- takes the place of a sure one.
		local s = keep()
		local old = type(s.peer) == "table" and s.peer or nil
		local fresh = old and ns.Now() - (tonumber(old.at) or 0) < (old.sure and PEER_KEEP or PEER_ONE)
		if saidBy[v] == nil then
			local n = 0
			for _ in pairs(saidBy) do n = n + 1 end
			if n < 50 then saidBy[v] = who or "" end
		end
		local sure = saidBy[v] ~= nil and saidBy[v] ~= (who or "") or fresh and old.v == v and old.sure or nil
		if not fresh or old.v == v or U.Newer(old.v, v) and (sure or not old.sure) then s.peer = { v = v, at = ns.Now(), sure = sure } end
		say(v)
	elseif U.Newer(v, ns.version) then
		-- An older copy: tell it ours, on the same channel (at most once
		-- in a while).
		U.Send(channel)
	end
end

ns.On("CHAT_MSG_ADDON", function(_, prefix, text, channel, sender)
	U.Heard(prefix, text, channel, sender)
end)

ns.On("PLAYER_LOGIN", function()
	if not U.On() then return end
	U.Register()
	-- After the login's own lines, and once the guild roster is there.
	if C_Timer and C_Timer.After then
		C_Timer.After(20, function() ns.Safe(U.Announce) end)
	else
		ns.Safe(U.Announce)
	end
end)

-- Joining a group, or the group growing: the newcomers hear it.
local members = 0
ns.On("GROUP_ROSTER_UPDATE", function()
	local n = GetNumGroupMembers and GetNumGroupMembers() or 0
	local grew = n > members
	members = n
	if not (grew and n > 1 and U.On()) then return end
	if C_Timer and C_Timer.After then
		C_Timer.After(5, function()
			local g = groupChannel()
			if g then ns.Safe(U.Send, g) end
		end)
	end
end)
