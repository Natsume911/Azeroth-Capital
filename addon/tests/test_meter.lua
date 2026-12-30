-- Tests of the farming's meter (Meter.lua): what the player set off to
-- farm stays on screen until it is over, in a fight too; the bags about to
-- end and the way to a merchant. With Lua 5.1:
--
--   cd addon/tests && lua5.1 test_meter.lua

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

C_AddOns.GetAddOnInfo = function(name)
	if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
	return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	dofile("world_fixture.lua")
	return true
end
local inside, fighting = false, false
function IsInInstance() return inside, inside and "party" or "none" end
function InCombatLockdown() return fighting end
local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall", [1453] = "Stormwind City" }
C_Map.GetMapInfo = function(id) return { mapID = id, name = NAMES[id] or "?", parentMapID = 0 } end
-- The windows the game would refuse to touch in a fight.
local secure = {}
do
	local create = CreateFrame
	CreateFrame = function(kind, name, parent, template)
		local f = create(kind, name, parent, template)
		if type(template) == "string" and template:find("Secure", 1, true) then secure[#secure + 1] = { f = f, parent = parent } end
		return f
	end
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
local soon = C_Timer.After
C_Timer.After = function(s, f) if s ~= ns.Pack.WAIT then soon(s, f) end end
mock.fire("PLAYER_LOGIN")
C_Timer.After = soon
local db = AzerothCapitalDB
db.settings.autoScan, db.settings.goalInvite = false, false
AzerothCapitalAppData = nil
mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
local H, F, M, U, T, S, W = ns.Home, ns.Farming, ns.Meter, ns.Hud, ns.Terminal, ns.Session, ns.World
W.Ensure()
check(H and F and M and U and #ns.MissingFiles() == 0, "the files load, Meter.lua with them")

local WOLF = { map = 1429, x = 41, y = 66, n = "Demo Wolf", z = "Elwynn Forest" }
local WEST = { map = 1436, x = 50, y = 50, n = "Demo Harvester", z = "Westfall" }
-- Farming under way there: `minutes` of it, the last kill now.
local function farming(map, minutes, at)
	F.cur = { m = map, at = at or mock.now - minutes * 60, e = mock.now, s = minutes * 60, n = 1, c = 12000, x = 0, r = 0, src = { c990701 = { n = 30, c = 12000, i = {} } } }
	ns.Touch()
end
local function title() return M.frame and M.frame.title:GetText() end

-- ------------------------------------------------------- off by itself
do
	check(not M.Shown() and not U.On() and _G.AzerothCapitalFarmMeter == nil, "nothing on screen until something is started: not even built")
	farming(1429, 12)
	mock.fire("CHAT_MSG_LOOT", "")
	check(not M.Shown() and _G.AzerothCapitalFarmMeter == nil, "farming without having asked for it, the bar off: nothing")
	F.cur = nil
	ns.Touch()
end

-- ------------------------------------------------------- setting off
local f
do
	local news = #ns.News.Items()
	mock.userWaypoint = nil
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	f = M.frame
	check(M.Shown() and f:IsShown(), "a click on a farm row: on screen at once")
	check(title() == "Farma Demo Wolf" and f.sub:GetText() == "Elwynn Forest 41.0, 66.0", "what and where: " .. tostring(title()) .. " | " .. tostring(f.sub:GetText()))
	check(f.goal:IsShown() and f.goal:GetText() == "La misura parte da sola, anche in combattimento", "what comes next: " .. tostring(f.goal:GetText()))
	check(mock.userWaypoint and mock.userWaypoint.map == 1429, "the way set")
	check(#ns.News.Items() == news, "nothing in the news")
	check(rawget(f, "OnUpdate") == nil, "no work every frame")
	check(f.button:IsShown() and f.button:GetText() == "Portami lì" and f.stop:IsShown(), "its button, its ×")
	mock.userWaypoint = nil
	f.button:Click()
	check(mock.userWaypoint and mock.userWaypoint.map == 1429 and M.Shown(), "pressed: the way again, still there")
	-- One thing to do, wherever it is said.
	local hero = H.Hero()
	check(hero.source == "trip" and hero.title == "Farma Demo Wolf", "Today and the minimap say it too")
	-- No secure button on it: it could not move in a fight.
	for _, s in ipairs(secure) do check(s.f ~= f and s.parent ~= f, "nothing secure on it") end
	-- The ×.
	f.stop:Click()
	check(not M.Shown() and M.trip == nil and H.Hero().source ~= "trip", "its ×: gone, and Today goes on")
end

-- ------------------------------------------------------- in a fight
do
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	fighting = true
	mock.fire("PLAYER_REGEN_DISABLED")
	check(M.Shown(), "a fight: it stays")
	-- The first minute: still the way there; then the meter.
	farming(1429, 0)
	M.Update()
	check(M.Shown() and title() == "Farma Demo Wolf", "the first kills: not a minute yet")
	farming(1429, 2)
	mock.fire("CHAT_MSG_LOOT", "")
	check(title() == "Stai farmando: Elwynn Forest" and has(f.sub:GetText(), "~2 min") and has(f.sub:GetText(), "/ora"), "in the fight, the meter: " .. tostring(title()) .. " | " .. tostring(f.sub:GetText()))
	check(not f.button:IsShown() and f.stop:IsShown() and M.trip.seen, "no button needed; its ×")
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(M.Shown() and title() == "Stai farmando: Elwynn Forest", "after the fight: the same")
	-- The × while farming: only the meter goes, the session goes on.
	local said = {}
	GameTooltip = setmetatable({ AddLine = function(_, text) said[#said + 1] = text end }, { __index = function() return function() end end })
	f.stop.OnEnter(f.stop)
	GameTooltip = nil
	check(said[1] == "Chiudi il contatore" and has(said[2], "continua a essere misurato"), "what its × does, said: " .. table.concat(said, " | "))
	f.stop:Click()
	check(not M.Shown() and F.cur ~= nil, "pressed: hidden, the farming still measured")
	F.cur = nil
	ns.Touch()
end

-- -------------------------------------------------- the end of the trip
do
	-- Ten minutes without a kill: over.
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	mock.now = mock.now + 60
	farming(1429, 5)
	M.Update()
	check(M.Shown() and M.trip.seen, "farmed")
	mock.now = mock.now + F.END + 1
	F.Tick()
	check(F.cur == nil and not M.Shown() and M.trip == nil, "ten minutes without a kill: over, gone by itself")
	-- Another zone for a moment (the bags emptied), then back: there again.
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	mock.now = mock.now + 60
	farming(1429, 5)
	M.Update()
	F.cur = nil
	mock.fire("ZONE_CHANGED_NEW_AREA")
	check(not M.Shown() and M.trip, "another zone: hidden, the one action is the next one")
	check(H.Hero().source ~= "trip", "and nothing sends back there")
	mock.now = mock.now + 240
	farming(1429, 1)
	mock.fire("CHAT_MSG_MONEY", "")
	check(M.Shown() and title() == "Stai farmando: Elwynn Forest", "back at it within ten minutes: the meter again")
	F.cur = nil
	ns.Touch()
	mock.now = mock.now + F.END + 1
	M.Update()
	check(M.trip == nil and not M.Shown(), "not back: over")
	-- Never reached.
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	mock.now = mock.now + M.WAIT - 10
	M.Update()
	check(M.Shown(), "half an hour to get there")
	mock.now = mock.now + 20
	M.Update()
	check(not M.Shown() and M.trip == nil, "then let go")
end

-- ------------------------------------------ something else, on the way
do
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	ns.Places.Go({ map = 1429, x = 10, y = 10, n = "Banker", k = "bank" })
	check(M.trip == nil and not M.Shown(), "the way asked to something else before getting there: let go")
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	mock.now = mock.now + 60
	farming(1429, 5)
	M.Update()
	ns.Places.Go({ map = 1429, x = 10, y = 10, n = "Demo Merchant", k = "merchant" })
	check(M.trip and M.Shown(), "while farming, a merchant's way: the meter stays")
	M.Stop()
	F.cur = nil
	-- A new one takes the place of the one before.
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	H.GoFarm(WEST, "Farma Demo Harvester", "c990702")
	check(title() == "Farma Demo Harvester", "another farm: that one")
	-- A creature or two on the road, in another zone.
	mock.now = mock.now + 60
	farming(1429, 1, mock.now)
	M.Update()
	check(title() == "Farma Demo Harvester", "two creatures killed on the road: still the way there: " .. tostring(title()))
	farming(1429, 6, mock.now)
	M.Update()
	check(title() == "Stai farmando: Elwynn Forest", "six minutes of it: that is what they farm: " .. tostring(title()))
	-- Farmed where they were for long, then off somewhere else.
	F.cur = nil
	M.Stop()
	farming(1429, 30)
	H.GoFarm(WEST, "Farma Demo Harvester", "c990702")
	check(title() == "Farma Demo Harvester", "off to another zone after half an hour here: the way there at once: " .. tostring(title()))
	farming(1436, 3, mock.now)
	M.Update()
	check(title() == "Stai farmando: Westfall", "there: its meter")
	M.Stop()
	F.cur = nil
	ns.Touch()
	-- «Not now», on Today's card or here.
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	check(ns.NotNow.Offers(M.hero) and ns.NotNow.Put(M.hero), "a right click: not now")
	check(not M.Shown() and M.trip == nil and ns.NotNow.Is("farm:c990701"), "let go, and not offered again")
	ns.NotNow.Clear()
end

-- ------------------------------------------ instances, windows, the key
do
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	inside = true
	mock.fire("ZONE_CHANGED_NEW_AREA")
	check(not M.Shown(), "inside an instance: hidden")
	inside = false
	mock.fire("PLAYER_ENTERING_WORLD")
	check(M.Shown(), "outside: back")
	S.at = "merchant"
	mock.fire("MERCHANT_SHOW")
	check(not M.Shown(), "at a merchant: hidden")
	mock.fire("MERCHANT_CLOSED")
	S.at = nil
	M.Update()
	check(M.Shown(), "his window closed: back")
	-- The key that closes every window. (The game runs OnHide and OnShow.)
	ns.Windows.CloseAll()
	f.OnHide(f)
	check(not M.Shown() and U.away, "the close key: closed")
	mock.fire("CHAT_MSG_LOOT", "")
	check(not M.Shown(), "and not back by itself")
	ns.Windows.CloseAll()
	check(M.Shown() and not U.away, "the key again: back")
	M.Stop()
	-- Its place is the bar's.
	check(ns.Windows.all.farmMeter and ns.Windows.all.farmMeter.at == "stepBar", "one place for the two")
end

-- ---------------------------------------------------------- the bar on
do
	U.SetOn(true)
	local bar = U.frame
	check(bar:IsShown() and not M.Shown(), "the bar on, nothing farmed: the bar")
	farming(1429, 12)
	mock.fire("CHAT_MSG_LOOT", "")
	check(M.Shown() and not bar:IsShown() and not f.stop:IsShown(), "farming: the meter in its place, no × (the bar's switch is the options')")
	fighting = true
	mock.fire("PLAYER_REGEN_DISABLED")
	check(M.Shown(), "a fight: the bar would go, the meter stays")
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(M.Shown() and not bar:IsShown(), "after it: one of them, never both")
	F.cur = nil
	ns.Touch()
	M.Update()
	check(bar:IsShown() and not M.Shown(), "the farming over: the bar again")
	U.SetOn(false)
	check(not bar:IsShown() and not M.Shown(), "off: neither")
end

-- ------------------------------------------------------- the bags
do
	local merchant = { map = 1429, x = 43, y = 65, n = "Demo Merchant", k = "merchant" }
	local place = S.PlaceFor
	S.PlaceFor = function(kind) return kind == "merchant" and merchant or nil end
	local greys = F.Greys
	F.Greys = function() return 1400 end
	mock.freeSlots = 1
	check(F.Room() == nil, "five slots: nothing to say")
	local free = ns.Vendor.FreeSlots
	ns.Vendor.FreeSlots = function() return 2 end
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	mock.now = mock.now + 60
	farming(1429, 12)
	fighting = true
	mock.fire("BAG_UPDATE_DELAYED")
	check(f.goal:IsShown() and has(f.goal:GetText(), "Borse quasi piene: 2 posti · 14s di oggetti grigi"), "bags almost full, in a fight: " .. tostring(f.goal:GetText()))
	check(f.button:IsShown() and f.button:GetText() == "Portami da un mercante", "the way to a merchant: " .. tostring(f.button:GetText()))
	mock.userWaypoint = nil
	f.button:Click()
	check(mock.userWaypoint and mock.userWaypoint.map == 1429 and M.Shown(), "pressed: the way there, the meter stays")
	fighting = false
	check(H.Hero().button.kind == "action" and has(H.Hero().detail, "Borse quasi piene"), "Today says it too")
	ns.Vendor.FreeSlots = function() return 1 end
	M.Update()
	check(has(f.goal:GetText(), "Borse quasi piene: 1 posto"), "one slot")
	ns.Vendor.FreeSlots = function() return 0 end
	F.Greys = function() return 0 end
	M.Update()
	check(has(f.goal:GetText(), "Borse piene: quello che cade resta a terra") and not has(f.goal:GetText(), "grigi"), "full: " .. tostring(f.goal:GetText()))
	ns.Vendor.FreeSlots = function() return nil end
	M.Update()
	check(not f.goal:IsShown() and not f.button:IsShown(), "slots not known: nothing said")
	M.Stop()
	-- Nothing on screen: said once a session, in the news.
	ns.Vendor.FreeSlots = function() return 2 end
	local news = #ns.News.Items()
	farming(1429, 12)
	mock.fire("BAG_UPDATE_DELAYED")
	local item = ns.News.Items(1)[1]
	check(#ns.News.Items() == news + 1 and has(item.text, "Borse quasi piene: 2 posti") and item.action == "seller", "no meter: in the news: " .. tostring(item and item.text))
	mock.fire("BAG_UPDATE_DELAYED")
	check(#ns.News.Items() == news + 1, "once a session")
	mock.userWaypoint = nil
	check(ns.News.Open(item) and mock.userWaypoint and mock.userWaypoint.map == 1429, "its click: the way to a merchant")
	db.settings.farmLine = false
	farming(1429, 12)
	mock.fire("BAG_UPDATE_DELAYED")
	check(#ns.News.Items() == news + 1, "the sessions' news off: this one too")
	db.settings.farmLine = nil
	ns.Vendor.FreeSlots, S.PlaceFor, F.Greys = free, place, greys
	F.cur = nil
	-- The greys, as the bags hold them.
	local info, slots, poor, price = C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots, ns.Guard.Poor, ns.Guard.VendorPrice
	C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 3 or 0 end
	C_Container.GetContainerItemInfo = function(_, slot) return ({ { itemID = 1, stackCount = 4 }, { itemID = 2, stackCount = 9 }, nil })[slot] end
	ns.Guard.Poor = function(id) return id == 1 end
	ns.Guard.VendorPrice = function(id) return id == 1 and 25 or 1000 end
	check(F.Greys() == 100, "only the greys, at a merchant's price: " .. F.Greys())
	C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots, ns.Guard.Poor, ns.Guard.VendorPrice = info, slots, poor, price
end

-- --------------------------------------------- followed, and farming
do
	local text = ns.Follow.BarText
	local on = true
	ns.Follow.BarText = function() if on then return "Alchimia verso 300: 150", 0.5 end return nil end
	local wanted, stopped = U.Wanted, 0
	U.Wanted = function() return true end
	local stop = ns.Follow.Stop
	ns.Follow.Stop = function() stopped = stopped + 1 on = false return true end
	farming(1429, 12)
	M.Update()
	check(M.Shown() and has(f.goal:GetText(), "Alchimia verso 300") and f.stop:IsShown(), "following something, farming for it: what is followed under the meter")
	f.stop:Click()
	check(stopped == 1, "its ×: stops what is followed")
	on = true
	F.cur = nil
	H.GoFarm(WOLF, "Farma Demo Wolf", "c990701")
	check(f.goal:GetText() == "La misura parte da sola, anche in combattimento", "off to a farm meanwhile: its own line")
	f.stop:Click()
	check(stopped == 1 and M.trip == nil, "and its ×: the farm alone is let go")
	ns.Follow.BarText, U.Wanted, ns.Follow.Stop = text, wanted, stop
	M.Update()
end

-- ----------------------------------------------------------- in words
do
	check(H.FarmWords("c990701") == "Farma " .. W.SourceText("c990701", true), "a creature: farmed")
	check(has(H.FarmWords("f1429", "Elwynn Forest"), "Pesca a Elwynn Forest"), "a zone fished")
	W.last = { { key = "c990701", map = 1429, place = WOLF } }
	W.Go(1)
	check(M.Shown() and title() == H.FarmWords("c990701"), "/ac farm 1: the same")
	M.Stop()
	local en = ns.SetLanguage("en")
	H.GoFarm(WOLF, H.FarmWords("c990701"), "c990701")
	check(has(title(), "Farm Demo Wolf") and f.goal:GetText() == "The meter starts by itself, in a fight too" and f.button:GetText() == "Take me there", "in English: " .. tostring(title()) .. " | " .. tostring(f.goal:GetText()))
	M.Stop()
	ns.SetLanguage(nil)
end

io.write(string.format("meter tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
