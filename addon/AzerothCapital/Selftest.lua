-- Azeroth Capital — /ac selftest: which game functions the addon relies on
-- this client actually has, whether the game loaded every file of the
-- addon, which hooks into the game's own windows attached (or why not), and
-- a few readings that settle open questions (how the client
-- prices your own commodity auctions, which talent system it uses). It
-- also runs quietly at each login, so the app's Settings always show the
-- last session. Saved for the app, on this computer: never part of the
-- shared results.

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
	{ { "Casa d'aste: annullamento", "Auction house: cancelling" }, { "C_AuctionHouse.CancelAuction", "C_AuctionHouse.CanCancelAuction", "C_AuctionHouse.GetCancelCost" } },
	-- The record of your own auctions: the deposit of a post, the letters
	-- and messages that tell how an auction ended, in the client's words.
	{ { "Registro delle tue aste", "Record of your auctions" }, { "C_AuctionHouse.CalculateCommodityDeposit", "C_AuctionHouse.CalculateItemDeposit", "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT", "ERR_AUCTION_SOLD_S", "ERR_AUCTION_EXPIRED_S" } },
	-- The professions held and their recipes, read again at login and as
	-- they change (a profession left, a recipe learned with the window shut).
	{ { "Professioni", "Professions" }, { "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI.CraftRecipe", "GetProfessions", "GetProfessionInfo", "IsPlayerSpell" } },
	{ { "Borse e banca", "Bags and bank" }, { "C_Container.GetContainerNumSlots", "C_Container.GetContainerItemInfo", "C_Container.UseContainerItem" } },
	{ { "Posta", "Mail" }, { "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "TakeInboxMoney", "TakeInboxItem" } },
	{ { "Mercanti", "Merchants" }, { "GetMerchantNumItems", "C_MerchantFrame.GetItemInfo", "BuyMerchantItem" } },
	-- The goods worth reselling at auction, read at the merchant's window
	-- (Resale.lua): without these the labels and the tooltip line are off.
	{ { "Mercante: cosa rivendere all'asta", "Merchant: what to resell at auction" }, { "GetMerchantNumItems", "GetMerchantItemID", "C_MerchantFrame.GetItemInfo" } },
	{ { "Oggetti", "Items" }, { "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant", "C_Item.GetDetailedItemLevelInfo" } },
	-- Vendor flipping: the full scan's listings with their links, the
	-- merchant's price from the client (loaded on demand), the purchase.
	{ { "Sotto il prezzo del mercante", "Under merchant price" }, { "C_AuctionHouse.GetReplicateItemInfo", "C_AuctionHouse.GetReplicateItemLink", "C_Item.GetItemInfo", "C_Item.RequestLoadItemDataByID", "C_AuctionHouse.StartCommoditiesPurchase", "C_AuctionHouse.PlaceBid" } },
	{ { "Equipaggiamento", "Gear" }, { "GetInventoryItemLink" } },
	{ { "Statistiche", "Stats" }, { "UnitStat", "UnitArmor" } },
	-- The game's own calendar (holidays, the Darkmoon Faire, other world
	-- events), read quietly for the app's calendar (Calendar.lua).
	{ { "Calendario del gioco", "Game calendar" }, { "C_Calendar.OpenCalendar", "C_Calendar.SetAbsMonth", "C_Calendar.GetMonthInfo", "C_Calendar.GetNumDayEvents", "C_Calendar.GetDayEvent", "C_DateAndTime.GetCurrentCalendarTime" } },
	-- The raid night (Raid.lua): the raid instance the player is in, and
	-- the consumables in the bags.
	{ { "Serata di raid", "Raid night" }, { "IsInInstance", "GetInstanceInfo", "C_Container.GetContainerItemInfo", "C_Item.GetItemInfoInstant" } },
}

-- One value each file of the addon defines: a file listed in the .toc that
-- the game did not load (it reads the .toc only when it starts, so a file
-- added by an update needs a restart, not just /reload) leaves its value nil.
local MODULES = {
	{ "Theme.lua", "Theme" }, { "Sets.lua", "Sets" }, { "Never.lua", "Never" }, { "NotNow.lua", "NotNow" }, { "Pack.lua", "Pack" }, { "History.lua", "History" }, { "Gather.lua", "Gather" }, { "Learn.lua", "Learn" },
	{ "Share.lua", "Share" }, { "Export.lua", "Export" }, { "Hud.lua", "Hud" }, { "Meter.lua", "Meter" }, { "Moments.lua", "Moments" }, { "Goal.lua", "Goal" }, { "Want.lua", "Want" },
	{ "Trail.lua", "Trail" }, { "Answers.lua", "Answers" }, { "Traces.lua", "Traces" }, { "Checkup.lua", "Checkup" }, { "Perf.lua", "Perf" }, { "PerfMark.lua", "PerfMark" }, { "Locale.lua", "AddCatalogue" }, { "News.lua", "Notify" }, { "Capture.lua", "BagIDs" }, { "Character.lua", "CaptureGear" }, { "Merchant.lua", "CaptureMerchant" },
	{ "Market.lua", "GetPrice" }, { "Items.lua", "Items" }, { "Routes.lua", "Mark" }, { "Places.lua", "Places" }, { "AuctionQueue.lua", "Queue" }, { "Auctions.lua", "Auctions" },
	{ "Windows.lua", "Windows" }, { "Leveling.lua", "Leveling" }, { "Trainer.lua", "Trainer" }, { "SkillData.lua", "SkillData" }, { "RankGuide.lua", "RankGuide" }, { "Planner.lua", "Planner" }, { "MapArt.lua", "MapArt" }, { "MapPins.lua", "MapPins" }, { "Auctionator.lua", "Auctionator" }, { "Coexist.lua", "Coexist" }, { "Scan.lua", "Scan" }, { "Vendor.lua", "Vendor" }, { "HotfixData.lua", "HotfixData" }, { "Proof.lua", "Proof" }, { "Spots.lua", "Spots" }, { "Guard.lua", "Guard" }, { "Anomaly.lua", "Anomaly" }, { "Why.lua", "Why" }, { "Caution.lua", "Caution" }, { "Crafting.lua", "CraftQueue" }, { "RecipeItems.lua", "RecipeItems" },
	{ "Errands.lua", "Errands" }, { "Session.lua", "Session" }, { "Follow.lua", "Follow" }, { "Updates.lua", "Updates" }, { "Clean.lua", "Clean" }, { "Native.lua", "Native" }, { "NativeAuction.lua", "NativeAuction" }, { "Basket.lua", "Basket" }, { "PostKey.lua", "PostKey" }, { "Cancel.lua", "Cancel" }, { "Rivals.lua", "Rivals" }, { "Alts.lua", "Alts" }, { "NativeCraft.lua", "NativeCraft" }, { "Disenchant.lua", "Disenchant" }, { "Resale.lua", "Resale" }, { "Facts.lua", "Facts" }, { "CrateFavor.lua", "CrateFavor" }, { "FavorData.lua", "FavorData" }, { "Favor.lua", "Favor" }, { "Browse.lua", "Browse" }, { "FavorUI.lua", "FavorUI" }, { "QuestData.lua", "QuestData" }, { "Levels.lua", "Levels" }, { "Quests.lua", "QuestGoods" }, { "Recipes.lua", "AllRecipes" }, { "QuestsUI.lua", "QuestsUI" }, { "RecipesUI.lua", "RecipesUI" }, { "Earnings.lua", "Earnings" }, { "EarningsUI.lua", "EarningsUI" }, { "World.lua", "World" }, { "Sessions.lua", "Farming" }, { "Services.lua", "Services" }, { "Artisans.lua", "Artisans" }, { "Network.lua", "Network" }, { "Orders.lua", "Orders" }, { "Calendar.lua", "Calendar" }, { "Raid.lua", "Raid" }, { "Home.lua", "Home" }, { "Terminal.lua", "Terminal" }, { "Recap.lua", "Recap" }, { "VendorUI.lua", "VendorUI" }, { "OrdersUI.lua", "OrdersUI" }, { "ArtisansUI.lua", "ArtisansUI" }, { "Results.lua", "Results" }, { "Welcome.lua", "Welcome" }, { "Minimap.lua", "MinimapButton" }, { "Options.lua", "Options" }, { "Commands.lua", "Command" },
}

function ns.MissingFiles()
	local missing = {}
	for _, m in ipairs(MODULES) do
		if ns[m[2]] == nil then missing[#missing + 1] = m[1] end
	end
	return missing
end

-- Files the game did not load are said in the chat, with what to do.
local function sayMissing(missing)
	ns.Print(string.format(ns.T("aggiornato, ma il gioco non ha caricato i file nuovi (%s): chiudi e riapri il gioco (ricaricare l'interfaccia non basta).",
		"updated, but the game did not load the new files (%s): quit and restart the game (reloading the interface is not enough)."), table.concat(missing, ", ")))
end

-- Whether a part of the addon waits for the game's restart (updated with
-- the game open: its file is new); the chat says so to who asks for it.
function ns.Waits(part)
	if ns[part] ~= nil then return false end
	sayMissing(ns.MissingFiles())
	return true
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
-- `pause`, when given, is called between its parts: the run at login is
-- spread over frames (ns.Later).
function ns.Selftest(quiet, pause)
	local function wait() if pause then pause() end end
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
	wait()
	-- Each hook into the game's own windows: attached, waiting for its
	-- window to load, or off on this client (and why).
	for _, r in ipairs(ns.Native and ns.Native.Results() or {}) do
		results[#results + 1] = r
		if r.ok then passed = passed + 1 else failed[#failed + 1] = r.n end
	end
	-- The world catalogue (World.lua): installed, loaded with its date, or
	-- why not.
	if ns.World then
		local r = ns.World.SelftestRow()
		results[#results + 1] = r
		if r.ok then passed = passed + 1 else failed[#failed + 1] = r.n end
	end
	-- The farming sessions (Sessions.lua): recording, paused under the
	-- game's restrictions, or off and why.
	if ns.Farming then
		local r = ns.Farming.SelftestRow()
		results[#results + 1] = r
		if r.ok then passed = passed + 1 else failed[#failed + 1] = r.n end
	end
	-- The enchanting requests (Services.lua): reading the chat (its events,
	-- the chat box, the game's lockdown now) and the trade window.
	if ns.Services then
		for _, r in ipairs(ns.Services.SelftestRows()) do
			results[#results + 1] = r
			if r.ok then passed = passed + 1 else failed[#failed + 1] = r.n end
		end
	end
	-- The crafter book (Artisans.lua) and its network (Network.lua): on
	-- and what they heard, or off.
	if ns.Artisans then
		for _, r in ipairs({ ns.Artisans.SelftestRow(), ns.Network and ns.Network.SelftestRow() }) do
			results[#results + 1] = r
			passed = passed + 1
		end
	end
	wait()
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
		-- Its Shopping tab, searched for us at the auction house.
		local shop = ns.db.auctionatorShop
		notes[#notes + 1] = string.format("auctionator shopping tab: %s, last %s",
			(type(v1) == "table" and type(v1.MultiSearchAdvanced) == "function") and "offered" or "not offered by this version",
			shop and string.format("%dm ago (%s searched, %s skipped%s)", math.floor((ns.Now() - (tonumber(shop.at) or 0)) / 60), tostring(shop.searched), tostring(shop.skipped),
				shop.err and (", " .. tostring(shop.err)) or "") or "never")
	end
	-- The well-known addons beside this one, and what was adapted.
	if ns.Coexist then notes[#notes + 1] = ns.Coexist.Status() end
	-- The fields of the game's windows an addon wrote last (Clean.lua).
	if ns.Clean then notes[#notes + 1] = ns.Clean.Status() end
	notes[#notes + 1] = "purchases from any window: " .. ((ns.Queue and ns.Queue.tracking) and "tracked" or "not tracked")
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
	wait()
	-- Which game windows this client has for the errands' panels to follow,
	-- and how it tells that a visit is over.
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
	wait()
	-- The game's calendar: what it listed for the app, or why not.
	if ns.Calendar then notes[#notes + 1] = ns.Calendar.Status() end
	-- The world catalogue and its credit (CC BY 4.0).
	if ns.World then
		notes[#notes + 1] = ns.World.Status()
		notes[#notes + 1] = "World data: Efficient Games (CC BY 4.0), selected and merged across game builds"
	end
	if ns.Farming then notes[#notes + 1] = ns.Farming.Status() end
	if ns.Services then
		notes[#notes + 1] = ns.Services.Status()
		notes[#notes + 1] = ns.Services.PathStatus()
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

	-- One line in chat; the report in its own window, to read and copy.
	-- Only this version's errors count: an older version's are its own.
	local errors = #(ns.CurrentErrors())
	ns.Print(string.format(ns.T("autodiagnosi: %d su %d a posto%s.", "self-test: %d of %d fine%s."), passed, #results,
		errors > 0 and string.format(ns.T(" · %d errori registrati", " · %d errors recorded"), errors) or "") .. " " .. ns.T("Problemi? /ac feedback", "Problems? /ac feedback"))
	if not pcall(ns.SelftestWindow) then
		for _, line in ipairs(ns.SelftestReport()) do print("  " .. line) end
	end
	return passed, #results
end

-- ------------------------------------------------------------ the window

-- Text for the window: what the client and the addon wrote, with the
-- game's escape sequences neutralised, whole (not cut as in chat).
local function plain(v)
	return (tostring(v or ""):gsub("|", "||"):gsub("%c", " "))
end

local function when(at)
	at = tonumber(at)
	if not at or type(date) ~= "function" then return nil end
	local ok, text = pcall(date, "%d/%m %H:%M", at)
	return ok and text or nil
end

-- The errors recorded by this version of the addon, in the order they
-- were first seen, and how many were recorded by older versions (their
-- causes may be fixed already: they stay until «Svuota gli errori»).
function ns.CurrentErrors()
	local current, older = {}, 0
	for _, e in ipairs(ns.db and type(ns.db.errors) == "table" and ns.db.errors or {}) do
		if type(e) == "table" then
			if e.v == ns.version then current[#current + 1] = e else older = older + 1 end
		end
	end
	return current, older
end

-- The last report and the errors recorded, newest first, as lines.
function ns.SelftestReport()
	local st, out = ns.db and ns.db.selftest, {}
	if type(st) ~= "table" then
		return { ns.T("Nessun rapporto ancora: scrivi /ac selftest.", "No report yet: type /ac selftest.") }
	end
	out[#out + 1] = string.format(ns.T("Autodiagnosi: %d su %d a posto · addon %s%s", "Self-test: %d of %d fine · addon %s%s"),
		tonumber(st.ok) or 0, tonumber(st.total) or 0, plain(st.v), when(st.at) and (" · " .. when(st.at)) or "")
	out[#out + 1] = ""
	for _, r in ipairs(st.r or {}) do
		out[#out + 1] = string.format("%s  %s%s", r.ok and "OK" or "NO", plain(r.n), r.x and (" — " .. plain(r.x)) or "")
	end
	out[#out + 1] = ""
	-- The notes stay as they are (technical, in English): they are for
	-- whoever reads a bug report.
	out[#out + 1] = ns.T("Note tecniche (in inglese, per una segnalazione)", "Technical notes (for a bug report)")
	for _, n in ipairs(st.notes or {}) do out[#out + 1] = "  · " .. plain(n) end
	out[#out + 1] = ""
	local errors, older = ns.CurrentErrors()
	if #errors == 0 then
		out[#out + 1] = ns.T("Errori registrati: nessuno.", "Errors recorded: none.")
	else
		out[#out + 1] = string.format(ns.T("Errori registrati: %d", "Errors recorded: %d"), #errors)
		local total, places = ns.ErrorCounts()
		if total > 0 then
			local parts = {}
			for i = 1, math.min(8, #places) do parts[#parts + 1] = string.format("%s ×%d", places[i][1], places[i][2]) end
			out[#out + 1] = "  " .. string.format(ns.T("In tutto %d, per punto: %s", "%d in all, by place: %s"), total, table.concat(parts, ", "))
		end
		for i = #errors, 1, -1 do
			local e = errors[i]
			local head = {}
			if when(e.at) then head[#head + 1] = when(e.at) end
			if e.v then head[#head + 1] = "addon " .. plain(e.v) end
			head[#head + 1] = string.format(ns.T("%d volte", "%d times"), tonumber(e.n) or 1)
			out[#out + 1] = "  " .. table.concat(head, " · ")
			out[#out + 1] = "    " .. plain(e.m)
		end
	end
	-- An older version's errors: one line, not listed (what caused them may
	-- be fixed); «Svuota gli errori» clears them with the rest.
	if older > 0 then
		out[#out + 1] = older == 1 and ns.T("1 errore di una versione precedente (non elencato; «Svuota gli errori» lo cancella).", "1 error from an earlier version (not listed; «Clear the errors» removes it).")
			or string.format(ns.T("%d errori di versioni precedenti (non elencati; «Svuota gli errori» li cancella).", "%d errors from earlier versions (not listed; «Clear the errors» removes them)."), older)
	end
	-- Where to send it.
	out[#out + 1] = ""
	out[#out + 1] = ns.T("Problemi? /ac feedback · Discord: ", "Problems? /ac feedback · Discord: ") .. ns.DISCORD_URL
	return out
end

local win

local function buildWindow()
	local Th = ns.Theme
	local f = Th.Window("AzerothCapitalSelftestWindow", 700, 460, "DIALOG", "")
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
	-- The report in a box that scrolls, selectable to copy; what is typed
	-- into it puts the report back.
	local well = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
	well:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -36)
	well:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 48)
	Th.Surface(well, "well")
	local scroll = CreateFrame("ScrollFrame", "AzerothCapitalSelftestScroll", f, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -42)
	scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -36, 54)
	-- (The lines over their ground, whatever order the client draws them in.)
	local level = well.GetFrameLevel and tonumber((well:GetFrameLevel()))
	if level and scroll.SetFrameLevel then scroll:SetFrameLevel(level + 2) end
	local edit = CreateFrame("EditBox", nil, scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetMaxLetters(0)
	edit:EnableMouse(true)
	edit:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
	edit:SetWidth(640)
	edit:SetScript("OnEscapePressed", function() f:Hide() end)
	edit:SetScript("OnTextChanged", function(self, user)
		if user and self:GetText() ~= f.text then self:SetText(f.text or "") end
	end)
	scroll:SetScrollChild(edit)
	f.scroll, f.edit = scroll, edit
	local function button(width, x, text, run)
		local b = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"))
		b:SetSize(width, 24)
		b:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, 14)
		b:SetText(text)
		b:SetScript("OnClick", function() ns.Safe(run) end)
		return b
	end
	f.pick = button(150, 14, ns.T("Seleziona tutto", "Select all"), function()
		edit:SetFocus()
		edit:HighlightText()
	end)
	f.again = button(140, 168, ns.T("Rifai il controllo", "Check again"), function() f.run() end)
	f.clear = button(140, 312, ns.T("Svuota gli errori", "Clear the errors"), function()
		ns.db.errors, ns.db.errorCount = {}, nil
		ns.SelftestWindow()
	end)
	-- The full check (Checkup.lua), from the self-test's report.
	f.full = button(150, 456, ns.T("Controllo completo", "Full check"), function() if not ns.Waits("Checkup") then ns.Checkup.Start() end end)
	f.hint = Th.Text(f, "muted")
	f.hint:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 20)
	f.hint:SetText(IsMacClient and IsMacClient() and ns.T("Cmd+C copia", "Cmd+C copies") or ns.T("Ctrl+C copia", "Ctrl+C copies"))
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalSelftestWindow") end
	f:Hide()
	return f
end

-- A report in the window, from the top: `again` runs its check anew. The
-- self-test's own has the errors to clear and the full check beside.
function ns.ReportWindow(title, lines, again)
	win = win or buildWindow()
	win.title:SetText(title)
	win.run = again
	win.text = table.concat(lines, "\n")
	win.edit:SetText(win.text)
	win.edit:SetCursorPosition(0)
	win.scroll:SetVerticalScroll(0)
	win.clear:Hide()
	win.full:Hide()
	win:Show()
	return win
end

-- Shows the last report. /ac selftest opens it.
function ns.SelftestWindow()
	ns.ReportWindow(ns.T("Azeroth Capital · autodiagnosi", "Azeroth Capital · self-test"), ns.SelftestReport(), function()
		ns.Selftest(true)
		ns.SelftestWindow()
	end)
	win.clear:Show()
	win.full:Show()
	if ns.db.errors and #ns.db.errors > 0 then win.clear:Enable() else win.clear:Disable() end
	return win
end

-- At each login, quietly: the app always has the last session's report.
-- Files the game did not load are said once.
ns.On("PLAYER_LOGIN", function()
	local run = function(pause)
		local missing = ns.MissingFiles()
		if #missing > 0 then sayMissing(missing) end
		-- (spread over frames, an error ends the job and is recorded)
		if pause then ns.Selftest(true, pause) else ns.Safe(ns.Selftest, true) end
	end
	-- Eight seconds in, a part a frame at most (ns.Later, Perf.lua).
	if C_Timer and C_Timer.After and ns.Later then
		C_Timer.After(8, function() ns.Later("selftest", run) end)
	elseif C_Timer and C_Timer.After then
		C_Timer.After(8, run)
	else
		run()
	end
end)
