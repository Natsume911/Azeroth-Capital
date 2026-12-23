-- Tests of the weekly card of shared results (Share.lua): the same text as
-- the app from the same save, nothing of the player in it, the install's
-- number and secret made once, the version noted by week, /ac share only
-- shows a text to copy. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_share.lua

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

local function read(path)
	local f = assert(io.open(path, "rb"))
	local text = f:read("*a")
	f:close()
	return text
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.T = function(_, en) return en end
local S = ns.Share

-- ------------------------------------------------------- the shared save

local NOW = 1798027200 -- Wednesday 23 December 2026, 12:00 UTC
local env = {}
local chunk = assert(loadfile("../../fixtures/share_save.lua"))
setfenv(chunk, env)
chunk()
local save = env.AzerothCapitalDB
local expected = read("../../fixtures/share_body.json")
local text = S.Body(save.share.id, S.Cards(save, NOW))
check(text == expected, "the shared save makes the shared text, as the app writes it (fixtures/share_body.json)")
if text ~= expected then io.stderr:write(text) end
for _, private in ipairs({ "Liraen", "Ashwood", "Realm", "Player%-", "1234567", "17979", "DemoSecret" }) do
	check(not text:find(private), private .. " is not in the card")
end
local withKey = S.Body(save.share.id, S.Cards(save, NOW), save.share.key)
check(withKey:find('"key": "' .. save.share.key .. '"', 1, true) ~= nil, "the text to paste carries the secret for the page")
check(withKey:gsub('  "key": "%w+",\n', "") == expected, "and nothing else more")

-- A place's minutes are those of everything farmed there: so are its counts,
-- also of what was seen too few times to be named.
local herbs = { characters = { a = { level = 24, farm = { s = { { m = 1433, at = NOW - 3600, e = NOW - 1000, s = 1800, l = 24, src = {
	h2447 = "6;0;2447:12", h765 = "4;0;", h785 = "3;0;", m2770 = "4;0;", o1731 = "2;0;", c117 = "3;0;", s117 = "2;0;", x0 = "1;0;", f1433 = "2;0;" } } } } } } }
local row = S.Cards(herbs, NOW)[1].farm[1]
check(#row.sources == 1 and row.sources[1][1] == "h2447", "a herb seen four times is not named")
check(row.nodes == 19 and row.kills == 3 and row.casts == 2, "but it is among the nodes of those minutes: " .. row.nodes .. ", " .. row.kills .. ", " .. row.casts)

-- ------------------------------------------------------------- the weeks

for at, week in pairs({ [0] = "1970-W01", [1797811199] = "2026-W51", [1797811200] = "2026-W52", [1798934400] = "2026-W53", [1799020800] = "2027-W01", [1735516800] = "2025-W01" }) do
	check(S.WeekName(S.WeekIndex(at)) == week, "the week of " .. at .. ": " .. S.WeekName(S.WeekIndex(at)))
end

-- ----------------------------------------------------------- the install

local id, key = ns.db.share.id, ns.db.share.key
check(type(id) == "string" and #id == 22 and not id:find("%W"), "a random number of 22 letters and digits")
check(type(key) == "string" and #key == 43 and not key:find("%W"), "a secret of 43")
mock.fire("PLAYER_LOGOUT")
check(ns.db.share.id == id and ns.db.share.key == key, "made once")
local other = { share = { id = "x", key = key } }
S.Identity(other)
check(#other.share.id == 22 and other.share.id ~= id and other.share.key ~= key, "a broken one is made again")

local version = ns.version
ns.version = "0.20.0"
local db = { client = { build = "71400" }, share = { w = { ["2026-W40"] = { v = "0.19.0" }, ["2026-W51"] = { v = "0.19.0" } } } }
S.Note(db, NOW)
check(db.share.w["2026-W52"].v == "0.20.0" and db.share.w["2026-W52"].b == 71400, "this week's version and build")
check(db.share.w["2026-W51"].v == "0.19.0" and db.share.w["2026-W40"] == nil, "the last week's kept, an old one gone")
ns.version = version

-- ------------------------------------------------------------- /ac share

local said = {}
local print_ = print
print = function(...) said[#said + 1] = table.concat({ ... }, " ") end -- luacheck: ignore
local sent = 0
for _, name in ipairs({ "SendChatMessage", "SendAddonMessage" }) do
	_G[name] = function() sent = sent + 1 end
end
local shown
local copy = ns.Items.Copy
ns.Items.Copy = function(body, title) shown = { body = body, title = title } return copy(body, title) end
for _, c in pairs(ns.db.characters) do c.farm, c.posts, c.ends, c.learn, c.goals = nil, nil, nil, nil, nil end
ns.db.crateFavor, ns.db.disenchants = nil, nil
SlashCmdList.AZEROTHCAPITAL("share")
check(shown == nil and table.concat(said, "\n"):find("Nothing to share yet", 1, true) ~= nil, "nothing happened: said, no window")
ns.db.crateFavor = { { q = 91901, c = 248767, n = 10, at = ns.Now() - 60 } }
said = {}
SlashCmdList.AZEROTHCAPITAL("share")
check(shown and shown.body:find('"crate": 248767', 1, true) and shown.body:find(id, 1, true) and shown.body:find(key, 1, true), "the card's text in the copy box")
check(shown and shown.title:find("azerothcapital.com/share", 1, true) ~= nil, "where to paste it")
check(table.concat(said, "\n"):find("nothing is sent from here", 1, true) ~= nil, "nothing is sent: said")
check(sent == 0, "and nothing was")
print = print_ -- luacheck: ignore

-- An odd save never breaks the card.
check(#S.Cards({ characters = { a = 1, b = { farm = 3, posts = { 5 }, ends = { {} }, goals = { "::::" }, learn = { o = { "x" } } } }, crateFavor = { 7 }, disenchants = { log = { {} } } }, NOW) == 0, "an odd save makes no card")

io.write(string.format("share tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
