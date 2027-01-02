-- Minimal simulation of the WoW Forever client API (Interface 16001) used
-- by the Azeroth Capital addon. Only what the addon calls is modelled;
-- every value is synthetic.

local M = { events = {}, frames = {}, printed = {}, now = 1765000000 }

-- ----------------------------------------------------------- environment

function print(...)
	local parts = {}
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
	M.printed[#M.printed + 1] = table.concat(parts, " ")
end

date = os.date
function GetServerTime() return M.now end
function GetLocale() return "itIT" end
function GetBuildInfo() return "1.60.1", "71309", "Dec 5 2026", 16001 end
function GetCurrentRegionName() return "EU" end
function InCombatLockdown() return false end
function IsShiftKeyDown() return false end

Enum = {
	BagIndex = { Backpack = 0, ReagentBag = 5, Bank = -1, CharacterBankTab_1 = 6, CharacterBankTab_2 = 7, CharacterBankTab_3 = 8 },
	GameRule = { PvPRuleset = 101, RPRuleset = 102, HardcoreRuleset = 103 },
	CraftingReagentType = { Basic = 1, Optional = 0 },
	TooltipDataType = { Item = 0, Unit = 2 },
	AuctionHouseSortOrder = { Price = 0, Name = 1 },
	ItemCommodityStatus = { Unknown = 0, Item = 1, Commodity = 2 },
	-- (AUCTION_HOUSE_SHOW_ERROR's codes, as the client numbers them.)
	AuctionHouseError = { NotEnoughMoney = 0, HigherBid = 1, BidIncrement = 2, BidOwn = 3, ItemNotFound = 4, RestrictedAccountTrial = 5, HasRestriction = 6,
		IsBusy = 7, Unavailable = 8, ItemHasQuote = 9, DatabaseError = 10, MinBid = 11, NotEnoughItems = 12, RepairItem = 13, UsedCharges = 14, QuestItem = 15,
		BoundItem = 16, ConjuredItem = 17, LimitedDurationItem = 18, IsBag = 19, EquippedBag = 20, WrappedItem = 21, LootItem = 22, DoubleBid = 23,
		FavoritesMaxed = 24, ItemNotAvailable = 25, ItemBoundToAccountUntilEquip = 26 },
}

M.rules = {}
M.crafted = {}
C_GameRules = { IsGameRuleActive = function(rule) return M.rules[rule] == true end }

-- The game's own settings (strings, kept between visits).
M.cvars = { auctionHouseDurationDropdown = "3" }
function GetCVar(name) return M.cvars[name] end
function SetCVar(name, value) M.cvars[name] = tostring(value) end

C_Timer = { After = function(_, f) f() end }
-- The game's profiling clock (ms), still unless a test moves it: the
-- figures the addon measures of itself (/ac perf) and saves are the same
-- on every run. Tests of work spread over frames set their own clock.
M.clockMs = 0
function debugprofilestop() return M.clockMs end
-- A post-hook, as the game's: runs after the original, with its arguments.
function hooksecurefunc(t, name, fn)
	if type(t) == "string" then t, name, fn = _G, t, name end
	local original = t[name]
	t[name] = function(...)
		local r = { original(...) }
		fn(...)
		return unpack(r)
	end
end
M.addons = {}
C_AddOns = { IsAddOnLoaded = function(name) return M.addons[name] == true end }
C_EventUtils = { IsEventValid = function(e) return e ~= "EVENT_NOT_IN_THIS_CLIENT" end }

-- ---------------------------------------------------------------- frames

-- Widgets accept any method (layout calls are no-ops) and model what the
-- tests look at: events, scripts, text, visibility, enabled state, clicks.
local Widget = {}
function Widget:RegisterEvent(e)
	self.registered[e] = true
	local units = rawget(self, "units")
	if units then units[e] = nil end
end
-- A unit event registered for some units: the others' never arrive (the
-- unit is the event's first argument).
function Widget:RegisterUnitEvent(e, ...)
	self.registered[e] = true
	local units = rawget(self, "units")
	if not units then units = {} rawset(self, "units", units) end
	local only = {}
	for i = 1, select("#", ...) do only[(select(i, ...))] = true end
	units[e] = only
end
function Widget:SetScript(name, fn) self[name] = fn end
function Widget:Show() self.shown = true end
function Widget:Hide() self.shown = false end
function Widget:IsShown() return self.shown end
function Widget:SetText(t) self.text = t end
function Widget:GetText() return self.text end
function Widget:Enable() self.enabled = true end
function Widget:Disable() self.enabled = false end
function Widget:IsEnabled() return self.enabled end
-- (What a frame holds: its regions, its frames, what each is.)
local function region(self, kind)
	local r, list = M.widget(), rawget(self, "mockRegions") or {}
	r.mockKind, list[#list + 1] = kind, r
	rawset(self, "mockRegions", list)
	return r
end
function Widget:CreateFontString() return region(self, "FontString") end
function Widget:CreateTexture() return region(self, "Texture") end
function Widget:GetRegions() return unpack(rawget(self, "mockRegions") or {}) end
function Widget:GetChildren() return unpack(rawget(self, "mockKids") or {}) end
function Widget:GetObjectType() return rawget(self, "mockKind") or "Frame" end
function Widget:GetScript(name) return rawget(self, name) end
function Widget:CreateLine() return M.widget() end
function Widget:GetPoint() return self.point end
-- A click is a hardware event: restricted calls are allowed inside it,
-- one per click.
function Widget:Click()
	if not self.enabled or not rawget(self, "OnClick") then return false end
	M.hardware, M.clickCalls = true, 0
	self.OnClick(self, "LeftButton")
	M.hardware = false
	return true
end
local noop = function() end
local widgetMeta = { __index = function(_, k) return Widget[k] or noop end }

function M.widget()
	return setmetatable({ registered = {}, shown = true, enabled = true }, widgetMeta)
end

function CreateFrame(kind, name, parent)
	local f = M.widget()
	f.createdIn, f.mockKind = parent, kind
	if type(parent) == "table" then
		local kids = rawget(parent, "mockKids") or {}
		kids[#kids + 1] = f
		rawset(parent, "mockKids", kids)
	end
	M.frames[#M.frames + 1] = f
	if name then _G[name] = f end
	return f
end

-- The keys: the player's own bindings (M.bindings[command] = key) and the
-- overrides an addon sets, out of combat only.
M.bindings, M.overrides = {}, {}
function GetBindingKey(command) return M.bindings[command] end
function GetBindingText(key) return key == "SPACE" and "Space Bar" or key end
function SetOverrideBinding(owner, _, key, command)
	assert(type(owner) == "table" and not InCombatLockdown(), "SetOverrideBinding in combat")
	M.overrides[key] = command
end
function ClearOverrideBindings(owner)
	assert(type(owner) == "table" and not InCombatLockdown(), "ClearOverrideBindings in combat")
	M.overrides = {}
end
function StaticPopup_Visible(which) return M.popup == which and which or nil end

Minimap = M.widget()
M.reloads = 0
function ReloadUI() M.reloads = M.reloads + 1 end

function M.fire(event, ...)
	local unit = ...
	for _, f in ipairs(M.frames) do
		local handler = rawget(f, "OnEvent")
		local units = rawget(f, "units")
		local only = units and units[event]
		if f.registered[event] and handler and (not only or only[unit]) then handler(f, event, ...) end
	end
end

-- ------------------------------------------------------------------ unit

M.player = { guid = "Player-1403-0A1B2C3D", name = "Liraen", surname = "Ashwood", faction = "Alliance", race = "Human", class = "PRIEST", level = 38, money = 312045 }
M.npc = nil -- { guid, name } of the targeted NPC
-- Other units the tests set: M.units[token] = { guid, dead } ("target",
-- "mouseover", "pet").
M.units = {}
function UnitGUID(unit)
	if unit == "npc" then return M.npc and M.npc.guid end
	if M.units[unit] then return M.units[unit].guid end
	return M.player.guid
end
function UnitIsDead(unit) return M.units[unit] ~= nil and M.units[unit].dead == true end
-- Experience and the AFK flag (M.player.xp, xpMax, afk).
function UnitXP() return M.player.xp or 0 end
function UnitXPMax() return M.player.xpMax or 100000 end
function UnitIsAFK() return M.player.afk == true end
-- What repairing everything costs at a merchant now.
M.repairCost = 0
function GetRepairAllCost() return M.repairCost, M.repairCost > 0 end
-- Unit tokens are case-insensitive, as the game's ("NPC" is the trade
-- partner while the trade window is open).
function UnitName(unit)
	if type(unit) == "string" and unit:lower() == "npc" then return M.npc and M.npc.name end
	return M.player.name, M.player.surname
end
function strsplit(sep, s)
	local out = {}
	for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end
	return unpack(out)
end
function UnitFactionGroup() return M.player.faction end
function UnitRace() return M.player.race, M.player.race:upper() end
function UnitClass() return "Priest", M.player.class end
function UnitLevel() return M.player.level end
function GetMoney() return M.player.money end

-- ------------------------------------------------------------ containers

-- The link shows the item's name, with its random suffix when given.
local function link(id, bonus, suffix)
	local d = M.itemInfo and M.itemInfo[id]
	local name = (d and d[1] or "Item") .. (suffix and (" " .. suffix) or "")
	if bonus then
		return "|cff1eff00|Hitem:" .. id .. "::::::::38::::" .. #bonus .. ":" .. table.concat(bonus, ":") .. "|h[" .. name .. "]|h|r"
	end
	return "|cffffffff|Hitem:" .. id .. "::::::::38::::::|h[" .. name .. "]|h|r"
end
M.link = link

M.containers = {
	[0] = { { itemID = 2447, stackCount = 20 }, { itemID = 2447, stackCount = 20 }, { itemID = 765, stackCount = 7 } },
	[1] = { { itemID = 6948, stackCount = 1, isBound = true }, { itemID = 15210, stackCount = 1, bonus = { 12743 } } },
	[5] = { { itemID = 3371, stackCount = 5 } },
	[6] = { { itemID = 3371, stackCount = 60 } },
	[7] = { { itemID = 12360, stackCount = 2 } },
}
C_Container = {
	GetContainerNumSlots = function(bag)
		local c = M.containers[bag]
		return c and (#c + 2) or 0
	end,
	GetContainerNumFreeSlots = function() return M.freeSlots or 10 end,
	UseContainerItem = function(bag, slot)
		M.used = M.used or {}
		M.used[#M.used + 1] = { bag, slot }
		local c = M.containers[bag]
		if c then table.remove(c, slot) end
	end,
	GetContainerItemInfo = function(bag, slot)
		local c = M.containers[bag]
		local e = c and c[slot]
		if not e then return nil end
		return { itemID = e.itemID, stackCount = e.stackCount, isBound = e.isBound or false, isLocked = e.locked == true, hyperlink = link(e.itemID, e.bonus) }
	end,
}

function GetInventoryItemID(_, slot)
	if slot == 1 then return 4368 end
	return nil
end
function GetInventoryItemLink(_, slot)
	if slot == 1 then return link(4368) end
	return nil
end

-- ------------------------------------------------------------- economy

C_CurrencyInfo = { GetCurrencyInfo = function(id) if id == 3402 then return { name = "Merchant's Favor", quantity = 37 } end end }
C_Reputation = {
	GetFactionDataByID = function(id)
		if id == 2586 then
			return { name = "Azeroth Commerce Authority", reaction = 5, currentStanding = 4200, currentReactionThreshold = 3000, nextReactionThreshold = 9000 }
		end
	end,
}
function GetProfessions() return 1, 2, nil, nil, nil end
-- The recipe spells the character knows, as the game tells them.
function IsPlayerSpell(id) return false end
function GetProfessionInfo(i)
	if i == 1 then return "Alchimia", 1, 165, 225 end
	if i == 2 then return "Erbalismo", 2, 170, 225 end
end

C_TradeSkillUI = {
	IsTradeSkillLinked = function() return false end,
	IsTradeSkillGuild = function() return false end,
	GetBaseProfessionInfo = function() return { professionName = "Alchemy" } end,
	GetAllRecipeIDs = function() return { 2330, 2332, 3170, 9999 } end,
	CraftRecipe = function(id, n) M.crafted[#M.crafted + 1] = { id, n, M.hardware == true } end,
	GetRecipeCooldown = function(id) if id == 3170 then return M.cooldown3170 or 72000, true, 0, 0 end return 0 end,
	GetRecipeInfo = function(id)
		local names = { [2330] = "Minor Healing Potion", [2332] = "Minor Rejuvenation Potion", [3170] = "Elixir of Lion's Strength", [9999] = "Unknown Recipe" }
		return { recipeID = id, name = names[id], learned = id ~= 9999 }
	end,
	GetRecipeSchematic = function(id)
		if id == 2330 then
			return { outputItemID = 118, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {
				{ reagentType = 1, quantityRequired = 1, reagents = { { itemID = 2447 } } },
				{ reagentType = 1, quantityRequired = 1, reagents = { { itemID = 765 } } },
				{ reagentType = 1, quantityRequired = 1, reagents = { { itemID = 3371 } } },
				{ reagentType = 0, quantityRequired = 1, reagents = { { itemID = 99999 } } }, -- optional: ignored
			} }
		elseif id == 3170 then
			return { outputItemID = 2454, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {
				{ reagentType = 1, quantityRequired = 2, reagents = { { itemID = 2449 } } },
			} }
		end
		return { outputItemID = nil }
	end,
}

-- ------------------------------------------------------------------ mail

M.mail = {
	{ money = 42750 + 900, daysLeft = 29.5, items = {}, invoice = { "seller", "Elixir of Lion's Strength", "Somebuyer", 45000, 45000, 900, 2250, 0, 0, 0, 5 } },
	{ money = 0, daysLeft = 20, items = { { itemID = 2447, count = 10 } }, invoice = { "buyer", "Peacebloom", "Someseller", 6000, 6000, 0, 0, 0, 0, 0, 20 } },
	{ money = 500, daysLeft = 3, items = {} },
}
function GetInboxNumItems() return #M.mail end
function GetInboxHeaderInfo(i)
	local m = M.mail[i]
	if not m then return nil end
	-- …, wasRead, wasReturned, textCreated, canReply (letters from players)
	return nil, nil, m.sender or "Sender", m.subject or "Subject", m.money, m.cod or 0, m.daysLeft, #m.items, false, false, false, m.player or false
end
M.taken = {}
local function dropEmptyMail(i)
	local m = M.mail[i]
	if m and m.money == 0 and #m.items == 0 then table.remove(M.mail, i) end
end
function TakeInboxMoney(i)
	M.taken[#M.taken + 1] = { "money", M.mail[i].money }
	M.mail[i].money = 0
	dropEmptyMail(i)
end
function TakeInboxItem(i, a)
	local it = table.remove(M.mail[i].items, a)
	M.taken[#M.taken + 1] = { "item", it and it.itemID }
	dropEmptyMail(i)
end
function GetInboxItem(i, a)
	local it = M.mail[i].items[a]
	if not it then return nil end
	return "Item", it.itemID, nil, it.count
end
function GetInboxInvoiceInfo(i)
	local inv = M.mail[i].invoice
	if not inv then return nil end
	return unpack(inv)
end

-- ------------------------------------------------------------ auctions

M.owned = {
	-- Forever reports an owned stack's buyoutAmount per unit.
	{ auctionID = 1, itemKey = { itemID = 118 }, quantity = 5, buyoutAmount = 4500, status = 0, timeLeftSeconds = 43200 },
	{ auctionID = 2, itemKey = { itemID = 2454 }, quantity = 1, buyoutAmount = 9000, status = 1 },
}
M.ownedQueried = 0
M.calls, M.violations, M.searches = {}, {}, {}
M.commodityResults, M.itemResults = {}, {}
M.commodities = { [118] = true, [2447] = true, [765] = true, [3371] = true }

-- Restricted functions: only inside a click, at most one per click.
local function restricted(name)
	return function(...)
		if not M.hardware then
			M.violations[#M.violations + 1] = name .. " outside a click"
		else
			M.clickCalls = M.clickCalls + 1
			if M.clickCalls > 1 then M.violations[#M.violations + 1] = name .. ": second restricted call in one click" end
		end
		M.calls[#M.calls + 1] = { name, ... }
	end
end
-- A post function: what the game says inside the call itself, so before
-- any hook of it (M.postSays = { event, … }, said once).
local function posting(name)
	local call = restricted(name)
	return function(...)
		call(...)
		local say = M.postSays
		M.postSays = nil
		if say then M.fire(unpack(say)) end
	end
end
-- Several auctions of one post (`ids`), made one by one: an auction made
-- and how many so far, in this order or (`countFirst`) the other.
function M.makeSeveral(ids, countFirst)
	for n, id in ipairs(ids) do
		if countFirst then M.fire("AUCTION_MULTISELL_UPDATE", n, #ids) end
		M.fire("AUCTION_HOUSE_AUCTION_CREATED", id)
		if not countFirst then M.fire("AUCTION_MULTISELL_UPDATE", n, #ids) end
	end
end

local function itemAt(location)
	local c = M.containers[location.bag]
	return c and c[location.slot] and c[location.slot].itemID
end

-- The full scan: the listings the server would replicate. A listing has
-- a seller's name only when a test gives it one (`owner`), as the game
-- gives none for a listing whose seller it has not loaded: the scan sums
-- up who sells each item, and a name every listing shared would be one
-- seller of everything.
M.replicate, M.replicateRequests = {}, 0
M.keySearches, M.browse = {}, {}
C_AuctionHouse = {
	ReplicateItems = function() M.replicateRequests = M.replicateRequests + 1 end,
	GetNumReplicateItems = function() return #M.replicate end,
	GetReplicateItemInfo = function(i)
		local r = M.replicate[i + 1]
		if not r then return nil end
		return "Item", 0, r.count, 1, true, 1, 0, 0, 0, r.buyout, 0, false, nil, r.owner, nil, 0, r.itemID, true
	end,
	GetReplicateItemLink = function(i)
		local r = M.replicate[i + 1]
		if not r then return nil end
		return r.link or M.link(r.itemID, r.bonus, r.suffix)
	end,
	QueryOwnedAuctions = function() M.ownedQueried = M.ownedQueried + 1 end,
	GetOwnedAuctions = function() return M.owned end,
	MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end,
	IsThrottledMessageSystemReady = function() return not M.throttled end,
	SendSearchQuery = function(key) M.searches[#M.searches + 1] = key.itemID end,
	-- (One search for many items: what is on sale of them, M.browse.)
	SearchForItemKeys = function(keys)
		assert(#keys > 0 and #keys <= 100, "too many keys: the server closes the connection")
		M.keySearches[#M.keySearches + 1] = keys
	end,
	GetBrowseResults = function() return M.browse end,
	HasFullBrowseResults = function() return true end,
	GetNumCommoditySearchResults = function(id) return #(M.commodityResults[id] or {}) end,
	GetCommoditySearchResultInfo = function(id, i) return M.commodityResults[id][i] end,
	GetNumItemSearchResults = function(key) return #(M.itemResults[key.itemID] or {}) end,
	GetItemSearchResultInfo = function(key, i) return M.itemResults[key.itemID][i] end,
	GetItemCommodityStatus = function(location) return M.commodities[itemAt(location)] and 2 or 1 end,
	GetAvailablePostCount = function(location)
		local id, n = itemAt(location), 0
		for _, bag in pairs(M.containers) do
			for _, e in pairs(bag) do if e.itemID == id then n = n + e.stackCount end end
		end
		return n
	end,
	CalculateCommodityDeposit = function(_, _, qty) return 15 * qty end,
	CalculateItemDeposit = function(_, _, qty) return 30 * (qty or 1) end,
	CancelCommoditiesPurchase = function() M.calls[#M.calls + 1] = { "CancelCommoditiesPurchase" } end,
	StartCommoditiesPurchase = restricted("StartCommoditiesPurchase"),
	-- (Blizzard documents no restriction on it: it may follow by itself.)
	ConfirmCommoditiesPurchase = function(...) M.calls[#M.calls + 1] = { "ConfirmCommoditiesPurchase", ... } end,
	PlaceBid = restricted("PlaceBid"),
	PostItem = posting("PostItem"),
	PostCommodity = posting("PostCommodity"),
	ConfirmPostItem = restricted("ConfirmPostItem"),
	ConfirmPostCommodity = restricted("ConfirmPostCommodity"),
	CancelAuction = restricted("CancelAuction"),
	CanCancelAuction = function() return true end,
	GetCancelCost = function() return 0 end,
}
ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
AuctionHouseFrame = M.widget()
ProfessionsFrame = M.widget()
UIParent = M.widget()
-- The screen: its physical pixels and the UI scale. UIParent is 768 units
-- high at a UI scale of 1, whatever the resolution, and as wide as the
-- screen's shape makes it; a smaller UI scale gives it more units.
function M.setScreen(width, height, scale)
	M.screen = { pw = width, ph = height, scale = scale or 1 }
end
M.setScreen(1920, 1080, 1)
UIParent.GetHeight = function() return 768 / M.screen.scale end
UIParent.GetWidth = function() return 768 / M.screen.scale * M.screen.pw / M.screen.ph end
UIParent.GetEffectiveScale = function() return M.screen.scale end
function GetPhysicalScreenSize() return M.screen.pw, M.screen.ph end
M.onScreen, M.sounds = {}, 0
UIErrorsFrame = { AddMessage = function(_, text) M.onScreen[#M.onScreen + 1] = text end }
SOUNDKIT = { TELL_MESSAGE = 3081 }
function PlaySound() M.sounds = M.sounds + 1 end

-- Last restricted call, or nil.
function M.lastCall()
	return M.calls[#M.calls]
end

-- ------------------------------------------------------------- merchant

M.merchant = {
	{ itemID = 3371, price = 20, stackCount = 1, numAvailable = -1 },
	{ itemID = 4368, price = 18000, stackCount = 1, numAvailable = 2 },
	{ itemID = 271621, price = 0, stackCount = 1, numAvailable = -1, hasExtendedCost = true, cost = { { 1000, "|cffffffff|Hcurrency:3402:0|h[Merchant's Favor]|h|r" } } },
	{ itemID = 262902, price = 0, stackCount = 1, numAvailable = -1, hasExtendedCost = true, cost = { { 15, "|cffffffff|Hcurrency:3402:0|h[Merchant's Favor]|h|r" } } },
	{ itemID = 9999, price = 0, stackCount = 1, numAvailable = -1, hasExtendedCost = true, cost = { { 3, "|cffffffff|Hitem:2447::::::|h[Peacebloom]|h|r" } } },
}
function GetMerchantNumItems() return #M.merchant end
function GetMerchantItemMaxStack() return 20 end
M.bought = {}
function BuyMerchantItem(i, qty)
	M.bought[#M.bought + 1] = { M.merchant[i].itemID, qty or 1 }
	-- (The price is a bundle's; the number asked for is in units.)
	local e = M.merchant[i]
	M.player.money = M.player.money - e.price * math.ceil((qty or e.stackCount or 1) / (e.stackCount or 1))
end
function GetMerchantItemID(i) return M.merchant[i] and M.merchant[i].itemID end
function GetMerchantItemCostInfo(i) return M.merchant[i].cost and #M.merchant[i].cost or 0 end
function GetMerchantItemCostItem(i, j)
	local c = M.merchant[i].cost[j]
	return 0, c[1], c[2], "Cost"
end
C_MerchantFrame = {
	GetItemInfo = function(i)
		local m = M.merchant[i]
		if not m then return nil end
		return { price = m.price, stackCount = m.stackCount, numAvailable = m.numAvailable, hasExtendedCost = m.hasExtendedCost or false }
	end,
}

-- ------------------------------------------------------------------- map

M.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
-- ------------------------------------------------------------------ loot

-- M.loot[i] = { link, quantity, source (GUID), sources = { GUID, … },
-- money = true for a slot of coins }.
M.loot = {}
M.fishing = false
Enum.LootSlotType = { None = 0, Item = 1, Money = 2, Currency = 3 }
function GetLootSlotType(i)
	local l = M.loot[i]
	if not l then return 0 end
	if l.money then return 2 end
	return l.link and 1 or 0
end
function GetNumLootItems() return #M.loot end
function GetLootSlotLink(i) return M.loot[i] and M.loot[i].link end
-- texture, name, quantity, currencyID, quality, locked, …
function GetLootSlotInfo(i)
	local l = M.loot[i]
	if not l then return nil end
	return 0, "Item", l.quantity or 1, nil, 1, false, false, nil, true
end
function GetLootSourceInfo(i)
	local l = M.loot[i]
	if not l then return nil end
	if l.sources then
		local out = {}
		for _, g in ipairs(l.sources) do out[#out + 1] = g; out[#out + 1] = 1 end
		return unpack(out)
	end
	return l.source
end
function IsFishingLoot() return M.fishing end

C_Map = {
	GetBestMapForUnit = function() return M.position and M.position.map end,
	GetPlayerMapPosition = function()
		if not M.position then return nil end
		return { GetXY = function() return M.position.x, M.position.y end }
	end,
	GetMapInfo = function(id) return { mapID = id, name = M.position and M.position.name or "?", parentMapID = 0 } end,
	SetUserWaypoint = function(p) M.userWaypoint = p end,
	ClearUserWaypoint = function() M.userWaypoint = nil end,
}
UiMapPoint = { CreateFromCoordinates = function(map, x, y) return { map = map, x = x, y = y } end }
C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
-- name, link, quality, ilvl, minLevel, type, subtype, stack, equipLoc,
-- icon, sellPrice, classID, subclassID, bindType
M.itemInfo = {
	[2447] = { "Peacebloom", 1, 5, 0, 20, 5, 7, 9, 0 },
	[765] = { "Silverleaf", 1, 5, 0, 20, 4, 7, 9, 0 },
	[3371] = { "Empty Vial", 1, 1, 0, 20, 1, 7, 11, 0 },
	[6948] = { "Hearthstone", 1, 1, 0, 1, 0, 15, 0, 1 },
	[7909] = { "Aquamarine", 2, 30, 0, 20, 500, 7, 4, 0 },
	[12360] = { "Arcanite Bar", 2, 55, 0, 20, 2000, 7, 7, 0 },
	[4368] = { "Flying Tiger Goggles", 2, 28, 23, 1, 1012, 4, 2, 2, "INVTYPE_HEAD" },
	[15210] = { "Raider Shortsword", 2, 20, 15, 1, 900, 2, 7, 2, "INVTYPE_WEAPON" },
	[15211] = { "Gnoll Skull Basher Cap", 2, 33, 28, 1, 700, 4, 1, 2, "INVTYPE_HEAD" },
	[15212] = { "Ironforged Helm", 2, 33, 28, 1, 900, 4, 4, 2, "INVTYPE_HEAD" },
	[271621] = { "Alchemy Certification", 3, 1, 0, 1, 0, 15, 0, 1 },
	[13517] = { "Recipe: Minor Healing Potion", 2, 10, 0, 1, 250, 9, 6, 0 },
	[13518] = { "Recipe: Elixir of Lion's Strength", 2, 10, 0, 1, 250, 9, 6, 0 },
	[262902] = { "Forged Delivery Receipt", 1, 1, 0, 20, 0, 15, 0, 0 },
}
M.itemStats = {
	[4368] = { ITEM_MOD_AGILITY_SHORT = 4, ITEM_MOD_STAMINA_SHORT = 3, RESISTANCE0_NAME = 40 },
	[15210] = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 9.5 },
	[15211] = { RESISTANCE0_NAME = 45 },
	[15212] = { RESISTANCE0_NAME = 300, STAMINA = 20 },
}
M.suffixStats = { ["of the Monkey"] = { ITEM_MOD_AGILITY_SHORT = 5, ITEM_MOD_STAMINA_SHORT = 5 } }
M.cachedItems = { [2447] = true, [765] = true, [3371] = true, [6948] = true, [12360] = true, [4368] = true, [271621] = true, [262902] = true, [13517] = true, [13518] = true }
M.loadRequests = {}
local function itemID(x)
	if type(x) == "string" then return tonumber(x:match("item:(%d+)")) end
	return x
end
C_Item = {
	-- What using an item casts (M.itemSpells: a Hearthstone's teleport).
	GetItemSpell = function(x) local id = itemID(x) local sp = M.itemSpells and M.itemSpells[id] if sp then return "Spell", sp end return nil end,
	GetItemInfo = function(x)
		local id = itemID(x)
		local d = M.itemInfo[id]
		if not d or not M.cachedItems[id] then return nil end
		return d[1], "|Hitem:" .. id .. "|h", d[2], d[3], d[4], "Type", "Sub", d[5], d[10] or "", 0, d[6], d[7], d[8], d[9]
	end,
	GetItemInfoInstant = function(x)
		-- By name, for the items the client has seen (M.itemNames).
		if type(x) == "string" and not x:find("item:") then
			local named = M.itemNames and M.itemNames[x]
			if named then return named, "Type", "Sub", "", 0, 0, 0 end
			return nil
		end
		local id = itemID(x)
		local d = M.itemInfo[id]
		if not d then return nil end
		return id, "Type", "Sub", d[10] or "", 0, d[7], d[8]
	end,
	GetDetailedItemLevelInfo = function(x)
		local d = M.itemInfo[itemID(x)]
		return d and d[3]
	end,
	RequestLoadItemDataByID = function(id) M.loadRequests[#M.loadRequests + 1] = id end,
	-- The game's stats of an item (its random suffix included), for a link
	-- or "item:ID"; nil while the item is not loaded.
	GetItemStats = function(x)
		local id = itemID(x)
		if not M.cachedItems[id] then return nil end
		local out = {}
		for k, v in pairs(M.itemStats[id] or {}) do out[k] = v end
		local suffix = type(x) == "string" and x:match("|h%[.- (of [^%]]+)%]|h")
		for k, v in pairs(suffix and M.suffixStats[suffix] or {}) do out[k] = (out[k] or 0) + v end
		return out
	end,
	GetStackCount = function(location)
		local bag = location and M.containers[location.bag]
		local e = bag and bag[location.slot]
		return e and e.stackCount or nil
	end,
	-- (An empty place, or none: the client raises an error.)
	GetItemID = function(location)
		local c = type(location) == "table" and M.containers[location.bag]
		if not (c and c[location.slot]) then error("bad argument #1 to '?' (Usage: local itemID = C_Item.GetItemID(itemLocation))", 2) end
		return c[location.slot].itemID
	end,
	GetItemLink = function(location)
		local c = type(location) == "table" and M.containers[location.bag]
		local e = c and c[location.slot]
		return e and M.link(e.itemID, e.bonus, e.suffix) or nil
	end,
	GetItemCount = function(id) if id == 3371 then return 65 end return 0 end,
	GetItemNameByID = function(id) return ({ [118] = "Minor Healing Potion", [2447] = "Peacebloom" })[id] end,
}

-- ------------------------------------------------------------- instances

-- Where the player is: M.instance = { name, kind ("raid", "party"…),
-- instanceID }, nil outside any instance.
function IsInInstance()
	local i = M.instance
	if not i then return false, "none" end
	return true, i[2]
end
function GetInstanceInfo()
	local i = M.instance
	if not i then return "Elwynn Forest", "none", 0, "", 0, 0, false, 0 end
	return i[1], i[2], 9, "40 Player", 40, 0, false, i[3]
end
-- The item on the cursor (M.cursor: its id), picked up to move or destroy.
function GetCursorInfo()
	if M.cursor then return "item", M.cursor end
	return nil
end
function DeleteCursorItem() M.cursor = nil end

-- -------------------------------------------------------------- character

local TALENTS = {
	{ "Discipline", 5, { { "Unbreakable Will", 1, 1, 5, 5 } } },
	{ "Holy", 21, { { "Healing Focus", 1, 1, 2, 2 }, { "Spiritual Healing", 3, 2, 5, 5 } } },
	{ "Shadow", 0, {} },
}
function GetNumTalentTabs() return #TALENTS end
function GetTalentTabInfo(tab) return TALENTS[tab][1], "icon", TALENTS[tab][2] end
function GetNumTalents(tab) return #TALENTS[tab][3] end
function GetTalentInfo(tab, t)
	local x = TALENTS[tab][3][t]
	return x[1], "icon", x[2], x[3], x[4], x[5]
end
function UnitCharacterPoints() return 3 end
function UnitStat(_, k) return 40 + k, 50 + k end
function UnitArmor() return 300, 320 end
function UnitAttackPower() return 50, 4, 0 end
function GetCritChance() return 5.25 end
function GetSpellCritChance() return 7.5 end
function GetSpellBonusDamage() return 30 end
function GetSpellBonusHealing() return 120 end
function UnitHealthMax() return 1500 end
function UnitPowerMax() return 2100 end

-- --------------------------------------------------------------- tooltip

M.tooltipHooks = {}
TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) M.tooltipHooks[#M.tooltipHooks + 1] = fn end }
-- A tooltip, showing `link` when given (GetItem returns name and link).
-- A tooltip: its lines as text («left | right» for a double line) and,
-- beside them, the colours each was given (`colors[k]`: { r, g, b } of the
-- left, and of the right for a double line).
function M.newTooltip(link)
	local t = { lines = {}, colors = {}, link = link }
	function t:GetItem() return self.link and "Item", self.link end
	function t:SetOwner(owner) self.owner = owner end
	function t:GetOwner() return self.owner end
	function t:AddLine(l, r, g, b)
		self.lines[#self.lines + 1] = l
		self.colors[#self.lines] = { left = r and { r, g, b } or nil }
	end
	function t:AddDoubleLine(a, b, lr, lg, lb, rr, rg, rb)
		self.lines[#self.lines + 1] = tostring(a) .. " | " .. tostring(b)
		self.colors[#self.lines] = { left = lr and { lr, lg, lb } or nil, right = rr and { rr, rg, rb } or nil, double = true }
	end
	function t:Show() self.shown = true end
	return t
end
function GetCoinTextureString(c) return tostring(c) .. "c" end

SlashCmdList = {}

-- The client's own words for auction letters and messages (enUS).
AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s"
AUCTION_REMOVED_MAIL_SUBJECT = "Auction cancelled: %s"
ERR_AUCTION_SOLD_S = "A buyer has been found for your auction of %s."
ERR_AUCTION_EXPIRED_S = "Your auction of %s has expired."
-- The game's notices about your auctions, as the client sends them: an
-- event of their own (the kind, the item's name, the auction's id); the
-- chat line is written by the client itself, no CHAT_MSG_SYSTEM with it.
Enum.AuctionHouseNotification = { BidPlaced = 0, AuctionRemoved = 1, AuctionWon = 2, AuctionOutbid = 3, AuctionSold = 4, AuctionExpired = 5 }
function M.auctionNotice(kind, name, auctionID)
	if name == nil then return M.fire("AUCTION_HOUSE_SHOW_NOTIFICATION", Enum.AuctionHouseNotification[kind]) end
	M.fire("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", Enum.AuctionHouseNotification[kind], name, auctionID)
end

-- ------------------------------------------------- the game's own windows
-- Blizzard_AuctionHouseUI, Blizzard_Professions and the bags as the addon's
-- hooks see them: the frame names, fields and methods of the client's own
-- UI source (Gethe/wow-ui-source, branch forever), only what the hooks
-- read, write or call, behaving the way the game's code does (a sell
-- window's default price, a buy page's quantity capped by the supply, the
-- profession window resetting its count to 1). M.installBlizzardFrames()
-- puts them in place of the plain widgets the other tests use.

-- Blizzard's CallbackRegistry: callbacks get their owner first.
local function callbackRegistry(t)
	t.callbacks = {}
	t.RegisterCallback = function(self, event, fn, owner)
		self.callbacks[event] = self.callbacks[event] or {}
		table.insert(self.callbacks[event], { fn = fn, owner = owner })
	end
	t.TriggerEvent = function(self, event, ...)
		for _, c in ipairs(self.callbacks[event] or {}) do c.fn(c.owner, ...) end
	end
	return t
end
M.callbackRegistry = callbackRegistry

ScrollBoxListMixin = { Event = { OnInitializedFrame = "OnInitializedFrame" } }
-- A ScrollBox: frames shown for element data; SetRows initializes them
-- the way a list view does (frames reused, OnInitializedFrame after each).
function M.scrollBox()
	local box = callbackRegistry(M.widget())
	box.rows, box.view = {}, {}
	-- No view until the game lays the list out (box.view = nil).
	function box:GetView() return rawget(self, "view") end
	function box:ForEachFrame(fn)
		if not rawget(self, "view") then error("ScrollBox.lua:595: attempt to index a nil value") end
		-- The game's list view stops at the first true value its function
		-- returns. A row can be without data (`data` nil).
		for i = 1, #self.rows do
			local r = self.rows[i]
			if fn(r.frame, r.data) then return end
		end
	end
	function box:SetRows(list, init)
		for i, data in ipairs(list) do
			local frame = (self.rows[i] and self.rows[i].frame) or M.widget()
			if init then init(frame, data) end
			self.rows[i] = { frame = frame, data = data }
			self:TriggerEvent(ScrollBoxListMixin.Event.OnInitializedFrame, frame, data)
		end
		for i = #self.rows, #list + 1, -1 do self.rows[i] = nil end
	end
	return box
end

-- A recipe row's element data: a tree node whose data has the recipe.
function M.recipeNode(id)
	return { GetData = function() return { recipeInfo = { recipeID = id } } end }
end

M.craftable, M.recasts = {}, 0
function M.installBlizzardFrames()
	ScrollUtil = {
		AddInitializedFrameCallback = function(box, callback, owner)
			box:RegisterCallback(ScrollBoxListMixin.Event.OnInitializedFrame, function(o, frame, data) callback(o, frame, data) end, owner)
		end,
	}
	AuctionHouseFrameMixin = { Event = { CommoditiesQuantitySelectionChanged = "CommoditiesQuantitySelectionChanged", CategorySelected = "CategorySelected" } }
	AuctionHouseFrameDisplayMode = { Buy = "Buy", CommoditiesBuy = "CommoditiesBuy", ItemBuy = "ItemBuy", CommoditiesSell = "CommoditiesSell", ItemSell = "ItemSell", Auctions = "Auctions" }
	C_AuctionHouse.GetItemKeyInfo = function(key) return { itemID = key.itemID, isCommodity = M.commodities[key.itemID] == true } end

	-- The auction house: search bar, buy page, sell windows, Auctions tab.
	local ah = callbackRegistry(M.widget())
	ah.shown = false
	ah.SearchBar = M.widget()
	ah.browsed = {}
	function ah.SearchBar.StartSearch() ah.browsed[#ah.browsed + 1] = ah.searchText end
	function ah:SetSearchText(text) self.searchText = text return true end
	-- As the game: the view it is on already is left as it is; another
	-- one shows its page, and only a page that comes on screen asks for its
	-- item's auctions (`ah.asked`).
	ah.asked = {}
	function ah:SetDisplayMode(mode)
		if self.displayMode == mode then return end
		self.displayMode = mode
		local buy, single = self.CommoditiesBuyFrame, self.ItemBuyFrame
		buy.shown, single.shown = mode == "CommoditiesBuy", mode == "ItemBuy"
		if buy.shown then self.asked[#self.asked + 1] = buy.itemID end
		if single.shown then self.asked[#self.asked + 1] = single.itemKey.itemID end
	end
	function ah:GetDisplayMode() return self.displayMode end

	local buy = M.widget()
	buy.shown = false
	function buy:GetItemID() return self.itemID end
	local display = M.widget()
	display.QuantityInput = { value = 1 }
	function display.QuantityInput:GetQuantity() return self.value end
	function display.QuantityInput:SetQuantity(n) self.value = n end
	display.UnitPrice = M.widget()
	display.UnitPrice.amount = 0
	function display.UnitPrice:GetAmount() return self.amount end
	function display:SetPrice(unit, total) self.UnitPrice.amount, self.total = unit, total end
	-- As the game: capped by what is on sale once the search is in; the
	-- unit price is the average of the cheapest units.
	function display:SetQuantitySelected(qty)
		local results = M.commodityResults[buy.itemID]
		local unit, total = 0, 0
		if results and #results > 0 then
			local supply, left = 0, qty
			for _, r in ipairs(results) do
				supply = supply + r.quantity
				local take = math.min(left, r.quantity)
				total, left = total + take * r.unitPrice, left - take
			end
			qty = math.min(qty, supply)
			unit = qty > 0 and math.floor(total / qty) or 0
		end
		self.QuantityInput.value = qty
		self:SetPrice(unit, total)
	end
	buy.BuyDisplay = display
	ah.CommoditiesBuyFrame = buy
	ah:RegisterCallback(AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged, function(_, qty) display:SetQuantitySelected(qty) end, display)
	-- The page of an item bought one auction at a time: its header, its
	-- list with the row picked.
	local single = M.widget()
	single.shown = false
	single.ItemDisplay, single.ItemList = M.widget(), M.widget()
	function single.ItemList:GetSelectedEntry() return self.picked end
	function single:SetItemKey(key) self.itemKey = key end
	function single:ResetPrice() end
	function single:SetAuction(id) self.auction = id end
	function single:Pick(row)
		self.ItemList.picked = row
		if row then self:SetAuction(row.auctionID) else self:ResetPrice() end
	end
	ah.ItemBuyFrame = single
	-- The game's question before it buys goods that stack: the page's price,
	-- then the server's (a rise of more than 5%: only «Okay»).
	local ask = CreateFrame("Frame")
	ask.shown = false
	ask.OkayButton = M.widget()
	ask.OkayButton.shown = false
	function ask:SetItemID(id, qty, _, total)
		self.itemID, self.quantity, self.total = id, qty, total
		self.OkayButton.shown = false
	end
	ask:RegisterEvent("COMMODITY_PRICE_UPDATED")
	ask.OnEvent = function(self, _, unit, total)
		if not self.shown then return end
		self.OkayButton.shown = unit > self.total / self.quantity * 1.05
		if not self.OkayButton.shown then self.total = total end
	end
	ah.BuyDialog = ask
	-- A browse result picked: a commodity opens its buy page at 1.
	function ah:SelectBrowseResult(result)
		local id = result.itemKey.itemID
		self.selected = id
		if M.commodities[id] then
			buy.itemID = id
			display:SetQuantitySelected(1)
			self:SetDisplayMode("CommoditiesBuy")
		else
			-- (What is drawn a moment later in the game is drawn at once here:
			-- the page counts as shown already.)
			buy.shown, single.shown = false, true
			single:SetItemKey(result.itemKey)
			self:SetDisplayMode("ItemBuy")
		end
	end

	-- The sell windows: an item put in gets the game's default price (its
	-- vendor price times a multiplier, at least a silver; 100c here) and,
	-- for a commodity, its whole stack as the quantity.
	local function sellFrame(commodity)
		local f = M.widget()
		f.shown = false
		f.PriceInput = { amount = 0 }
		function f.PriceInput:GetAmount() return self.amount end
		function f.PriceInput:SetAmount(v) self.amount = v end
		f.Duration = { index = 3 }
		function f.Duration:GetDuration() return self.index end
		-- (As the game: a length chosen is kept in its settings.)
		function f.Duration:SetDuration(i)
			self.index = i
			SetCVar("auctionHouseDurationDropdown", i)
		end
		f.Duration.Dropdown = { generated = 0 }
		function f.Duration.Dropdown:GenerateMenu() self.generated = self.generated + 1 end
		f.qty, f.updates = 1, 0
		f.QuantityInput = { frame = f }
		function f.QuantityInput:SetQuantity(n) self.frame.qty = n end
		function f:GetItem() return self.location end
		function f:GetQuantity() return self.qty end
		-- (Every stack of the bags: the game's own «Max».)
		function f:GetMaxQuantity() return self.location and C_AuctionHouse.GetAvailablePostCount(self.location) or 1 end
		function f:GetDuration() return self.Duration.index end
		function f:GetDepositAmount() return 15 * self.qty end
		function f:UpdatePostState() self.updates = self.updates + 1 end
		-- The game's Post button: it posts what the window shows (inside
		-- whatever pressed it: its own Click is no click of the player's)
		-- and empties the window, unless the client asks first
		-- (M.postAsks: AUCTION_HOUSE_POST_WARNING, the post kept) or will not
		-- have it (M.postAsks = "error": AUCTION_HOUSE_POST_ERROR).
		local b = M.widget()
		f.PostButton, b.tooltip = b, false
		function b:IsEnabled() return not rawget(self, "off") and rawget(f, "location") ~= nil and (f.PriceInput.amount or 0) > 0 end
		function b:Click()
			if not self:IsEnabled() then return end
			local unit = f.PriceInput.amount
			if commodity then C_AuctionHouse.PostCommodity(f.location, f.Duration.index, f.qty, unit)
			else C_AuctionHouse.PostItem(f.location, f.Duration.index, f.qty, nil, unit) end
			if M.postAsks then
				local no = M.postAsks == "error"
				f.pendingPost, M.popup = not no, no and "AUCTION_HOUSE_POST_ERROR" or "AUCTION_HOUSE_POST_WARNING"
				M.fire(M.popup)
			else
				f:SetItem(nil)
			end
		end
		f.scripts = {}
		function f:HookScript(name, fn) self.scripts[name] = fn end
		function f:IsVisible() return self.shown and ah:IsShown() and true or false end
		-- (In or out of view, as the game's display mode puts it.)
		function f:View(on)
			self.shown = on
			local fn = self.scripts[on and "OnShow" or "OnHide"]
			if fn then fn(self) end
		end
		function f:SetItem(location)
			self.location = location
			if location then
				local c = M.containers[location.bag]
				local e = c and c[location.slot]
				self.PriceInput.amount = 100
				self.qty = commodity and e and e.stackCount or 1
				self.shown = true
			end
		end
		return f
	end
	ah.CommoditiesSellFrame, ah.ItemSellFrame = sellFrame(true), sellFrame(false)
	function ah:SetPostItem(location)
		local c = M.containers[location.bag]
		local e = c and c[location.slot]
		if not e then return end
		local frame = M.commodities[e.itemID] and self.CommoditiesSellFrame or self.ItemSellFrame
		local other = frame == self.CommoditiesSellFrame and self.ItemSellFrame or self.CommoditiesSellFrame
		other.shown = false
		frame:SetItem(location)
		self.displayMode = M.commodities[e.itemID] and "CommoditiesSell" or "ItemSell"
	end

	-- The Auctions tab: its list of your auctions, each row with the
	-- auction it shows (rowData).
	local auctions = M.widget()
	auctions.shown, auctions.scripts = false, {}
	function auctions:HookScript(name, fn) self.scripts[name] = fn end
	function auctions:Show()
		self.shown = true
		if self.scripts.OnShow then self.scripts.OnShow(self) end
	end
	auctions.AllAuctionsList = { ScrollBox = M.scrollBox() }
	auctions.CancelAuctionButton = M.widget()
	ah.AuctionsFrame = auctions
	AuctionHouseFrame = ah

	-- The bags: a container frame per bag, a button per slot.
	local frames = {}
	for _, bag in ipairs({ 0, 1 }) do
		local frame = M.widget()
		frame.buttons = {}
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local b = M.widget()
			b.bag, b.slot = bag, slot
			function b:GetBagID() return self.bag end
			function b:GetID() return self.slot end
			frame.buttons[slot] = b
		end
		function frame:EnumerateValidItems() return ipairs(self.buttons) end
		frames[#frames + 1] = frame
	end
	M.bagFrames = frames
	ContainerFrameContainer = { ContainerFrames = frames }
	-- All the bags in one window: there, never in use here. Its close button
	-- closes every bag (CloseAllBags), and the game forgets who opened them.
	M.bagsClosed = 0
	ContainerFrameCombinedBagsMixin = { Close = function() M.bagsClosed = M.bagsClosed + 1 end }
	ContainerFrameCombinedBags = M.widget()
	ContainerFrameCombinedBags:Hide()
	ContainerFrameCombinedBags.onCloseCallback = ContainerFrameCombinedBagsMixin.Close
	function ContainerFrameCombinedBags:EnumerateValidItems() return ipairs({}) end
	ContainerFrameCombinedBags.CloseButton = M.widget()
	ContainerFrameCombinedBags.CloseButton:SetScript("OnClick", function() ContainerFrameCombinedBags.onCloseCallback() end)
	M.bagsGenerated = 0
	function ContainerFrame_GenerateFrame() M.bagsGenerated = M.bagsGenerated + 1 end

	-- The profession window's crafting page: the recipe list, the count box
	-- and the recipe's pane. Checking the recipe again (ValidateControls)
	-- resets the count to one more than the casts left, as the game does.
	C_TradeSkillUI.GetCraftableCount = function(id) return M.craftable[id] or 0 end
	C_TradeSkillUI.GetRemainingRecasts = function() return M.recasts end
	local prof = M.widget()
	prof.shown = false
	local page = M.widget()
	page.RecipeList = { ScrollBox = M.scrollBox() }
	local box = { value = 0 }
	function box:GetValue() return self.value end
	function box:SetValue(v) self.value = v end
	function box:SetMinMaxValues(lo, hi) self.min, self.max = lo, hi end
	-- (A number typed in the box: the box takes it over.)
	function box:SetNumber(n) self:SetValue(n) end
	page.CreateMultipleInputBox = box
	local form = M.widget()
	function form:GetRecipeInfo() return self.recipe end
	page.SchematicForm = form
	function page:SetupMultipleInputBox(count, countMax)
		if count > 0 and countMax > 0 then
			box:SetValue(count)
			box:SetMinMaxValues(1, countMax)
		else
			box:SetValue(0)
		end
	end
	function page:ValidateControls()
		local info = form.recipe
		if not info then return end
		local countMax = C_TradeSkillUI.GetCraftableCount(info.recipeID)
		if countMax > 0 then self:SetupMultipleInputBox(C_TradeSkillUI.GetRemainingRecasts() + 1, countMax) else self:SetupMultipleInputBox(0, 0) end
	end
	function page:SelectRecipe(info)
		form.recipe = info
		self:ValidateControls()
	end
	-- The game asked for a recipe (OPEN_RECIPE_RESPONSE): its window picks it
	-- when its list shows it (M.hiddenRecipes: a search or a filter on).
	M.hiddenRecipes = {}
	page.RecipeList.SearchBox = M.widget()
	function page.RecipeList.SearchBox:SetText(text) self.text = text if text == "" then M.hiddenRecipes = {} end end
	C_TradeSkillUI.OpenRecipe = function(id)
		M.opened = id
		if not M.hiddenRecipes[id] then page:SelectRecipe(C_TradeSkillUI.GetRecipeInfo(id)) end
	end
	prof.CraftingPage = page
	ProfessionsFrame = prof
	-- Blizzard_TrainerUI: the window and the global that sets up each of its
	-- rows; the game's tooltip shows a line with SetTrainerService.
	ClassTrainerFrame = M.widget()
	function ClassTrainerFrame_InitServiceButton() end
	GameTooltip = GameTooltip or M.newTooltip()
	GameTooltip.SetTrainerService = function(self, index) self.trainerIndex = index end
	M.installMerchantFrame()
	-- Blizzard_AuctionHouseUI's tooltip of a listing (Classic family): the
	-- item's own tooltip (the tooltip hooks run), the sellers, shown.
	AuctionHouseUtil = {
		SetAuctionHouseTooltip = function(owner, rowData)
			local tt = GameTooltip
			tt.lines, tt.colors, tt.link = {}, {}, rowData.itemLink or M.link(rowData.itemKey.itemID)
			tt:SetOwner(owner, "ANCHOR_RIGHT")
			for _, hook in ipairs(M.tooltipHooks) do hook(tt, { id = rowData.itemKey.itemID }) end
			if rowData.owners then tt:AddLine("Seller: " .. tostring(rowData.owners[1])) end
			tt:Show()
		end,
	}
	return ah, prof
end

-- Blizzard_UIPanels_Game's merchant window (Mainline/MerchantFrame.lua and
-- .xml, which the client loads for its game type): MerchantItem1..12, each
-- with its ItemButton whose ID is the item's index; ten items a page on
-- the merchant's tab (1), twelve on the buyback tab (2); the page and the
-- tab in MerchantFrame.page and .selectedTab; MerchantFrame_Update lays
-- the page out (the game calls it on opening, paging and changing tab);
-- the game's tooltip of an item, GameTooltip:SetMerchantItem(index).
M.buyback = {}
function M.installMerchantFrame()
	MERCHANT_ITEMS_PER_PAGE, BUYBACK_ITEMS_PER_PAGE = 10, 12
	local f = M.widget()
	f.shown, f.page, f.selectedTab = false, 1, 1
	MerchantFrame = f
	for i = 1, 12 do
		local slot, b = M.widget(), M.widget()
		b.id = 0
		function b:SetID(n) self.id = n end
		function b:GetID() return self.id end
		slot.ItemButton = b
		_G["MerchantItem" .. i] = slot
		_G["MerchantItem" .. i .. "ItemButton"] = b
	end
	function MerchantFrame_Update()
		local per = f.selectedTab == 1 and MERCHANT_ITEMS_PER_PAGE or BUYBACK_ITEMS_PER_PAGE
		local n = f.selectedTab == 1 and GetMerchantNumItems() or #M.buyback
		for i = 1, 12 do
			local index = f.selectedTab == 1 and (f.page - 1) * per + i or i
			local b = _G["MerchantItem" .. i .. "ItemButton"]
			if i <= per and index <= n then
				b:SetID(index)
				b:Show()
			else
				b:Hide()
			end
		end
	end
	GameTooltip = GameTooltip or M.newTooltip()
	-- (The game's MerchantItemButton_OnEnter: the item's button owns the
	-- tooltip, then it shows the item of its id.)
	GameTooltip.SetMerchantItem = function(self, index)
		local id = GetMerchantItemID(index)
		self.lines, self.colors, self.link, self.merchantIndex = {}, {}, id and M.link(id), index
		self.owner = nil
		for i = 1, MERCHANT_ITEMS_PER_PAGE do
			local b = _G["MerchantItem" .. i .. "ItemButton"]
			if b and b:GetID() == index then self.owner = b end
		end
		for _, hook in ipairs(M.tooltipHooks) do hook(self, { id = id }) end
		self:Show()
	end
	return f
end

-- The merchant's window opens (the game's MERCHANT_SHOW: its first page),
-- turns a page, changes tab, closes.
function M.openMerchant()
	MerchantFrame.shown, MerchantFrame.page, MerchantFrame.selectedTab = true, 1, 1
	M.fire("MERCHANT_SHOW")
	MerchantFrame_Update()
end
function M.merchantPage(page)
	MerchantFrame.page = page
	MerchantFrame_Update()
end
function M.merchantTab(tab)
	MerchantFrame.selectedTab = tab
	MerchantFrame_Update()
end
function M.closeMerchant()
	MerchantFrame.shown = false
	M.fire("MERCHANT_CLOSED")
end

-- -------------------------------------------------------------- calendar

-- The game's calendar (C_Calendar, C_DateAndTime), as the client's API
-- documentation describes it: its times count in the server's time, here
-- one hour ahead of UTC; each day of an entry's span lists it; the month
-- offsets count from the month set with SetAbsMonth (the current one until
-- then). The entries are synthetic.
M.serverOffset = 3600
M.calendarOpened, M.calendarSets, M.calendarReads = 0, {}, 0
local function civil(epoch)
	local t = os.date("!*t", epoch)
	return { year = t.year, month = t.month, monthDay = t.day, weekday = t.wday, hour = t.hour, minute = t.min }
end
M.civil = civil
local function cal(y, m, d, h, min) return { year = y, month = m, monthDay = d, hour = h or 0, minute = min or 0 } end
M.cal = cal
M.calendarEvents = {
	{ eventID = 374, calendarType = "HOLIDAY", title = "Fiera di Lunacupa", s = cal(2025, 12, 7, 0, 1), e = cal(2025, 12, 13, 23, 59),
		description = "La Fiera di Lunacupa è arrivata a Mulgore." },
	{ eventID = 141, calendarType = "HOLIDAY", title = "Festa del Velo d'Inverno", s = cal(2025, 12, 16, 6), e = cal(2026, 1, 2, 6),
		description = "Grande Padre Inverno porta doni a Forgiardente e a Orgrimmar." },
	{ eventID = 9001, calendarType = "HOLIDAY", title = "Apertura dell'incursione: Tana di Onyxia", s = cal(2026, 1, 13, 23), e = cal(2026, 1, 13, 23) },
	{ eventID = 9002, calendarType = "HOLIDAY", title = "Chiamata alle armi: Forra dei Cantaguerra", s = cal(2026, 1, 16, 0), e = cal(2026, 1, 20, 6) },
	-- Two hours: no market moves from one day to the next for it.
	{ eventID = 9003, calendarType = "HOLIDAY", title = "Gara di pesca", s = cal(2025, 12, 14, 14), e = cal(2025, 12, 14, 16) },
	-- The player's own: never kept.
	{ eventID = 777, calendarType = "PLAYER", title = "Serata di Liraen", s = cal(2025, 12, 10, 20), e = cal(2025, 12, 10, 23), invitedBy = "Someguildmate" },
	{ eventID = 778, calendarType = "RAID_LOCKOUT", title = "Tana di Onyxia", s = cal(2025, 12, 17, 5), e = cal(2025, 12, 17, 5) },
	{ eventID = 779, calendarType = "GUILD_EVENT", title = "Incursione della gilda", s = cal(2026, 1, 3, 21), e = cal(2026, 1, 3, 23), invitedBy = "Someofficer" },
}
local function ymd(t) return t.year * 10000 + t.month * 100 + t.monthDay end
local function daysIn(month, year)
	local n = ({ 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 })[month]
	if month == 2 and (year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)) then n = 29 end
	return n
end
local function setMonth()
	if not M.calendarMonth then
		local now = civil(M.now + M.serverOffset)
		M.calendarMonth = { month = now.month, year = now.year }
	end
	return M.calendarMonth
end
local function monthAt(offset)
	local base = setMonth()
	local m, y = base.month + offset, base.year
	while m > 12 do m, y = m - 12, y + 1 end
	while m < 1 do m, y = m + 12, y - 1 end
	return m, y
end
local function dayEvents(offset, day)
	local m, y = monthAt(offset)
	local key, out = y * 10000 + m * 100 + day, {}
	for _, e in ipairs(M.calendarEvents) do
		if ymd(e.s) <= key and key <= ymd(e.e) then out[#out + 1] = e end
	end
	return out
end
local function copy(t)
	local c = {}
	for k, v in pairs(t) do c[k] = v end
	return c
end
C_Calendar = {
	OpenCalendar = function() M.calendarOpened = M.calendarOpened + 1 end,
	SetAbsMonth = function(month, year)
		M.calendarSets[#M.calendarSets + 1] = { month, year }
		M.calendarMonth = { month = month, year = year }
	end,
	GetMonthInfo = function(offset)
		local m, y = monthAt(offset or 0)
		return { month = m, year = y, numDays = daysIn(m, y), firstWeekday = 1 }
	end,
	GetNumDayEvents = function(offset, day)
		if M.calendarError then error(M.calendarError) end
		return #dayEvents(offset, day)
	end,
	GetDayEvent = function(offset, day, index)
		M.calendarReads = M.calendarReads + 1
		local e = dayEvents(offset, day)[index]
		if not e then return nil end
		if M.calendarEntryError and e.eventID == M.calendarEntryError then error("entry " .. e.eventID) end
		local m, y = monthAt(offset)
		local here = y * 10000 + m * 100 + day
		local startTime = copy(e.s)
		-- A time the client keeps secret (`calendarSecret`: the entry, and the value).
		if M.calendarSecret and M.calendarSecret[1] == e.eventID then startTime.year = M.calendarSecret[2] end
		return {
			eventID = e.eventID, title = e.title, isCustomTitle = false, startTime = startTime, endTime = copy(e.e),
			calendarType = e.calendarType, sequenceType = (here == ymd(e.s)) and "START" or ((here == ymd(e.e)) and "END" or "ONGOING"),
			eventType = 4, iconTexture = 0, modStatus = "", inviteStatus = 0, invitedBy = e.invitedBy or "", difficulty = 0, inviteType = 0,
			sequenceIndex = 1, numSequenceDays = 1, difficultyName = "", dontDisplayBanner = false, dontDisplayEnd = false, clubID = 0, isLocked = false,
		}
	end,
	GetHolidayInfo = function(offset, day, index)
		local e = dayEvents(offset, day)[index]
		if not e or e.calendarType ~= "HOLIDAY" then return nil end
		return { name = e.title, description = e.description or "", texture = 0, startTime = copy(e.s), endTime = copy(e.e) }
	end,
}
C_DateAndTime = {
	GetCurrentCalendarTime = function() return civil(M.now + M.serverOffset) end,
	GetServerTimeLocal = function() return M.now + M.serverOffset end,
}

-- ------------------------------------------------------------------ chat
-- The chat box as Forever's UI source has it (ChatFrameUtil): a text or a
-- whisper written in it waits for the player's Enter (M.chatOpened, each
-- { text } or { text, whisper target }). The old global, which the client
-- has only with its deprecation fallbacks on, is modelled too. A message
-- sent (SendChatMessage, C_ChatInfo.SendChatMessage) is recorded in
-- M.chatSent: no test expects one.
M.chatOpened, M.chatSent = {}, {}
-- InsertLink (Blizzard_ChatFrameBase, ChatFrameUtilOverrides.lua): the
-- link goes in the chat box being typed and the call says true; with no
-- box open (M.chatActive unset) it says false. M.chatInserted: the links.
M.chatInserted = {}
ChatFrameUtil = {
	OpenChat = function(text) M.chatOpened[#M.chatOpened + 1] = { text = text } end,
	SendTellWithMessage = function(name, text) M.chatOpened[#M.chatOpened + 1] = { text = text, to = name } end,
	InsertLink = function(text)
		if not text or not M.chatActive then return false end
		M.chatInserted[#M.chatInserted + 1] = text
		return true
	end,
}
function ChatFrame_OpenChat(text) M.chatOpened[#M.chatOpened + 1] = { text = text, old = true } end
function SendChatMessage(...) M.chatSent[#M.chatSent + 1] = { ... } end
-- The game locks chat for addons (M.chatLockdown); its channels, three
-- values each (id, name, disabled).
C_ChatInfo = {
	InChatMessagingLockdown = function() return M.chatLockdown == true end,
	SendChatMessage = function(...) M.chatSent[#M.chatSent + 1] = { ... } end,
	-- The hidden addon channel: messages sent (M.addonSent, each { prefix,
	-- text, channel }) and prefixes registered (M.addonPrefixes).
	SendAddonMessage = function(prefix, text, channel) M.addonSent[#M.addonSent + 1] = { prefix = prefix, text = text, channel = channel } return true end,
	RegisterAddonMessagePrefix = function(prefix) M.addonPrefixes[prefix] = true return true end,
}
M.addonSent, M.addonPrefixes = {}, {}
-- The guild and the group (M.guild, M.group = nil | "party" | "raid" |
-- "instance", M.groupSize).
LE_PARTY_CATEGORY_HOME, LE_PARTY_CATEGORY_INSTANCE = 1, 2
function IsInGuild() return M.guild == true end
function IsInRaid() return M.group == "raid" end
function IsInGroup(category)
	if category == LE_PARTY_CATEGORY_INSTANCE then return M.group == "instance" end
	return M.group ~= nil
end
function GetNumGroupMembers() return M.group and (M.groupSize or 2) or 0 end
function Ambiguate(name) return (tostring(name):gsub("%-.*$", "")) end
function GetChannelList() return 1, "General", false, 2, "Trade", false, 4, "LookingForGroup", false end
-- A chat message as the game sends it (CHAT_MSG_CHANNEL's payload; the
-- other chat events take the same first values): `o` = { channel = zone
-- channel id, index, base, guid }.
function M.chat(event, text, sender, o)
	o = o or {}
	M.fire(event, text, sender, "Common", o.index and (o.index .. ". " .. tostring(o.base)) or "", sender, "", o.channel or 0, o.index or 0, o.base or "", 7, 1, o.guid or ("Player-1403-" .. tostring(sender)))
end

-- The spells' texts (M.spellText[id]): "" until the client has it, as
-- C_Spell.GetSpellDescription answers before SPELL_TEXT_UPDATE.
M.spellText = {}
C_Spell = { GetSpellDescription = function(id) return M.spellText[id] or "" end }

-- ----------------------------------------------------------------- trade
-- The trade window (Mainline TradeFrame, which Forever loads): the other
-- player's slots (M.trade.target[i] = { id, n, ench }; slot 7 is the one
-- not traded, carrying the enchantment), the player's, the money.
M.trade = { target = {}, player = {}, targetMoney = 0, playerMoney = 0 }
TRADE_ENCHANT_SLOT = 7
ERR_TRADE_COMPLETE = "Trade complete."
ERR_TRADE_CANCELLED = "Trade cancelled."
local function tradeName(e)
	local d = e and M.itemInfo[e.id]
	return d and d[1] or "Item"
end
-- name, texture, numItems, quality, isUsable, enchantment, itemID
function GetTradeTargetItemInfo(i)
	local e = M.trade.target[i]
	if not e then return nil end
	return tradeName(e), 0, e.n or 1, 1, true, e.ench, e.id
end
function GetTradeTargetItemLink(i)
	local e = M.trade.target[i]
	return e and M.link(e.id) or nil
end
-- name, texture, numItems, quality, enchantment, …
function GetTradePlayerItemInfo(i)
	local e = M.trade.player[i]
	if not e then return nil end
	return tradeName(e), 0, e.n or 1, 1, e.ench
end
function GetTradePlayerItemLink(i)
	local e = M.trade.player[i]
	return e and M.link(e.id) or nil
end
function GetTargetTradeMoney() return M.trade.targetMoney end
function GetPlayerTradeMoney() return M.trade.playerMoney end

-- ------------------------------------------------------- addon loading

-- The errors the addon catches (ns.Safe, ns.SafeLoop, a handler's pcall)
-- are recorded, never raised: in a test they would pass unseen. Each one
-- is written to stderr as it is recorded, and a run that recorded one the
-- test did not say it expects (M.expectErrors: a plain part of the
-- message) fails at its end, whatever its checks said.
M.recorded, M.expected = {}, {}
function M.expectErrors(...)
	for i = 1, select("#", ...) do M.expected[#M.expected + 1] = (select(i, ...)) end
end
local function unexpected()
	local out = {}
	for _, msg in ipairs(M.recorded) do
		local known = false
		for _, part in ipairs(M.expected) do
			if msg:find(part, 1, true) then known = true break end
		end
		if not known then out[#out + 1] = msg end
	end
	return out
end
local function failOnErrors()
	local left = unexpected()
	if #left == 0 then return false end
	for _, msg in ipairs(left) do io.stderr:write("FAIL: an error was recorded and never raised: " .. msg .. "\n") end
	return true
end
-- (At the end of a run that calls os.exit, and of one that just ends.)
local exit = os.exit
os.exit = function(code, ...)
	if (code == nil or code == 0 or code == true) and failOnErrors() then code = 1 end
	return exit(code, ...)
end
M.atClose = newproxy(true)
getmetatable(M.atClose).__gc = function()
	if failOnErrors() then exit(1) end
end

-- Loads the addon files listed in the .toc, in order, like the client.
-- (`skip`: files the game does not load, { ["X.lua"] = true }: those an
-- update added while the game was open.)
function M.loadAddon(dir, skip)
	local ns = {}
	local toc = assert(io.open(dir .. "/AzerothCapital.toc")):read("*a")
	for line in toc:gmatch("[^\r\n]+") do
		if not line:match("^%s*#") and line:match("%.lua%s*$") and not (skip and skip[line:gsub("%s+$", "")]) then
			local path = dir .. "/" .. line:gsub("\\", "/"):gsub("%s+$", "")
			local chunk = assert(loadfile(path))
			chunk("AzerothCapital", ns)
		end
	end
	local record = ns.RecordError
	if record then
		ns.RecordError = function(err, ...)
			M.recorded[#M.recorded + 1] = tostring(err)
			if M.traceErrors then io.stderr:write("recorded error: " .. tostring(err) .. "\n" .. debug.traceback() .. "\n") end
			return record(err, ...)
		end
	end
	return ns
end

-- Writes a table the way the client writes SavedVariables.
function M.serialize(name, value)
	local out = {}
	local function key(k)
		if type(k) == "number" then return "[" .. k .. "]" end
		return "[" .. string.format("%q", k) .. "]"
	end
	local function emit(v, indent)
		local t = type(v)
		if t == "table" then
			out[#out + 1] = "{\n"
			local keys = {}
			for k in pairs(v) do keys[#keys + 1] = k end
			table.sort(keys, function(a, b)
				if type(a) == type(b) then return a < b end
				return type(a) == "number"
			end)
			for _, k in ipairs(keys) do
				out[#out + 1] = indent .. "\t" .. key(k) .. " = "
				emit(v[k], indent .. "\t")
				out[#out + 1] = ",\n"
			end
			out[#out + 1] = indent .. "}"
		elseif t == "string" then
			out[#out + 1] = string.format("%q", v)
		elseif t == "number" or t == "boolean" then
			out[#out + 1] = tostring(v)
		else
			out[#out + 1] = "nil"
		end
	end
	out[#out + 1] = name .. " = "
	emit(value, "")
	out[#out + 1] = "\n"
	return table.concat(out)
end

return M
