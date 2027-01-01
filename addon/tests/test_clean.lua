-- What the addon writes in the game's windows is taken away again
-- (Clean.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_clean.lua
--
-- The client keeps, with every value, which addon wrote it; code that reads
-- one counts as that addon's until it ends, and what it writes too. A small
-- model of that rule runs the game's own steps here (the auction house
-- opening and closing, the bags opening beside it, the bank, an item used
-- from the bags), as its interface code takes them.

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

-- -------------------------------------------------- the client's own rule

local wrote = setmetatable({}, { __mode = "k" }) -- table -> key -> addon
local room = setmetatable({}, { __mode = "k" }) -- table -> empty places left
local running -- the addon the code running now counts as
local OURS = "AzerothCapital"

local function write(t, key, value)
	t[key] = value
	wrote[t] = wrote[t] or {}
	wrote[t][key] = running
end
local function read(t, key)
	local who = wrote[t] and wrote[t][key]
	if who then running = who end
	return rawget(t, key)
end
-- A handler the client starts is the game's own; the code after it goes on
-- as what it was.
local function game(f, ...)
	local before = running
	running = nil
	f(...)
	running = before
end
local function addon(f, ...)
	local before = running
	running = OURS
	f(...)
	running = before
end

function issecurevariable(t, key)
	local who = wrote[t] and wrote[t][key]
	return who == nil, who
end
-- A field set to nil keeps its place, and who wrote it, until the table is
-- laid out anew: when its empty places run out.
local plain = rawset
function rawset(t, key, value)
	plain(t, key, value)
	if value == nil and wrote[t] then
		if wrote[t][key] then return t end
		room[t] = (room[t] or 37) - 1
		if room[t] <= 0 then
			room[t] = 37
			for k in pairs(wrote[t]) do if rawget(t, k) == nil then wrote[t][k] = nil end end
		end
	end
	return t
end

local ns = mock.loadAddon("../AzerothCapital")
mock.expectErrors("blocked: ")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.installBlizzardFrames()
local C, A = ns.Clean, ns.NativeAuction
local function none(where) check(#(AzerothCapitalDB.errors or {}) == 0, where .. ": no error recorded: " .. tostring((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].m)) end

-- ------------------------------------------------------ one field forgotten
do
	local t = { kept = 1 }
	running = OURS
	write(t, "mode", "sell")
	running = nil
	check(C.Writer(t, "mode") == OURS and C.Writer(t, "kept") == nil, "who wrote a field")
	check(C.Forget(t, "mode") == true and t.mode == nil and C.Writer(t, "mode") == nil, "a field forgotten: empty, and nobody's")
	check(t.kept == 1 and next(t) == "kept" and next(t, "kept") == nil, "nothing else of the table touched, nothing left in it")
	check(C.Writer(nil, "x") == nil and C.Forget(nil, "x") == false, "no table: nothing")
	-- One that stays (a client that keeps it): given up, never for ever.
	local stuck = {}
	running = OURS
	write(stuck, "mode", 1)
	running = nil
	room[stuck] = math.huge
	check(C.Forget(stuck, "mode") == false, "a field the client keeps: said")
	room[stuck] = nil
end

-- --------------------------------------------------- the game's own steps

-- The bags (ContainerFrame.lua): who opened them, kept in one place.
local bags = { opener = nil, open = false, slots = {} }
local function openAllBags(name)
	if bags.open then return end
	if name and not read(bags, "opener") then write(bags, "opener", name) end
	bags.open = true
	mock.bagFrames[1]:Show()
end
local function closeAllBags(name)
	if name and name ~= read(bags, "opener") then return end
	write(bags, "opener", nil)
	bags.open = false
	mock.bagFrames[1]:Hide()
end
mock.bagFrames[1]:Hide()
mock.bagFrames[2]:Hide()
local pressed = 0
ContainerFrameCombinedBagsMixin.Close = function() pressed = pressed + 1 closeAllBags() end
ContainerFrameCombinedBags.onCloseCallback = ContainerFrameCombinedBagsMixin.Close
ContainerFrameCombinedBags.CloseButton.Click = function() game(ContainerFrameCombinedBags.onCloseCallback) end

-- The bank (BankFrameTemplates.lua): the bags, each of their items asked
-- whether this kind of bank takes it (C_Bank.IsItemAllowedInBankType, which
-- takes no nil), then the kind of bank.
BankPanel, BankFrame = mock.widget(), mock.widget()
BankFrame:Hide()
BankPanel.bankType = 0 -- (from the frame's own OnLoad)
local function openBank()
	BankFrame:Show()
	assert(type(read(BankPanel, "bankType")) == "number", "bad argument #1 to 'FetchPurchasedBankTabData'")
	openAllBags("BankFrame")
	write(BankPanel, "bankType", 0)
	mock.fire("BANKFRAME_OPENED")
end
local function closeBank()
	BankFrame:Hide()
	closeAllBags("BankFrame")
	mock.fire("BANKFRAME_CLOSED")
end
-- An item used from the bags: refused when the code counts as an addon's.
local function useItem()
	local refused
	game(function()
		read(BankPanel, "bankType")
		refused = running
	end)
	return refused
end

-- The auction house (Blizzard_AuctionHouseFrame.lua).
local ah = AuctionHouseFrame
local sell = ah.CommoditiesSellFrame
ah:Hide()
local function openHouse()
	ah:Show()
	if read(ah, "displayMode") ~= "buy" then write(ah, "displayMode", "buy") end
	openAllBags("AuctionHouseFrame")
	mock.fire("AUCTION_HOUSE_SHOW")
end
local function closeHouse()
	read(sell, "itemLocation")
	write(sell, "itemLocation", nil)
	ah:Hide()
	addon(mock.fire, "AUCTION_HOUSE_CLOSED")
	closeAllBags("AuctionHouseFrame")
end
-- C_Timer: the addon's own waits, run when the test says so.
local waits = {}
local realAfter = C_Timer.After
local function hold() waits = {} C_Timer.After = function(s, f) waits[#waits + 1] = { s, f } end end
local function pass(upTo)
	local list = waits
	waits = {}
	for _, w in ipairs(list) do
		if w[1] <= upTo then addon(w[2]) else waits[#waits + 1] = w end
	end
end

-- ----------------------------- a visit where the addon wrote, then the bank
local function visit(writes)
	hold()
	game(openHouse)
	pass(0.3)
	if writes then
		addon(function()
			write(ah, "displayMode", "sell")
			write(sell, "itemLocation", {})
		end)
	end
	game(closeHouse)
end
local most = C.TRIES
C.TRIES = {} -- (the bags never cleaned)
visit(true)
pass(60)
game(openBank)
check(issecurevariable(BankPanel, "bankType") == false, "the model: without the cleaning, the bank opened after the auction house counts as the addon's")
check(useItem() == OURS, "and an item used from the bags is refused")
hold()
game(closeBank)
pass(60)
check(BankPanel.bankType == 0, "the bank closed: its kind is never emptied, the game reads it as the bank opens")
game(openBank)
check(mock.bagFrames[1]:IsShown(), "the bank opens again, its bags with it")
game(closeBank)
pass(60)
C.TRIES = most
wrote[BankPanel] = nil
bags.opener, wrote[bags], wrote[ah], wrote[sell], ah.displayMode = nil, nil, nil, nil, nil

visit(true)
check(C.Names(C.marked):find("auction mode (AzerothCapital)", 1, true) and C.Names(C.marked):find("auction goods", 1, true), "what the window read as it closed is kept for the self-test: " .. C.Names(C.marked))
check(issecurevariable(bags, "opener") == false, "the bags remember the addon at first")
pass(0.1)
pass(0.1)
check(rawget(ah, "displayMode") == nil and issecurevariable(ah, "displayMode"), "a moment after, the window's mode is forgotten")
check(pressed == 1 and issecurevariable(bags, "opener"), "and the bags forget who opened them: " .. pressed)
pass(60)
check(pressed == 1, "once")
game(openBank)
check(useItem() == nil, "the bank after it: an item used from the bags is the player's own")
game(closeBank)
pass(60)
none("a whole visit")

-- Nothing written at this visit: nothing is touched.
pressed = 0
wrote[sell] = nil
visit(false)
pass(60) pass(60)
check(pressed == 0 and ah.displayMode == "buy", "a visit the addon wrote nothing in: nothing is touched")

-- The bags still open beside another window: asked again later.
visit(true)
game(openAllBags, "MerchantFrame")
pass(0.1)
pass(0.1)
check(pressed == 0 and bags.open, "a bag is open: never closed for this")
game(closeAllBags, "MerchantFrame")
pass(3)
check(pressed == 1 and issecurevariable(bags, "opener"), "closed by the player: then the game forgets who had opened them")

-- The house opened again at once: left alone until it closes.
pressed = 0
visit(true)
hold()
game(openHouse)
pass(60)
check(pressed == 0, "the house open again: nothing is pressed")
game(closeHouse)
pass(0.1) pass(0.1)
check(pressed == 1, "and after that visit, it is")
none("open again")

-- An addon's bags in place of the game's: their windows are never pressed.
C.bagsSeen = nil
pressed = 0
local open = openAllBags
openAllBags = function() end
visit(true)
pass(60) pass(60)
check(pressed == 0 and rawget(ah, "displayMode") == nil, "the game's bags never seen open: their button is left alone, the window's mode is cleaned all the same")
openAllBags = open

-- A client that does not say who wrote what: nothing happens.
local say = issecurevariable
issecurevariable = nil
C.bagsSeen = true
visit(true)
pass(60) pass(60)
check(pressed == 0 and C.Status() == "game fields written by addons: not told by this client" and C.Forget({ a = 1 }, "a") == false, "a client without the question: nothing touched")
issecurevariable = say
wrote[ah], wrote[sell], wrote[bags], bags.opener = nil, nil, nil, nil
C_Timer.After = realAfter

-- ----------------------------------------------------- the game's layouts
--
-- The sell windows and the buy page go through every child as they open
-- (LayoutFrame.lua AddLayoutChildren), reading what each says of its place:
-- a field of the addon's there marks all that follows, closing included.
do
	local N = ns.Native
	local form = ProfessionsFrame.CraftingPage.SchematicForm
	local goods, item = AuctionHouseFrame.CommoditiesSellFrame, AuctionHouseFrame.ItemSellFrame
	check(ns.NativeCraft.BuyButton(form) ~= nil, "the button on the recipe's pane")
	A.ShowKeep(goods, 2447)
	A.ShowKeep(item, 2447)
	local seen = 0
	local function walk(f, depth)
		for _, list in ipairs({ { f:GetChildren() }, { f:GetRegions() } }) do
			for _, c in ipairs(list) do
				seen = seen + 1
				for _, k in ipairs(N.Layout) do check(rawget(c, k) == nil, "a widget says " .. k .. " to the game's layout") end
				if depth < 6 then walk(c, depth + 1) end
			end
		end
	end
	walk(AuctionHouseFrame, 0)
	walk(goods, 0)
	walk(item, 0)
	walk(form, 0)
	check(seen > 10, "widgets gone through: " .. seen)
	-- And in the files, where a widget may not have been made here.
	local toc = assert(io.open("../AzerothCapital/AzerothCapital.toc"))
	local files = 0
	for name in toc:read("*a"):gmatch("([%w_\\/]+%.lua)") do
		local f = io.open("../AzerothCapital/" .. name:gsub("\\", "/"))
		if f then
			files = files + 1
			local text = f:read("*a")
			f:close()
			for _, k in ipairs(N.Layout) do check(not text:find("[%w_%]%)]%." .. k .. "%s*=[^=]"), name .. " writes " .. k) end
		end
	end
	toc:close()
	check(files > 80, "every file looked at: " .. files)
end

-- --------------------------------------------- a page opened on a click
do
	local real, D = AuctionHouseFrame, AuctionHouseFrameDisplayMode
	local asked = {}
	AuctionHouseFrameDisplayMode = { Buy = { "x" }, Auctions = { "y" } }
	AuctionHouseFrame = { displayMode = AuctionHouseFrameDisplayMode.Buy, GetDisplayMode = function(self) return self.displayMode end, SetDisplayMode = function(self, mode) asked[#asked + 1] = mode self.displayMode = mode end }
	check(ns.Items.Page("Buy") and #asked == 0, "the page already open: the game's window left alone")
	check(ns.Items.Page("Auctions") and #asked == 1 and ns.Trail.Last(1)[1]:find("opens the page Auctions", 1, true), "another: opened, and among the last steps")
	check(ns.Items.Page("Other") == false, "one this client does not have: no")
	AuctionHouseFrame, AuctionHouseFrameDisplayMode = real, D
end

-- -------------------------------------------------- the bags, by every slot
do
	local one, two = mock.bagFrames[1], {}
	local was = one.Items
	one.Items = { two, {} }
	check(C.Names(C.Marks()) == "", "nothing marked: " .. C.Names(C.Marks()))
	running = OURS
	write(one.Items[2], "bagID", 3)
	running = nil
	check(C.Names(C.Marks()):find("bag slots (AzerothCapital)", 1, true), "the second slot alone is enough: " .. C.Names(C.Marks()))
	one.Items = { two }
	running = OURS
	write(one, "size", 16)
	running = nil
	check(C.Names(C.Marks()) == "what opened the bags (AzerothCapital)", "opened in the addon's name: said: " .. C.Names(C.Marks()))
	wrote[one], one.Items, one.size = nil, was, nil
end

-- ------------------------------------------------ the length, by the setting
do
	ah:Show()
	local d = sell.Duration
	local set = d.SetDuration
	local direct = 0
	d.SetDuration = function(self, i) direct = direct + 1 write(self, "durationIndex", i) return set(self, i) end
	-- (The game's OnShow: the setting, when the window has no length yet.)
	d.GetDuration = function(self) return self.durationIndex or tonumber(GetCVar("auctionHouseDurationDropdown")) end
	d.IsVisible = function(self) return self.visible end
	d.visible = true
	d.Hide = function(self) self.visible = false end
	d.Show = function(self)
		self.visible = true
		game(function() if self.durationIndex == nil then write(self, "durationIndex", tonumber(GetCVar("auctionHouseDurationDropdown"))) end end)
	end
	SetCVar("auctionHouseDurationDropdown", 3)
	addon(A.WriteLength, sell, 2)
	check(d:GetDuration() == 2 and direct == 0 and C.Writer(d, "durationIndex") == nil, "the length advised, and the game's own hand wrote it: " .. tostring(d:GetDuration()) .. " " .. direct)
	check(GetCVar("auctionHouseDurationDropdown") == "3", "the player's own length is still the one the game keeps")
	addon(A.WriteLength, sell)
	check(d:GetDuration() == 3 and direct == 0, "no advice: his own")
	-- The window out of sight, or a length that does not take: the game's
	-- own function, as before.
	d.visible = false
	addon(A.WriteLength, sell, 1)
	check(d:GetDuration() == 1 and direct == 1 and GetCVar("auctionHouseDurationDropdown") == "3", "the sell window not on screen: written directly")
	d.visible = true
	d.Show = function(self) self.visible = true end
	SetCVar("auctionHouseDurationDropdown", 3)
	addon(A.WriteLength, sell, 2)
	check(d:GetDuration() == 2 and direct == 2, "a window that does not read the setting: written directly")
	ah:Hide()
end

-- ------------------------------------------- the self-test and the reports
do
	wrote[ah] = { displayMode = OURS }
	check(C.Status():find("auction mode (AzerothCapital)", 1, true) ~= nil, "the self-test names the field: " .. C.Status())
	ns.Selftest(true)
	local found
	for _, n in ipairs(AzerothCapitalDB.selftest.notes) do if n:find("game fields written by addons: auction mode", 1, true) then found = true end end
	check(found, "in the notes the app reads")
	AzerothCapitalDB.errors = {}
	mock.fire("ADDON_ACTION_BLOCKED", "AzerothCapital", "UseContainerItem()")
	local e = AzerothCapitalDB.errors[1]
	check(e and e.m:find("^blocked: UseContainerItem%(%)") and e.m:find("; written by addons: auction mode (AzerothCapital)", 1, true), "a refused action is kept with the fields written: " .. tostring(e and e.m))
	local item = ns.News.Items(1)[1]
	check(item and item.text:find("scrivi /reload", 1, true), "and the player is told what sets it right: " .. tostring(item and item.text))
	AzerothCapitalDB.errors = {}
	wrote[ah] = nil
end

-- ------------------------------------- the writing an older version lost
do
	local s = AzerothCapitalDB.settings
	local function said()
		for _, e in ipairs(ns.News.Items(20)) do if e.key == "writing-off" then return e end end
	end
	s.writeBoxes = false
	check(not ns.OfferWriting() and not said(), "turned off by the player: nothing is said")
	AzerothCapitalDB.errors = { { m = "blocked: PurchaseBankTab() (bank, profession)", v = ns.version, n = 1, at = ns.Now() } }
	check(not ns.OfferWriting(), "a block of this very version: nothing is promised")
	AzerothCapitalDB.errors[1].v = "0.28.0"
	check(ns.OfferWriting() and said() and said().text:find("Opzioni › Avanzate", 1, true), "an older version's block turned it off: said, with where to turn it back on")
	check(s.writeBoxes == false and not ns.OfferWriting(), "once, and never turned on by itself")
	s.writeBoxes, s.writeOffered, AzerothCapitalDB.errors = nil, nil, {}
end

-- -------------------------------------- the item at an empty place, no error
check(ns.ItemAt(nil) == nil and ns.ItemAt(ItemLocation:CreateFromBagAndSlot(0, 30)) == nil, "an empty place of the bags: no item, no error")
check(ns.ItemAt(ItemLocation:CreateFromBagAndSlot(0, 3)) == 765, "a full one: its item")

io.write(string.format("%d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
