-- Azeroth Capital — /ac selftest: which game functions the addon relies on
-- this client actually has, whether the game loaded every file of the
-- addon, which hooks into the game's own windows attached (or why not), and
-- a few readings that settle open questions (how the client
-- prices your own commodity auctions, which talent system it uses). It
-- also runs quietly at each login, so the app's Settings always show the
-- last session. Saved for the app; nothing leaves your computer.

local _, ns = ...

local function has(path)
	local t = _G
	for part in path:gmatch("[^%.]+") do
		if type(t) ~= "table" then return false end
		t = t[part]
	end
	return t ~= nil
end

-- What each feature needs.
local CHECKS = {
	{ { "Casa d'aste: le tue aste", "Auction house: your auctions" }, { "C_AuctionHouse.QueryOwnedAuctions", "C_AuctionHouse.GetOwnedAuctions" } },
	{ { "Casa d'aste: ricerca", "Auction house: search" }, { "C_AuctionHouse.SendSearchQuery", "C_AuctionHouse.GetCommoditySearchResultInfo", "C_AuctionHouse.GetItemSearchResultInfo" } },
	{ { "Casa d'aste: acquisto", "Auction house: buying" }, { "C_AuctionHouse.StartCommoditiesPurchase", "C_AuctionHouse.ConfirmCommoditiesPurchase", "C_AuctionHouse.PlaceBid" } },
	{ { "Casa d'aste: vendita", "Auction house: posting" }, { "C_AuctionHouse.PostCommodity", "C_AuctionHouse.PostItem" } },
	{ { "Casa d'aste: annullamento", "Auction house: cancelling" }, { "C_AuctionHouse.CancelAuction" } },
	-- The record of your own auctions: the deposit of a post, the letters
	-- and messages that tell how an auction ended, in the client's words.
	{ { "Registro delle tue aste", "Record of your auctions" }, { "C_AuctionHouse.CalculateCommodityDeposit", "C_AuctionHouse.CalculateItemDeposit", "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT", "ERR_AUCTION_SOLD_S", "ERR_AUCTION_EXPIRED_S" } },
	-- The professions held and their recipes, read again at login and as
	-- they change (a profession left, a recipe learned with the window shut).
	{ { "Professioni", "Professions" }, { "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI.CraftRecipe", "GetProfessions", "GetProfessionInfo", "IsPlayerSpell" } },
	{ { "Borse e banca", "Bags and bank" }, { "C_Container.GetContainerNumSlots", "C_Container.GetContainerItemInfo", "C_Container.UseContainerItem" } },
	{ { "Posta", "Mail" }, { "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "TakeInboxMoney", "TakeInboxItem" } },
	{ { "Mercanti", "Merchants" }, { "GetMerchantNumItems", "C_MerchantFrame.GetItemInfo", "BuyMerchantItem" } },
	{ { "Oggetti", "Items" }, { "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant", "C_Item.GetDetailedItemLevelInfo" } },
	{ { "Equipaggiamento", "Gear" }, { "GetInventoryItemLink" } },
	{ { "Statistiche", "Stats" }, { "UnitStat", "UnitArmor" } },
}

-- One value each file of the addon defines: a file listed in the .toc that
-- the game did not load (it reads the .toc only when it starts, so a file
-- added by an update needs a restart, not just /reload) leaves its value nil.
local MODULES = {
	{ "Capture.lua", "BagIDs" }, { "Character.lua", "CaptureGear" }, { "Merchant.lua", "CaptureMerchant" },
	{ "Market.lua", "GetPrice" }, { "Items.lua", "Items" }, { "Routes.lua", "Mark" }, { "Places.lua", "Places" }, { "AuctionQueue.lua", "Queue" }, { "Auctions.lua", "Auctions" },
	{ "Windows.lua", "Windows" }, { "Leveling.lua", "Leveling" }, { "Trainer.lua", "Trainer" }, { "SkillData.lua", "SkillData" }, { "RankGuide.lua", "RankGuide" }, { "Planner.lua", "Planner" }, { "MapArt.lua", "MapArt" }, { "MapPins.lua", "MapPins" }, { "AuctionUI.lua", "AuctionUI" }, { "Auctionator.lua", "Auctionator" }, { "Scan.lua", "Scan" }, { "Guard.lua", "Guard" }, { "Crafting.lua", "CraftQueue" }, { "RecipeItems.lua", "RecipeItems" },
	{ "Errands.lua", "Errands" }, { "Session.lua", "Session" }, { "Native.lua", "Native" }, { "NativeAuction.lua", "NativeAuction" }, { "NativeCraft.lua", "NativeCraft" }, { "Terminal.lua", "Terminal" }, { "Minimap.lua", "MinimapButton" }, { "Options.lua", "Options" }, { "Commands.lua", "Command" },
}

function ns.MissingFiles()
	local missing = {}
	for _, m in ipairs(MODULES) do
		if ns[m[2]] == nil then missing[#missing + 1] = m[1] end
	end
	return missing
end

local function talentSystem()
	if GetNumTalentTabs and (GetNumTalentTabs() or 0) > 0 then return "classic" end
	if C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID() then return "traits" end
	return nil
end

-- Your first commodity auction as the client reports it, beside the
-- cheapest of your units in the last search: tells whether buyoutAmount is
-- per unit or for the whole stack.
local function ownedAuctionReading()
	if not (C_AuctionHouse and C_AuctionHouse.GetOwnedAuctions) then return nil end
	for _, a in ipairs(C_AuctionHouse.GetOwnedAuctions() or {}) do
		if a.itemKey and (a.quantity or 1) > 1 and a.buyoutAmount then
			return string.format("owned #%s: quantity %d, buyoutAmount %s", tostring(a.itemKey.itemID), a.quantity, tostring(a.buyoutAmount))
		end
	end
	return nil
end

-- `quiet`: saved for the app, nothing printed (the run at login).
function ns.Selftest(quiet)
	local results, passed, failed = {}, 0, {}
	local missingFiles = ns.MissingFiles()
	local filesLabel = ns.T("File dell'addon", "Addon files")
	results[#results + 1] = { n = filesLabel, ok = #missingFiles == 0, x = #missingFiles > 0
		and (table.concat(missingFiles, ", ") .. ns.T(" non caricati: chiudi e riapri il gioco", " not loaded: quit and restart the game")) or nil }
	if #missingFiles == 0 then passed = passed + 1 else failed[#failed + 1] = filesLabel end
	for _, check in ipairs(CHECKS) do
		local missing = {}
		for _, fn in ipairs(check[2]) do
			if not has(fn) then missing[#missing + 1] = fn end
		end
		local ok = #missing == 0
		local label = ns.T(check[1][1], check[1][2])
		results[#results + 1] = { n = label, ok = ok, x = (#missing > 0) and table.concat(missing, ", ") or nil }
		if ok then passed = passed + 1 else failed[#failed + 1] = label end
	end
	-- Each hook into the game's own windows: attached, waiting for its
	-- window to load, or off on this client (and why).
	for _, r in ipairs(ns.Native and ns.Native.Results() or {}) do
		results[#results + 1] = r
		if r.ok then passed = passed + 1 else failed[#failed + 1] = r.n end
	end
	local talents = talentSystem()
	results[#results + 1] = { n = ns.T("Talenti", "Talents"), ok = talents ~= nil, x = talents }
	if talents then passed = passed + 1 else failed[#failed + 1] = ns.T("Talenti", "Talents") end

	local notes = {}
	local reading = ownedAuctionReading()
	if reading then notes[#notes + 1] = reading end
	local shape = ns.TalentShape and ns.TalentShape()
	if shape then notes[#notes + 1] = shape end
	if ns.Auctionator and ns.Auctionator.Present() then
		local r = ns.db.auctionator
		local v1 = Auctionator and Auctionator.API and Auctionator.API.v1
		notes[#notes + 1] = "auctionator prices: " .. ((type(v1) == "table" and type(v1.GetAuctionPriceByItemID) == "function") and "readable" or "not offered by this version")
		notes[#notes + 1] = string.format("auctionator: api %s, lists %s (%s shopping, %s bargains)%s",
			ns.Auctionator.API() and "v1" or "missing", r and string.format("%dm ago", math.floor((ns.Now() - (tonumber(r.at) or 0)) / 60)) or "never", r and tostring(r.shop) or "-",
			r and tostring(r.deals) or "-", r and r.err and (", error " .. r.err) or "")
	end
	notes[#notes + 1] = "purchases from any window: " .. ((ns.Queue and ns.Queue.tracking) and "tracked" or "only this panel's")
	-- The way to places, and an item's page at the auction house.
	if ns.Places then
		local noted = 0
		for _ in pairs(ns.db.places or {}) do noted = noted + 1 end
		notes[#notes + 1] = string.format("places: %d noted; TomTom %s; map pin %s", noted, (TomTom and TomTom.AddWaypoint) and "present" or "absent",
			(C_Map and C_Map.SetUserWaypoint) and "present" or "missing")
	end
	if ns.Items then
		local ah = AuctionHouseFrame
		notes[#notes + 1] = "auction item page: " .. ((type(ah) == "table" and type(ah.SelectBrowseResult) == "function") and "page" or (type(ah) == "table" and "search bar" or "auction house not loaded yet"))
	end
	if ns.Guard then
		local beside = ns.Guard.Status()
		notes[#notes + 1] = "seller's guard: " .. (ns.Guard.Enabled() and "on" or "off") .. ", " .. (beside ~= "" and ("beside " .. beside) or "no sell window met yet (open the auction house)")
	end
	-- Which game windows this client has for the panels to follow, and how
	-- it tells that a visit is over.
	if ns.Windows then
		local names = {}
		for station, hosts in pairs(ns.Windows.HOSTS) do
			local found
			for _, name in ipairs(hosts) do if type(_G[name]) == "table" then found = name break end end
			names[#names + 1] = station .. " " .. (found or "?")
		end
		table.sort(names)
		if ns.Planner then notes[#notes + 1] = "path to 300 in game: " .. ns.Planner.Status() end
		if ns.MapArt then notes[#notes + 1] = ns.MapArt.Status() .. "; world map pins " .. ((ns.MapPins and ns.MapPins.shown) and (ns.MapPins.shown .. " shown last") or "not drawn yet") end
		if ns.Trainer then
			notes[#notes + 1] = "trainer windows read: " .. ns.Trainer.Status() .. "; API " .. ((GetNumTrainerServices and GetTrainerServiceSkillReq) and "present" or "missing") .. (GetTrainerServiceItemLink and ", item links" or ", no item links")
		end
		notes[#notes + 1] = "game windows: " .. table.concat(names, ", ") .. "; visit state " .. ((C_PlayerInteractionManager and C_PlayerInteractionManager.IsInteractingWithNpcOfType) and "readable" or "not readable")
		for _, line in ipairs(ns.Windows.Status()) do notes[#notes + 1] = "panel " .. line end
	end
	-- The errands that ran by themselves (mail, bank, merchant): whether
	-- they worked on this client the first time, and since.
	for _, line in ipairs(ns.Errands and ns.Errands.Status and ns.Errands.Status() or {}) do notes[#notes + 1] = line end
	if GetBuildInfo then
		local version, build, _, interface = GetBuildInfo()
		notes[#notes + 1] = string.format("client %s (%s), interface %s", tostring(version), tostring(build), tostring(interface))
	end
	notes[#notes + 1] = "locale " .. tostring(GetLocale and GetLocale())

	ns.db.selftest = { at = ns.Now(), v = ns.version, b = ns.build, ok = passed, total = #results, r = results, notes = notes }
	if quiet then return passed, #results end

	ns.Print(string.format(ns.T("autodiagnosi: %d su %d a posto.", "self-test: %d of %d fine."), passed, #results))
	for _, r in ipairs(results) do
		print(string.format("  %s %s%s", r.ok and "|cff60ff60✓|r" or "|cffff6060✗|r", r.n, r.x and (" — " .. r.x) or ""))
	end
	for _, n in ipairs(notes) do print("  · " .. ns.Plain(n)) end
	local errors = ns.db.errors and #ns.db.errors or 0
	if errors > 0 then
		print("  " .. string.format(ns.T("%d errori registrati: l'app li mostra in Impostazioni dopo la prossima sincronizzazione.", "%d errors recorded: the app shows them in Settings after the next sync."), errors))
	end
	print("  " .. ns.T("Il rapporto arriva all'app alla prossima sincronizzazione o logout.", "The report reaches the app at the next sync or logout."))
	return passed, #results
end

-- At each login, quietly: the app always has the last session's report.
-- Files the game did not load are said once in chat, with what to do.
ns.On("PLAYER_LOGIN", function()
	local run = function()
		ns.Safe(ns.Selftest, true)
		local missing = ns.MissingFiles()
		if #missing > 0 then
			ns.Print(ns.T("aggiornato, ma il gioco non ha caricato i file nuovi (" .. table.concat(missing, ", ") .. "): chiudi e riapri il gioco (ricaricare l'interfaccia non basta).",
				"updated, but the game did not load the new files (" .. table.concat(missing, ", ") .. "): quit and restart the game (reloading the interface is not enough)."))
		end
	end
	if C_Timer and C_Timer.After then C_Timer.After(8, run) else run() end
end)
