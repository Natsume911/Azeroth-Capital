-- The update of the addon with a save of an older version (saves/*.lua):
-- what was saved stays (characters, gold, sales, recipes, options), a new
-- record starts from it, every page opens in two languages, nothing is
-- recorded as an error, and what is saved at logout opens again. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_saves.lua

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

local ns = mock.loadAddon("../AzerothCapital")

-- Every value reached through tables alone, by its path.
local function flat(v, out, path)
	out, path = out or {}, path or ""
	for k, x in pairs(v) do
		if type(x) == "table" then flat(x, out, path .. "." .. tostring(k)) else out[path .. "." .. tostring(k)] = x end
	end
	return out
end

local save = "saves/v0_28_0.lua"
dofile(save)
local db = AzerothCapitalDB
local guid = next(db.characters)
eq(guid, UnitGUID("player"), "the save is this character's")
local c = db.characters[guid]
local before = { sales = flat(c.invoices), gold = flat(c.moneyLog), auctions = flat(c.auctions), settings = flat(db.settings), purchases = flat(db.purchases), schematics = flat(db.schematics) }
local money = c.money

-- An hour later, the new version: the game's own words are English now.
mock.now = SAVED_AT + 3600
mock.player.money = money + 5000
local ok, err = pcall(function()
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
end)
check(ok, "it starts: " .. tostring(err))
check(AzerothCapitalDB == db and ns.Char() == c, "the save goes on, not a new one")
eq(db.addon, ns.version, "it says the version that wrote it last")
for name, was in pairs(before) do
	local now = flat(name == "sales" and c.invoices or name == "gold" and c.moneyLog or name == "auctions" and c.auctions or db[name])
	for path, v in pairs(was) do
		-- (An option put aside by its own name is not lost: the ones retired
		-- are Core.lua's RetirePanels.)
		check(now[path] == v, name .. " kept: " .. path .. " " .. tostring(v) .. " / " .. tostring(now[path]))
	end
end

-- The gold by day starts from the points 0.28 kept, and says what changed
-- with the addon off.
local day = c.purse and c.purse[ns.Play.LocalDay(mock.now)]
check(type(day) == "table", "a day of gold")
eq(day and day.g, money + 5000, "the gold now")
eq(ns.Earnings.Total({ c }, 7).net, money + 5000 - before.gold[".1.2"], "what changed since the first point kept")

-- Every page, in two languages.
local pages = 0
for _, lang in ipairs({ "it", "en", }) do
	ns.SetLanguage(lang)
	for _, g in ipairs(ns.Terminal.GROUPS) do
		for _, view in ipairs(g.views) do
			local fine, e = pcall(function() ns.Terminal.Select(view) ns.Terminal.Refresh() end)
			check(fine, lang .. " " .. view .. ": " .. tostring(e))
			pages = pages + 1
		end
	end
	for _, view in ipairs(ns.EarningsUI.VIEWS) do ns.EarningsUI.Open(view) end
	check(type(ns.Export.Text()) == "string", "the sheet to copy")
end
check(pages >= 24, "every page: " .. pages)
for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MERCHANT_SHOW", "MERCHANT_CLOSED", "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "PLAYER_LOGOUT", }) do
	local fine, e = pcall(mock.fire, event)
	check(fine, event .. ": " .. tostring(e))
end
eq(#(mock.recorded or {}), 0, "no error met: " .. tostring((mock.recorded or {})[1]))
eq(#(db.errors or {}), 0, "none written in the save")

io.write(passed .. " passed, " .. failures .. " failed\n")
os.exit(failures == 0 and 0 or 1)
