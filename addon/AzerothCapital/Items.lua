-- Azeroth Capital — an item, wherever the addon names it: its page at the
-- auction house, its name to copy, its link in the chat.
--
-- At the auction house a right-click (or the Market tab's "At the AH"
-- button) opens the item's own page there, with its listings, as clicking
-- it in the game's results would: buying stays the game's own button.
-- Elsewhere the item's name is shown selected in a small box, ready for
-- Ctrl+C (Cmd+C on a Mac): the game cannot write the clipboard itself.
-- Shift-click puts its link in the chat being typed (ChatFrameUtil, the
-- client's own way, as its windows do). The name is the
-- client's own (an Italian client searches "Sanguesacro", not
-- "Kingsblood").

local _, ns = ...
local I = {}
ns.Items = I

-- The item's name in the client's language, else the one given.
function I.Name(itemID, fallback)
	local name = itemID and C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
	if type(name) ~= "string" or name == "" then
		local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
		name = itemID and info and (info(itemID))
	end
	if type(name) ~= "string" or name == "" then
		if itemID then ns.RequestItem(itemID) end
		name = fallback
	end
	if type(name) ~= "string" then return nil end
	-- Never a link or a colour: plain text to type or paste.
	return (name:gsub("|", ""):gsub("%c", " "))
end

function I.AuctionOpen()
	return AuctionHouseFrame ~= nil and AuctionHouseFrame.IsShown ~= nil and AuctionHouseFrame:IsShown() and true or false
end

-- The item's page at the open auction house: its listings, the game's buy
-- button. The page opens on the item's key, and the client knows a key
-- only once it has loaded it: asking for it (GetItemKeyInfo) loads it,
-- and the page opens when the client says it came (ITEM_KEY_ITEM_INFO_RECEIVED),
-- never a search by name meanwhile (a name search matches any item whose
-- name holds it, and only in the client's language). The page opens only
-- while the window still shows the view it showed when asked, a buy view:
-- a player who moved on (the sell window, the Auctions tab, another item's
-- page, another addon's tab) is never pulled back. A key that has not
-- come in I.KEY_WAIT seconds: the item's exact name searched once
-- instead. A client that cannot open an item's page: the exact name
-- searched. Returns "page", "wait" (the page opens when the key comes),
-- "search" or nil (the house is closed).
I.KEY_WAIT = 5 -- seconds the page waits for its key
I.waiting = nil -- { id, fallback, at, view }: the item whose page waits for its key

local function viewOf(ah)
	if type(ah.GetDisplayMode) ~= "function" then return nil end
	local ok, mode = pcall(ah.GetDisplayMode, ah)
	return ok and mode or nil
end

-- Whether the page that waits (`w`) may still open: still the item
-- wanted, the house open, its window on the same buy view as when asked.
local function stillWanted(w)
	if not (w and I.waiting == w and I.AuctionOpen()) then return false end
	local ah = AuctionHouseFrame
	if viewOf(ah) ~= w.view then return false end
	local A = ns.NativeAuction
	return not (A and A.Side) or A.Side() == "buy"
end

-- A page of the auction house (a name of AuctionHouseFrameDisplayMode's:
-- "Buy", "Auctions"), opened on the player's click; true when it is on
-- screen. The game holds its mode to be the addon's until the visit ends
-- (Clean.lua empties it then), so a page already open is left alone.
function I.Page(mode)
	local ah, D = AuctionHouseFrame, AuctionHouseFrameDisplayMode
	if not (type(ah) == "table" and type(D) == "table" and D[mode] and type(ah.SetDisplayMode) == "function") then return false end
	if viewOf(ah) == D[mode] then return true end
	ns.Trail.Add("opens the page " .. mode .. " of the auction house")
	return (pcall(ah.SetDisplayMode, ah, D[mode]))
end

-- `name` in the house's search bar, searched exactly: the game's own
-- search with its exact-match filter (Enum.AuctionHouseFilter.ExactMatch)
-- beside the player's filters; a client without it, the search bar's own
-- search. True when it went.
local function searchName(ah, name)
	if not (name and type(ah.SetSearchText) == "function" and ah.SearchBar and type(ah.SearchBar.StartSearch) == "function") then return false end
	I.Page("Buy")
	local ok, set = pcall(ah.SetSearchText, ah, name)
	if not (ok and set ~= false) then return false end
	local exact = Enum and Enum.AuctionHouseFilter and Enum.AuctionHouseFilter.ExactMatch
	local bar, fb = ah.SearchBar, ah.SearchBar.FilterButton
	if exact and type(ah.SendBrowseQuery) == "function" and type(fb) == "table" and type(fb.CalculateFiltersArray) == "function" and type(fb.GetLevelRange) == "function" then
		local okF, filters = pcall(fb.CalculateFiltersArray, fb)
		local okL, minLevel, maxLevel = pcall(fb.GetLevelRange, fb)
		if okF and type(filters) == "table" and okL then
			local has = false
			for _, f in ipairs(filters) do if f == exact then has = true end end
			if not has then filters[#filters + 1] = exact end
			if pcall(ah.SendBrowseQuery, ah, name, minLevel, maxLevel, filters) then return true end
		end
	end
	return pcall(bar.StartSearch, bar) and true or false
end

-- Gear is on sale under its item level's own key: a search of the bare item
-- finds none of it.
function I.Gear(itemID)
	local get = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
	if type(get) ~= "function" or not itemID then return false end
	local class = select(6, get(itemID))
	return class == 2 or class == 4
end
-- The key its auctions go by, for gear only once the client knows its level.
function I.KeyOf(itemID)
	local C = C_AuctionHouse
	if not (itemID and C and C.MakeItemKey) then return nil end
	if not I.Gear(itemID) then return C.MakeItemKey(itemID) end
	local get = C_Item and C_Item.GetItemInfo or GetItemInfo
	local level = type(get) == "function" and tonumber((select(4, get(itemID)))) or nil
	return level and C.MakeItemKey(itemID, level) or nil
end
-- Asks the auction house for what is on sale of an item, the cheapest first.
-- Gear the way the game's own sell window does, every level of it; the answer
-- comes under the bare item's key in either case.
function I.AskAuctions(itemID)
	local C = C_AuctionHouse
	local key = C.MakeItemKey and C.MakeItemKey(itemID) or { itemID = itemID }
	local order = Enum and Enum.AuctionHouseSortOrder
	local send = I.Gear(itemID) and type(C.SendSellSearchQuery) == "function" and C.SendSellSearchQuery or C.SendSearchQuery
	send(key, { { sortOrder = order and order.Price or 0, reverseSort = false }, }, true)
end

function I.ToAuction(itemID, fallback)
	if not I.AuctionOpen() or not ns.WriteBoxes() then return nil end
	local ah = AuctionHouseFrame
	local key = I.KeyOf(itemID)
	if key and type(C_AuctionHouse.GetItemKeyInfo) == "function" and type(ah.SelectBrowseResult) == "function" then
		local ok, info = pcall(C_AuctionHouse.GetItemKeyInfo, key)
		if ok and info then
			I.waiting = nil
			local min = ns.GetPrice and ns.GetPrice(itemID)
			-- From one item's page to another's: the game asks for an item's
			-- auctions only as its page comes on screen, and one that is
			-- there already would stay empty, its quantity at 1. Through the
			-- list, then, in the same instant.
			local D, view = AuctionHouseFrameDisplayMode, viewOf(ah)
			if type(D) == "table" and view and (view == D.CommoditiesBuy or view == D.ItemBuy) then I.Page("Buy") end
			if pcall(ah.SelectBrowseResult, ah, { itemKey = key, minPrice = tonumber(min) or 0 }) then return "page" end
		elseif ok then
			-- Asked for: the page opens when the client has it.
			local w = { id = itemID, fallback = fallback, at = ns.Now(), view = viewOf(ah) }
			I.waiting = w
			if C_Timer and C_Timer.After then
				C_Timer.After(I.KEY_WAIT, function()
					if I.waiting ~= w then return end
					local still = stillWanted(w)
					I.waiting = nil
					if not still then return end
					-- The key never came: its exact name, once.
					if searchName(ah, I.Name(itemID, fallback)) then return end
					ns.Flash(ns.T("Il gioco non ha ancora caricato questo oggetto: riprova tra un attimo.", "The game has not loaded this item yet: try again in a moment."))
				end)
			end
			return "wait"
		end
	end
	if searchName(ah, I.Name(itemID, fallback)) then return "search" end
	return nil
end

-- The key of the item whose page waits came: its page opens (the buy
-- page's quantity is written by the page's own hook, NativeAuction.lua),
-- unless the player moved on meanwhile.
function I.OnItemKey(itemID)
	local w = I.waiting
	if not (w and w.id == itemID) then return end
	local still = stillWanted(w)
	I.waiting = nil
	if not still or ns.Now() - w.at > I.KEY_WAIT then return end
	I.ToAuction(itemID, w.fallback)
end
ns.On("ITEM_KEY_ITEM_INFO_RECEIVED", function(_, itemID) ns.Safe(I.OnItemKey, itemID) end)
ns.On("AUCTION_HOUSE_CLOSED", function() I.waiting = nil end)

-- --------------------------------------------------------------- copy box

local box

local function build()
	local Th = ns.Theme
	local f = Th.Window("AzerothCapitalCopyBox", 320, 74, "DIALOG")
	ns.Windows.Escape("AzerothCapitalCopyBox")
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
	f.edit = CreateFrame("EditBox", "AzerothCapitalCopyEdit", f, "InputBoxTemplate")
	f.edit:SetSize(290, 22)
	f.edit:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -30)
	f.edit:SetAutoFocus(false)
	Th.Input(f.edit)
	-- The text stays what it is: a key typed by mistake puts it back.
	f.edit:SetScript("OnTextChanged", function(self, user)
		if user and self:GetText() ~= f.text then
			self:SetText(f.text or "")
			self:HighlightText()
		end
	end)
	f.edit:SetScript("OnEscapePressed", function() f:Hide() end)
	f.edit:SetScript("OnEnterPressed", function() f:Hide() end)
	-- A second text to copy, under its own title (/ac feedback: the
	-- Discord invite under the feedback page); hidden otherwise.
	f.title2 = Th.Text(f, "heading")
	f.title2:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -58)
	f.title2:SetWidth(296)
	f.title2:SetJustifyH("LEFT")
	f.edit2 = CreateFrame("EditBox", "AzerothCapitalCopyEdit2", f, "InputBoxTemplate")
	f.edit2:SetSize(290, 22)
	f.edit2:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -76)
	f.edit2:SetAutoFocus(false)
	Th.Input(f.edit2)
	f.edit2:SetScript("OnTextChanged", function(self, user)
		if user and self:GetText() ~= f.second then
			self:SetText(f.second or "")
			self:HighlightText()
		end
	end)
	f.edit2:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	f.edit2:SetScript("OnEscapePressed", function() f:Hide() end)
	f.edit2:SetScript("OnEnterPressed", function() f:Hide() end)
	f.hint = Th.Text(f, "muted")
	f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -56)
	f.hint:SetWidth(296)
	f.hint:SetJustifyH("LEFT")
	f:Hide()
	return f
end

-- A text of several lines (a command's result): a bigger box that
-- scrolls, built the first time one is copied. A single-line box would
-- lose the line breaks.
local LONG_W, LONG_H = 520, 320
local long
local function longBox(f)
	if long then return long end
	local scroll = CreateFrame("ScrollFrame", "AzerothCapitalCopyScroll", f, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -30)
	scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -34, 30)
	local edit = CreateFrame("EditBox", "AzerothCapitalCopyLong", scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetMaxLetters(0)
	edit:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
	edit:SetWidth(LONG_W - 52)
	edit:SetScript("OnTextChanged", function(self, user)
		if user and self:GetText() ~= f.text then
			self:SetText(f.text or "")
			self:HighlightText()
		end
	end)
	edit:SetScript("OnEscapePressed", function() f:Hide() end)
	scroll:SetScrollChild(edit)
	long = { scroll = scroll, edit = edit }
	return long
end

-- Shows `text` selected, ready to copy. `more` (optional): { hint, second,
-- secondTitle }: the line under the box in place of the usual one, and a
-- second text to copy under its own title.
function I.Copy(text, title, more)
	if type(text) ~= "string" or text == "" then return false end
	box = box or build()
	box.text = text
	box.title:SetText(title or ns.T("Copia il nome", "Copy the name"))
	local hint = type(more) == "table" and more.hint or IsMacClient and IsMacClient() and ns.T("Cmd+C per copiare, poi Esc.", "Cmd+C to copy, then Esc.")
		or ns.T("Ctrl+C per copiare (Cmd+C su Mac), poi Esc.", "Ctrl+C to copy (Cmd+C on a Mac), then Esc.")
	-- Several lines: the box that scrolls, all of it selected.
	if text:find("\n", 1, true) then
		longBox(box)
		box:SetSize(LONG_W, LONG_H)
		box.title:SetWidth(LONG_W - 24)
		box.edit:Hide()
		box.title2:Hide()
		box.edit2:Hide()
		box.second = nil
		box.hint:ClearAllPoints()
		box.hint:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 12, 10)
		box.hint:SetText(hint)
		long.scroll:Show()
		long.edit:SetText(text)
		box:Show()
		long.edit:SetFocus()
		long.edit:HighlightText()
		return true
	end
	if long then long.scroll:Hide() end
	box.title:SetWidth(296)
	box.edit:Show()
	local second = type(more) == "table" and type(more.second) == "string" and more.second ~= "" and more.second or nil
	box.second = second
	box.hint:ClearAllPoints()
	if second then
		box:SetSize(320, 122)
		box.title2:SetText(more.secondTitle or "")
		box.edit2:SetText(second)
		box.title2:Show()
		box.edit2:Show()
		box.hint:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -104)
	else
		box:SetSize(320, 74)
		box.title2:Hide()
		box.edit2:Hide()
		box.hint:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -56)
	end
	box.hint:SetText(hint)
	-- A longer line under the box (the steps after a blocked action) makes
	-- the box taller, not cut.
	local tall = 0
	if type(box.hint.GetStringHeight) == "function" then
		local ok, h = pcall(box.hint.GetStringHeight, box.hint)
		tall = ok and tonumber(h or 0) or 0
	end
	if tall > 14 then box:SetHeight((second and 104 or 56) + tall + 12) end
	box.edit:SetText(text)
	box:Show()
	box.edit:SetFocus()
	box.edit:HighlightText()
	return true
end
I.Box = function() return box end
-- The box of several lines, once one was copied: { scroll, edit }.
I.LongBox = function() return long end

-- ---------------------------------------------------------- what a click does

-- The client's way to put a link in the chat being typed:
-- ChatFrameUtil.InsertLink (Forever's own UI source, as its windows call
-- it); the old global ChatEdit_InsertLink only where the client still has
-- it (with its deprecation fallbacks on). nil when neither is there.
function I.InsertLinkFunction()
	local U = ChatFrameUtil
	if type(U) == "table" and type(U.InsertLink) == "function" then return U.InsertLink end
	if type(ChatEdit_InsertLink) == "function" then return ChatEdit_InsertLink end
	return nil
end

-- The link in the chat being typed, when one is.
local function toChat(itemID)
	local insert = I.InsertLinkFunction()
	if not (insert and itemID) then return false end
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local link = info and select(2, info(itemID))
	if type(link) ~= "string" then return false end
	local ok, done = pcall(insert, link)
	return ok and done and true or false
end

-- A modified click on an item: Shift puts it in the chat (or copies its
-- name when no chat is open); the right button opens it at the auction
-- house (or copies its name when the house is closed). Returns true when
-- the click was this kind of click.
function I.Click(itemID, fallback, button)
	if not itemID then return false end
	local shift = IsShiftKeyDown and IsShiftKeyDown()
	if not shift and button ~= "RightButton" then return false end
	if shift and toChat(itemID) then return true end
	if button == "RightButton" and I.ToAuction(itemID, fallback) then return true end
	I.Copy(I.Name(itemID, fallback) or "", (not I.AuctionOpen()) and ns.T("Copia il nome e incollalo nella ricerca dell'asta", "Copy the name and paste it in the auction house's search") or nil)
	return true
end

-- The line a row's tooltip ends with.
function I.Hint()
	if I.AuctionOpen() then
		return ns.T("Clic destro: apri la sua pagina all'asta · Maiusc-clic: in chat", "Right-click: open its auction page · Shift-click: into the chat")
	end
	return ns.T("Clic destro: copia il nome per l'asta · Maiusc-clic: in chat", "Right-click: copy its name for the auction house · Shift-click: into the chat")
end
