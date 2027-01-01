-- Azeroth Capital — what the addon leaves written in the game's own
-- windows, taken away again.
--
-- The client remembers which addon wrote each field of the game's windows,
-- and holds what the game does after reading one of them to be that
-- addon's doing: an action kept for the game's own interface is then
-- refused (ns.Blocked in Core.lua). Two fields of the auction window are
-- read again each time it opens, just before the bags are opened beside
-- it; and what the window does as it closes is remembered by the bags,
-- which every merchant, bank and mailbox opens after it. An item used from
-- the bags in a fight was refused that way, long after the auction house.
--
-- The fields that began it are written no more (0.30: the lines and buttons
-- the addon adds to those windows carried one each, which the game read as
-- it laid the window out: Native.lua, on the game's layouts). What is below
-- stays for what another addon, or a field not known yet, leaves there.
--
-- So, once the auction window is closed, if an addon wrote in it:
--   * its display mode is forgotten (the game sets it anew as it opens);
--   * the bags are closed once more by their own close button, with none
--     open: the game forgets who had opened them.
-- The kind of bank on show, which an item used from the bags reads too, is
-- watched and never emptied: the bank opens the bags before it sets it, and
-- without one they come out undrawn, with errors. It is clean when what
-- opened the bags was.
--
-- Nothing else is written, nothing is hooked, and /ac selftest says which
-- of the watched fields an addon wrote last (C.Status).

local _, ns = ...
local C = {}
ns.Clean = C

local function at(...)
	local t = _G
	for i = 1, select("#", ...) do
		if type(t) ~= "table" then return nil end
		t = t[(select(i, ...))]
	end
	return type(t) == "table" and t or nil
end

local function shown(f)
	return type(f) == "table" and type(f.IsShown) == "function" and f:IsShown() and true or false
end

-- The addon that wrote a field of a game's table last, or nil (the game's
-- own, or the client does not say).
function C.Writer(t, key)
	if type(t) ~= "table" or type(issecurevariable) ~= "function" then return nil end
	local ok, clean, addon = pcall(issecurevariable, t, key)
	if not ok or clean then return nil end
	return type(addon) == "string" and addon or "?"
end

-- Empties a field and forgets who wrote it. Setting it to nil is not
-- enough: the table keeps its place, and who wrote it, until it is laid out
-- anew. Empty places are asked of it until that happens (they leave
-- nothing behind). True when the client says that the field is clean.
C.MOST = 4096
function C.Forget(t, key)
	if type(t) ~= "table" or type(issecurevariable) ~= "function" then return false end
	rawset(t, key, nil)
	for k = 1, C.MOST do
		if not C.Writer(t, key) then return true end
		if rawget(t, -k) == nil then rawset(t, -k, nil) end
	end
	return false
end

-- -------------------------------------------------------------- the marks

-- The fields watched: { name, table, key, the auction house reads it }.
local WATCHED = {
	{ "auction mode", function() return at("AuctionHouseFrame") end, "displayMode", true },
	{ "auction goods", function() return at("AuctionHouseFrame", "CommoditiesSellFrame") end, "itemLocation", true },
	{ "auction item", function() return at("AuctionHouseFrame", "ItemSellFrame") end, "itemLocation", true },
	{ "goods length", function() return at("AuctionHouseFrame", "CommoditiesSellFrame", "Duration") end, "durationIndex", true },
	{ "item length", function() return at("AuctionHouseFrame", "ItemSellFrame", "Duration") end, "durationIndex", true },
	{ "recipe", function() return at("ProfessionsFrame", "CraftingPage", "SchematicForm") end, "currentRecipeInfo" },
	{ "crafts", function() return at("ProfessionsFrame", "CraftingPage", "CreateMultipleInputBox") end, "currentValue" },
	{ "bank", function() return at("BankPanel") end, "bankType" },
}

-- The bags, window by window: the place of each of their items (an item
-- used reads its own), and whether the addon's name was on what opened them
-- last (each window keeps its size from then: no harm by itself, and what
-- marks the merchant's and the mail's pages opened with them).
local function bagMarks()
	local slots, opened = nil, nil
	for _, f in ipairs(C.BagFrames() or {}) do
		if type(f) == "table" then
			opened = opened or C.Writer(f, "size")
			for _, b in ipairs(type(f.Items) == "table" and f.Items or {}) do
				slots = slots or C.Writer(b, "bagID")
			end
		end
	end
	return slots, opened
end

-- { { name, addon }, … } of the watched fields an addon wrote last;
-- `auction`: those the auction window reads alone.
function C.Marks(auction)
	local out = {}
	for _, w in ipairs(WATCHED) do
		local addon = (w[4] or not auction) and C.Writer(w[2](), w[3])
		if addon then out[#out + 1] = { w[1], addon } end
	end
	if not auction then
		local slots, opened = bagMarks()
		if slots then out[#out + 1] = { "bag slots", slots } end
		if opened then out[#out + 1] = { "what opened the bags", opened } end
	end
	return out
end

-- Their names in one line ("bank (AzerothCapital)"), "" when none.
function C.Names(marks)
	local parts = {}
	for _, m in ipairs(marks) do parts[#parts + 1] = m[1] .. " (" .. m[2] .. ")" end
	return table.concat(parts, ", ")
end

-- -------------------------------------------------------------- the bags

-- The game's bag windows, one a bag and the one of them all. Never through
-- ContainerFrameUtil_EnumerateContainerFrames: the game makes that list the
-- first time it is asked for, and keeps who asked. nil on a client without.
function C.BagFrames()
	local each = at("ContainerFrameContainer", "ContainerFrames")
	if not each then return nil end
	local list = {}
	for _, f in ipairs(each) do list[#list + 1] = f end
	list[#list + 1] = at("ContainerFrameCombinedBags")
	return list
end

local function bagsOpen()
	for _, f in ipairs(C.BagFrames() or {}) do
		if shown(f) then return true end
	end
	return false
end

-- The game forgets who opened the bags: their own close button, pressed
-- with no bag open (ContainerFrameCombinedBagsMixin.Close, CloseAllBags).
-- Only where the game's own bags are in use (C.bagsSeen): an addon's bags
-- would be closed by it. True when pressed.
function C.ForgetBags()
	if not C.bagsSeen or bagsOpen() then return false end
	local all = at("ContainerFrameCombinedBags")
	local button = all and all.CloseButton
	local M = ContainerFrameCombinedBagsMixin
	if not (type(button) == "table" and type(button.Click) == "function" and type(M) == "table" and M.Close ~= nil and all.onCloseCallback == M.Close) then return false end
	return (pcall(button.Click, button))
end

-- --------------------------------------------------------- after the visit

-- When the bags are asked to forget, in seconds after the auction house:
-- at once, and again later while a bag is open.
C.TRIES = { 0.1, 3, 10, 30 }

function C.AfterAuction()
	local ah = at("AuctionHouseFrame")
	if not ah or shown(ah) or #(C.marked or {}) == 0 then return end
	if C.Writer(ah, "displayMode") then C.Forget(ah, "displayMode") end
	ns.Trail.Add("cleans the auction window")
	local visit = {}
	C.visit = visit
	for _, wait in ipairs(C.TRIES) do
		C_Timer.After(wait, function()
			if C.visit ~= visit or shown(ah) then return end
			if C.ForgetBags() then
				C.visit = nil
				ns.Trail.Add("the bags forget who opened them")
			end
		end)
	end
end

local function after(f)
	if C_Timer and C_Timer.After then C_Timer.After(0, function() ns.Safe(f) end) end
end
ns.On("AUCTION_HOUSE_SHOW", function()
	C.visit = nil
	-- (The bags opened with the house: once its window has opened them.)
	if C_Timer and C_Timer.After then C_Timer.After(0.3, function() C.bagsSeen = C.bagsSeen or bagsOpen() end) end
end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	-- (The window's own closing read these.)
	C.marked = C.Marks(true)
	after(C.AfterAuction)
end)
-- (A while after the login, with the news already on screen.)
ns.On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.After then C_Timer.After(12, function() ns.Safe(ns.OfferWriting) end) end
end)

-- One line for the self-test.
function C.Status()
	if type(issecurevariable) ~= "function" then return "game fields written by addons: not told by this client" end
	local now, closed = C.Names(C.Marks()), C.marked and C.Names(C.marked)
	return "game fields written by addons: " .. (now ~= "" and now or "none") .. (closed and closed ~= "" and ("; as the auction house closed: " .. closed) or "")
end
