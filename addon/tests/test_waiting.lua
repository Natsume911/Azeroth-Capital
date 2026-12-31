-- An update while the game is open, then /reload: the game reads the files
-- it knows anew, but learns of a new file only when it is restarted. Until
-- then everything else must work, and the chat must say which files wait.
-- With Lua 5.1:
--
--   cd addon/tests && lua5.1 test_waiting.lua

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

-- The files each version added: who updates from before it waits for them
-- until the game is restarted. A version that adds files puts them here.
-- (Run as updated from 0.21 or before; then again, at the end, as from 0.22,
-- from 0.24, from 0.25, from 0.26 and from 0.27.)
local ADDED = {
	{ "0.22", { "Artisans.lua", "Network.lua", "ArtisansUI.lua" } },
	{ "0.23", { "Orders.lua", "OrdersUI.lua" } },
	{ "0.25", { "Proof.lua", "Why.lua", "Spots.lua", "Export.lua" } },
	{ "0.26", { "FavorData.lua", "Favor.lua", "FavorUI.lua" } },
	{ "0.27", { "Browse.lua", "QuestData.lua", "Levels.lua", "Quests.lua", "QuestsUI.lua", "Recipes.lua", "RecipesUI.lua" } },
	{ "0.28", { "Follow.lua", "Meter.lua", "Alts.lua", "PostKey.lua" } },
	{ "0.29", { "Earnings.lua", "EarningsUI.lua" } },
}
local FROM = arg and arg[1] or "0.21"
local NEW = {}
for _, v in ipairs(ADDED) do
	if v[1] > FROM then for _, name in ipairs(v[2]) do NEW[#NEW + 1] = name end end
end
local skip = {}
for _, name in ipairs(NEW) do
	local f = io.open("../AzerothCapital/" .. name)
	check(f ~= nil, name .. " is a file of the addon")
	if f then f:close() end
	skip[name] = true
end

local ns = mock.loadAddon("../AzerothCapital", skip)
local function clean(what)
	local list = mock.recorded
	check(#list == 0, what .. ": " .. tostring(list[1]))
	for i = #list, 1, -1 do list[i] = nil end
end
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", false, true)
clean("the login")
local missing = {}
for _, name in ipairs(ns.MissingFiles()) do missing[name] = true end
for _, name in ipairs(NEW) do check(missing[name], name .. " is known to wait") end
local said = table.concat(mock.printed, "\n")
for _, name in ipairs(NEW) do check(said:find(name, 1, true) ~= nil, name .. " is named in the chat: " .. said) end

-- What the book and the network would have read.
mock.fire("CHAT_MSG_CHANNEL", "300 tailor LFW your mats", "Some Tailor", "", "2. Trade - City", "", "", 2, 2, "Trade - City", 0, 1, "Player-1-00000009")
mock.fire("CHAT_MSG_ADDON", "AzCapNet", "1Hn;t300", "GUILD", "Some Tailor")
clean("a line of chat")

-- Every page, every option, every command, an item's page and tooltip.
local T = ns.Terminal
for _, g in ipairs(T.GROUPS) do
	pcall(T.ShowTab, g.id)
	for _, v in ipairs(g.views) do
		local ok, err = pcall(T.ShowTab, v)
		check(ok, "the page " .. v .. ": " .. tostring(err))
	end
end
clean("the pages")
-- The one action on top of Today, asked for as the page and the bar do,
-- and put off with its ×.
for _, what in ipairs({ "Hero", "Rows", "Overview", "Opportunities" }) do
	local f = ns.Home[what]
	if type(f) == "function" then
		local good, e = pcall(f)
		check(good, "Today's " .. what .. ": " .. tostring(e))
	end
end
check(type(ns.Home.Hero) == "function", "Today has its one action")
do
	local good, e = pcall(function() ns.NotNow.Put(ns.Home.Hero()) end)
	check(good, "put off: " .. tostring(e))
end
clean("Today's one action")
local ok, err = pcall(T.ShowItem or function() end, 2447)
check(ok, "an item's page: " .. tostring(err))
for _, key in ipairs(FROM ~= "0.21" and {} or { "crafters", "network" }) do
	mock.printed = {}
	local good, e = pcall(function()
		check(not ns.Options.State(key), "the option " .. key .. " is off")
		ns.Options.Toggle(key)
	end)
	check(good, "the option " .. key .. ": " .. tostring(e))
	check(table.concat(mock.printed, "\n"):find("Network.lua", 1, true) ~= nil, "a click on it says why")
end
clean("the options")
local commands = { "crafters", "crafters linen", "artigiani", "network", "network on", "network off", "network status", "rete", "options", "help", "help all", "selftest", "services", "status" }
for _, group in ipairs(ns.COMMAND_GROUPS or {}) do
	for _, c in ipairs(group.items) do if c.cmd ~= "reload" then commands[#commands + 1] = c.cmd end end
end
check(#commands > 40, "every command tried: " .. #commands)
for _, cmd in ipairs(commands) do
	local good, e = pcall(ns.Command, cmd)
	check(good, "/ac " .. cmd .. ": " .. tostring(e))
end
clean("the commands")
if FROM < "0.23" then
	mock.printed = {}
	ns.Command("chat")
	check(table.concat(mock.printed, "\n"):find("riapri il gioco", 1, true) ~= nil, "/ac chat says what to do")
end
if FROM == "0.22" then
	-- The network without the orders: it answers, and a letter it cannot
	-- follow is left alone.
	ns.Command("network on")
	check(ns.Network.On(), "the network works without the orders")
	mock.fire("CHAT_MSG_ADDON", "AzCapNet", "1O12;18456;1;b;50000;1453", "WHISPER", "Some Buyer")
	mock.fire("CHAT_MSG_ADDON", "AzCapNet", "1Q3;18456", "WHISPER", "Some Buyer")
	mock.fire("CHAT_MSG_CHANNEL", "hello", "Some Buyer", "", "5. AzCapNet", "", "", 0, 5, "AzCapNet", 0, 1, "Player-1-00000008")
	T.ShowTab("crafters")
	mock.npc = { guid = "Player-1-00000008", name = "Some Buyer" }
	mock.fire("TRADE_SHOW")
	mock.fire("TRADE_CLOSED")
	ns.Command("network off")
	clean("the network without the orders")
elseif FROM == "0.21" then
	mock.printed = {}
	ns.Command("network on")
	local answer = table.concat(mock.printed, "\n")
	check(answer:find("Network.lua", 1, true) ~= nil and answer:find("riapri il gioco", 1, true) ~= nil, "/ac network says what to do: " .. answer)
	mock.printed = {}
	ns.Command("crafters")
	check(table.concat(mock.printed, "\n"):find("riapri il gioco", 1, true) ~= nil, "so does /ac crafters")
	check(ns.db.settings.network == nil, "and turns nothing on")
	for _, from in ipairs({ "0.22", "0.24", "0.25", "0.26", "0.27" }) do
		local again = os.execute("lua5.1 test_waiting.lua " .. from)
		check(again == 0 or again == true, "the same, updated from " .. from)
	end
end

io.write(string.format("waiting files tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
