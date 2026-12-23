-- A new player's first days, on the simulated client: what the screens say
-- must be true for this character, possible now and said once.
--
--   cd addon/tests && lua5.1 test_newplayer.lua

package.path = "./?.lua;" .. package.path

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
local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- A login: the simulated client from the start, `before` run before the
-- addon loads. Timers that wait are kept in `mock.timers` with `hold`.
local function login(o)
	o = o or {}
	for _, g in ipairs({ "AzerothCapitalDB", "AzerothCapitalAppData", "AzerothCapitalWorldData", "AzerothCapitalWorldPrices", "Auctionator", "TomTom" }) do _G[g] = nil end
	local mock = dofile("wow_mock.lua")
	mock.player = { guid = "Player-0000-DEMO0001", name = "Demo", surname = "", faction = "Alliance", race = "Human", class = "WARRIOR", level = 60, money = 100000 }
	for k, v in pairs(o.player or {}) do mock.player[k] = v end
	mock.containers = { [0] = o.bags or {} }
	mock.owned, mock.mail, mock.merchant = {}, {}, {}
	if o.now then mock.now = o.now end
	GetLocale = function() return o.locale or "enUS" end
	-- (No profession unless given: { { name, rank, max }, … }.)
	GetProfessions = function() local p = o.profs or {} return p[1] and 1, p[2] and 2 end
	GetProfessionInfo = function(i) local p = (o.profs or {})[i] if p then return p[1], 0, p[2], p[3], 0, 0, 100 + i end end
	C_Item.GetItemCount = function(id)
		local n = 0
		for bag = 0, 5 do for _, e in pairs(mock.containers[bag] or {}) do if e.itemID == id then n = n + (e.stackCount or 1) end end end
		return n
	end
	if o.before then o.before(mock) end
	AzerothCapitalDB = nil
	local ns = mock.loadAddon("../AzerothCapital")
	if o.save then
		AzerothCapitalDB = o.save
		o.save.schema = ns.SCHEMA
		for _, k in ipairs({ "characters", "schematics", "points", "settings" }) do o.save[k] = o.save[k] or {} end
	end
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
	return ns, mock
end

-- What the addon adds to an item's tooltip, its lines joined.
local function tooltip(mock, id)
	local tt = mock.newTooltip(mock.link(id))
	for _, hook in ipairs(mock.tooltipHooks) do hook(tt, { id = id, type = 0 }) end
	for i, l in ipairs(tt.lines) do tt.lines[i] = plain(l) end
	return table.concat(tt.lines, "\n")
end

-- ------------------------------------- a visit to Blackwater's auction house
-- The newest scan is of another house (Blackwater's, or the other faction's
-- by a second character): this character's own house keeps its scan and its
-- advice.
do
	local now = 1784894400
	local function scan(market, at, price) return { market = market, at = at, listings = 9, items = { [12360] = { price, 40, 300, price, { price, 40 }, 40 }, [765] = { price, 40, 300, price, { price, 40 }, 40 } } } end
	local ns, mock = login({ now = now, bags = { { itemID = 12360, stackCount = 5 } }, save = { scan = scan("eu/normal/neutral", now - 600, 30000), scans = { ["eu/normal/alliance"] = scan("eu/normal/alliance", now - 3600, 20000) }, settings = { autoScan = false } } })
	check(ns.Scan.Market() == "eu/normal/alliance" and ns.Scan.Last().market == "eu/normal/neutral", "away from the goblins, the newest scan is Blackwater's")
	check(ns.GetPrice(12360) == 20000, "the price is the faction house's")
	check(ns.Guard.Ask(12360) == 20000, "what a post can ask, from the same scan: " .. tostring((ns.Guard.Ask(12360))))
	check(ns.Guard.BookFor(12360) ~= nil, "the listings of the faction house's scan too")
	check(has(tooltip(mock, 12360), "Sell 5 at"), "the tooltip still says what to do with it: " .. tooltip(mock, 12360))
	check(#ns.NativeAuction.Posts() == 1, "and it is still among what to post")
	check(ns.Planner.Env("alchemy").source == "scan", "the path's prices are the faction house's scan")
	-- The auction house opened: its own scan is an hour old, whatever was
	-- read at the goblins' ten minutes ago.
	ns.db.settings.autoScan = true
	mock.now = now + 600
	check(ns.Scan.AutoScanDue(), "its prices are read again when it opens")
end

print(string.format("test_newplayer: %d checks, %d failures", passed, failures))
os.exit(failures == 0 and 0 or 1)
