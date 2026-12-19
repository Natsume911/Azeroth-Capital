-- Tests of places and the way there (Places.lua: noted positions, TomTom,
-- the map's pin, the rank trainers, /ac go, the world map's pins) and of an
-- item wherever the addon names it (Items.lua: its page at the auction
-- house, its name to copy, its link in the chat), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_places.lua
--
-- Positions, ids and names here are synthetic.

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
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end

-- The world map, showing Stormwind (as test_maps.lua builds it).
local shownMap = 1453
local canvasChild = mock.widget()
canvasChild.GetWidth = function() return 1000 end
canvasChild.GetHeight = function() return 668 end
WorldMapFrame = mock.widget()
WorldMapFrame.ScrollContainer = { Child = canvasChild }
WorldMapFrame.GetMapID = function() return shownMap end
WorldMapFrame.HookScript = function() end
WorldMapFrame.OnMapChanged = function() end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
local P, I = ns.Places, ns.Items
local db = AzerothCapitalDB

-- TomTom, as its AddWaypoint and RemoveWaypoint answer.
local tomtom = { added = {}, removed = {} }
function tomtom:AddWaypoint(map, x, y, opts)
	local uid = { map = map, x = x, y = y, opts = opts }
	self.added[#self.added + 1] = uid
	return uid
end
function tomtom:RemoveWaypoint(uid) self.removed[#self.removed + 1] = uid end

-- The guide's positions, as generated: every one on a zone of the two
-- continents, inside its map.
local count, bad = 0, {}
for who, w in pairs(ns.RankGuide.where) do
	count = count + 1
	if not (w.map >= 1411 and w.map <= 1458 and w.x > 0 and w.x < 100 and w.y > 0 and w.y < 100 and w.id and w.zone ~= "") then bad[#bad + 1] = who end
end
check(count >= 20 and #bad == 0, "the rank trainers' positions are well formed: " .. count .. " " .. table.concat(bad, ", "))
-- The tests below use synthetic places only.
ns.RankGuide.where = {}

-- ------------------------------------------------------------- noting
-- The bank of Stormwind: the window opens, the banker's place is noted.
mock.position = { map = 1453, x = 0.6012, y = 0.7044, name = "Stormwind City" }
mock.npc = { guid = "Creature-0-1403-0-1-90001-000ABC", name = "Banker Synthetic" }
mock.fire("BANKFRAME_OPENED")
local bank = db.places["npc:90001"]
check(bank and bank.k == "bank" and bank.map == 1453 and bank.x == 60.1 and bank.y == 70.4, "the banker's place, noted as the window opens")
check(bank.n == "Banker Synthetic" and bank.z == "Stormwind City" and bank.f == "Alliance" and bank.id == 90001, "with its name, zone and the faction that used it")
-- A mailbox is no NPC: its spot is noted.
mock.npc = nil
mock.position = { map = 1453, x = 0.6230, y = 0.7110, name = "Stormwind City" }
mock.fire("MAIL_SHOW")
check(db.places["mail:1453:62:71"] and db.places["mail:1453:62:71"].k == "mail", "a mailbox by its spot")
mock.position = { map = 1453, x = 0.3010, y = 0.2020, name = "Stormwind City" }
P.Note("mail")
mock.position = { map = 1429, x = 0.4200, y = 0.6500, name = "Elwynn Forest" }
P.Note("mail")
-- An auctioneer and a trainer, noted the same way.
mock.position = { map = 1453, x = 0.6100, y = 0.7100, name = "Stormwind City" }
mock.npc = { guid = "Creature-0-1403-0-1-90002-000ABD", name = "Auctioneer Synthetic" }
P.Note("auction")
check(db.places["npc:90002"].h == "faction", "an auction house knows which house it is")
mock.npc = { guid = "Player-1403-0A1B2C3D", name = "Somebody" }
check(P.Note("trainer") == nil, "a player is no place")

-- ------------------------------------------------------------- finding
mock.position = { map = 1453, x = 0.6200, y = 0.7100, name = "Stormwind City" }
local mail = P.Find("posta")
check(#mail == 3 and mail[1].x == 62.3 and mail[2].x == 30.1 and mail[3].map == 1429, "the mailboxes, the nearest first, another zone's last")
check(P.Find("banca")[1] == bank and P.Find("BANK")[1] == bank, "a kind in either language")
check(P.Find("banque")[1] == bank and P.Find("banco")[1] == bank and P.Find("Post")[1] == mail[1] and P.Find("courrier")[1] == mail[1]
	and P.Find("buzón")[1] == mail[1], "and in German, French and Spanish, the words their messages offer")
check(P.Find("synthetic")[1] and #P.Find("synthetic") == 2 and #P.Find("stormwind") == 4, "by part of a name or a zone")
check(#P.Find("") == 0 and #P.Find("nowhere at all") == 0, "nothing for nothing")

-- ------------------------------------------------------------- the way
TomTom = tomtom
check(P.Go(bank) == "tomtom", "with TomTom, a waypoint")
local w = tomtom.added[1]
check(w.map == 1453 and math.abs(w.x - 0.601) < 1e-9 and math.abs(w.y - 0.704) < 1e-9, "at the place, in the map's own fractions")
check(w.opts.title == "Banker Synthetic" and w.opts.crazy == true and w.opts.persistent == false and w.opts.from == "Azeroth Capital", "named, with the arrow, not kept across sessions")
check(has(mock.printed[#mock.printed], "TomTom ti porta a Banker Synthetic (Stormwind City, 60.1, 70.4)"), "and it says where: " .. tostring(mock.printed[#mock.printed]))
ns.Command("go posta")
check(#tomtom.added == 2 and tomtom.removed[1] == w and tomtom.added[2].x > 0.62, "/ac go: the nearest mailbox; the waypoint sent before goes")
-- Without TomTom: the game's own pin.
TomTom = nil
check(P.Go(bank) == "pin" and mock.userWaypoint and mock.userWaypoint.map == 1453 and math.abs(mock.userWaypoint.x - 0.601) < 1e-9, "without TomTom, the map's pin")
check(has(mock.printed[#mock.printed], "Con TomTom avresti anche la freccia"), "and it says TomTom would add the arrow")
check(P.Go({ n = "Nobody Known", z = "Feralas" }) == nil and has(mock.printed[#mock.printed], "posizione non ancora nota"), "a place with no position says so")
ns.Command("go nowhere at all")
check(has(mock.printed[#mock.printed], "Nessun luogo per «nowhere at all»"), "nothing found: what to try")

-- ------------------------------------------------------- rank trainers
-- The guide's positions (synthetic here), by the trainer's name.
ns.RankGuide.where = {
	["Trainer Alliance"] = { id = 91001, map = 1444, x = 30.0, y = 40.0, zone = "Feralas", area = "Somewhere" },
	["Trainer Both"] = { id = 91003, map = 1448, x = 50.0, y = 50.0, zone = "Felwood" },
}
local places = { { "horde", "Trainer Horde", "Swamp of Sorrows", "Stonard" }, { "alliance", "Trainer Alliance", "Feralas", "Somewhere" }, { "both", "Trainer Both", "Felwood", "" } }
local r = P.ForRank(places)
check(r and r.n == "Trainer Alliance" and r.map == 1444 and r.x == 30 and r.area == "Somewhere", "an Alliance character goes to the Alliance trainer, where the guide puts it")
ns.RankGuide.where["Trainer Alliance"] = nil
check(P.ForRank(places).n == "Trainer Both", "one with no position gives way to one with")
ns.RankGuide.where["Trainer Both"] = nil
r = P.ForRank(places)
check(r.n == "Trainer Alliance" and r.map == nil and r.z == "Feralas", "none known: the faction's own, by its zone")
check(has(P.Hint(r), "La posizione si segna da sola"), "its tooltip says how it will be known")
-- Met once, the trainer's own place wins over the guide's.
mock.position = { map = 1444, x = 0.3105, y = 0.4207, name = "Feralas" }
mock.npc = { guid = "Creature-0-1403-0-1-91001-000ABE", name = "Trainer Alliance" }
P.Note("trainer")
r = P.ForRank(places)
check(r.map == 1444 and r.x == 31.1 and r.k == "trainer" and r.area == "Somewhere", "the trainer met: its noted place")
TomTom = tomtom
check(has(P.Hint(r), "Clic: TomTom ti porta da Trainer Alliance"), "the click's hint names TomTom")
check(not db.places["npc:91001"].area, "the saved place is not changed by the lookup")
-- Met in an Italian client under its Italian name: the same NPC, by its id.
ns.RankGuide.where["Trainer Both"] = { id = 91003, map = 1448, x = 50.0, y = 50.0, zone = "Felwood" }
mock.position = { map = 1448, x = 0.5133, y = 0.4977, name = "Vilbosco" }
mock.npc = { guid = "Creature-0-1403-0-1-91003-000ABF", name = "Istruttore Entrambi" }
P.Note("trainer")
r = P.ByName("Trainer Both")
check(r and r.x == 51.3 and r.n == "Istruttore Entrambi" and r.z == "Vilbosco", "a trainer met under its translated name is found by its id")
ns.RankGuide.where["Trainer Both"] = nil

-- ------------------------------------------------- the world map's pins
local M = ns.MapPins
M.Refresh()
local onMap = 0
for _, pin in ipairs(M.pins) do if pin.place and pin.shown then onMap = onMap + 1 end end
check(onMap == 4 and M.shown == 4, "the places of Stormwind on its map: " .. tostring(M.shown))
local bankPin
for _, pin in ipairs(M.pins) do if pin.place and pin.place.k == "bank" then bankPin = pin end end
check(bankPin and math.abs(bankPin.px - 601) < 1e-6, "each where it is on the map")
local before = #tomtom.added
bankPin.OnMouseUp(bankPin, "LeftButton")
check(#tomtom.added == before + 1 and tomtom.added[#tomtom.added].opts.title == "Banker Synthetic", "a click on a place's pin: TomTom takes you there")

-- --------------------------------------------------------------- items
-- The client's own name: an Italian client searches its own words.
local names = { [3356] = "Sanguesacro", [2447] = "Peacebloom" }
C_Item.GetItemNameByID = function(id) return names[id] end
check(I.Name(3356, "Kingsblood") == "Sanguesacro", "the client's name before the app's")
check(I.Name(99999, "Fallback") == "Fallback" and mock.loadRequests[#mock.loadRequests] == 99999, "an item not loaded yet: the name given, and it is asked for")
names[3357] = "|cffff0000Red|r"
check(I.Name(3357) == "cffff0000Redr", "never a colour or a link")

-- The house closed: nothing opens, a right-click copies the name.
AuctionHouseFrame:Hide()
check(I.ToAuction(3356) == nil, "the house closed: no page")
check(I.Click(3356, "Kingsblood", "RightButton") == true, "a right-click is handled")
local box = I.Box()
check(box and box:IsShown() and AzerothCapitalCopyEdit:GetText() == "Sanguesacro", "the name, selected in a box to copy")
check(has(box.title:GetText(), "incollalo nella ricerca dell'asta") and has(box.hint:GetText(), "Ctrl+C"), "it says what to do with it")
AzerothCapitalCopyEdit:SetText("typed by mistake")
AzerothCapitalCopyEdit.OnTextChanged(AzerothCapitalCopyEdit, true)
check(AzerothCapitalCopyEdit:GetText() == "Sanguesacro", "a key typed by mistake changes nothing")
AzerothCapitalCopyEdit.OnEscapePressed(AzerothCapitalCopyEdit)
check(not box:IsShown(), "Esc closes it")
check(I.Click(3356, nil, "LeftButton") == false, "a plain click is the row's own")

-- Shift-click: the link in the chat being typed, by the client's
-- ChatFrameUtil.InsertLink; the old global only without it.
IsShiftKeyDown = function() return true end
mock.cachedItems[2447] = true
mock.chatActive = true
check(I.Click(2447, nil, "LeftButton") and mock.chatInserted[#mock.chatInserted] == "|Hitem:2447|h", "shift-click: the link in the chat")
mock.chatActive = nil
local inserted
local insertLink = ChatFrameUtil.InsertLink
ChatFrameUtil.InsertLink = nil
ChatEdit_InsertLink = function(link) inserted = link return true end
check(I.Click(2447, nil, "LeftButton") and inserted == "|Hitem:2447|h", "without it, the old global")
ChatEdit_InsertLink = function() return false end
check(I.Click(2447, nil, "LeftButton") and I.Box():IsShown() and AzerothCapitalCopyEdit:GetText() == "Peacebloom", "no chat open: the name to copy instead")
ChatEdit_InsertLink = nil
ChatFrameUtil.InsertLink = insertLink
IsShiftKeyDown = function() return false end
I.Box():Hide()

-- The house open: the item's own page, as the game's result click opens it.
AuctionHouseFrame:Show()
local selected, searched, modes = nil, nil, {}
AuctionHouseFrameDisplayMode = { Buy = "buy" }
AuctionHouseFrame.SetDisplayMode = function(_, mode) modes[#modes + 1] = mode end
AuctionHouseFrame.SetSearchText = function(_, text) searched = text return true end
AuctionHouseFrame.SearchBar = { StartSearch = function(self) self.started = true end }
check(I.ToAuction(3356, "Kingsblood") == "search" and searched == "Sanguesacro" and AuctionHouseFrame.SearchBar.started and modes[1] == "buy", "an item the client has no key for yet: its name searched")
C_AuctionHouse.GetItemKeyInfo = function(key) return { itemID = key.itemID, isCommodity = true } end
AuctionHouseFrame.SelectBrowseResult = function(_, result) selected = result end
AzerothCapitalAppData = { generated = mock.now, market = "eu/normal/alliance", prices = { [3356] = { 140, 150, 900 } }, deals = {}, chars = {} }
check(I.ToAuction(3356) == "page" and selected.itemKey.itemID == 3356 and selected.minPrice == 140, "its page, with the lowest price known")
selected = nil
check(I.Click(2447, nil, "RightButton") and selected.itemKey.itemID == 2447 and not I.Box():IsShown(), "a right-click at the house opens the page, no box")
AuctionHouseFrame.SelectBrowseResult = function() error("the game's frame changed") end
searched = nil
check(I.ToAuction(3356) == "search" and searched == "Sanguesacro", "a page that fails falls back to the search")
check(has(I.Hint(), "apri la sua pagina all'asta"), "the rows' tooltips say what a right-click does here")

-- The Market tab's buttons.
AuctionHouseFrame.SelectBrowseResult = function(_, result) selected = result end
ns.Terminal.ShowItem(3356)
local market = ns.Terminal.panes.market
check(market.toAH:IsShown() and market.copy:IsShown(), "an item shown: its two buttons")
selected = nil
market.toAH:Click()
check(selected and selected.itemKey.itemID == 3356, "At the AH: its page")
AuctionHouseFrame:Hide()
market.toAH:Click()
check(I.Box():IsShown() and AzerothCapitalCopyEdit:GetText() == "Sanguesacro" and has(I.Box().title:GetText(), "Asta chiusa"), "the house closed: the name to copy, and why")
I.Box():Hide()
market.copy:Click()
check(I.Box():IsShown() and AzerothCapitalCopyEdit:GetText() == "Sanguesacro", "Copy: the name")

io.write(string.format("place and item tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
