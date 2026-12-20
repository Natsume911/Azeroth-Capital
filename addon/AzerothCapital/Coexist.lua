-- Azeroth Capital — living with other addons. Every hook the addon puts on
-- the game's windows and functions adds to them and never replaces them
-- (hooksecurefunc, HookScript, TooltipDataProcessor's post calls; scripts
-- set only on its own frames: docs/ADDON.md lists each), so another
-- addon's hook on the same window keeps working. At login, put off to the
-- next frames, it notes which well-known addons run beside it, keeps the
-- list for the self-test and the app's diagnostics, and adapts where it
-- has a setting for it:
--   * Auctionator: at the auction house its Shopping tab searches what
--     the addon says to buy (Auctionator.lua A.Shop), its buy lists get
--     the app's lists, the price check stands beside its sale box;
--     with Auctionator's own autoscan on, the full scan at the auction
--     house is left to it (the server allows one every 15 minutes) and its
--     scan is read for free.
-- The others are noted with what living beside them means. Nothing is
-- turned off in the other addon, nothing of it is written.

local _, ns = ...
local C = { seen = {}, adapted = {} }
ns.Coexist = C

-- Each: the folder names, and what living beside it means (English, for a
-- bug report).
C.KNOWN = {
	{ key = "Auctionator", names = { "Auctionator" },
		note = "what to buy searched in Auctionator's Shopping tab, lists sent to its shopping lists, price check beside its sale box" },
	{ key = "TradeSkillMaster", names = { "TradeSkillMaster" },
		note = "its auction window replaces the game's: chips and written prices show in the game's window only; a post from its window is checked after it" },
	{ key = "Questie", names = { "Questie" }, note = "map pins and item tooltip lines side by side" },
	{ key = "ElvUI", names = { "ElvUI" }, note = "with its bags on, the green corner on items to sell shows in the game's own bags only" },
	{ key = "Leatrix_Plus", names = { "Leatrix_Plus" }, note = "tooltip and interface changes side by side; no shared setting" },
	{ key = "TomTom", names = { "TomTom" }, note = "waypoints and arrow for /ac go, routes and map points" },
	{ key = "Bags", names = { "Bagnon", "AdiBags", "Baganator", "ArkInventory", "BetterBags" },
		note = "bags replaced: the green corner on items to sell shows in the game's own bags only" },
	{ key = "Skillet", names = { "Skillet", "Skillet-Classic" },
		note = "profession window replaced: profits and quantities show in the game's window only" },
}

local function loaded(name)
	local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
	if type(f) ~= "function" then return false end
	local ok, on = pcall(f, name)
	return ok and on and true or false
end

-- Whether Auctionator's own autoscan is on (its settings, read only; false
-- when this version of Auctionator does not say).
function C.AuctionatorAutoscan()
	local cfg = type(Auctionator) == "table" and Auctionator.Config
	if type(cfg) ~= "table" or type(cfg.Get) ~= "function" or type(cfg.Options) ~= "table" or cfg.Options.AUTOSCAN == nil then return false end
	local ok, on = pcall(cfg.Get, cfg.Options.AUTOSCAN)
	return ok and on == true
end

-- Whether Auctionator's scan reads the whole house at once (its advanced
-- option, off by default): only that scan gives the listings ours reads
-- (REPLICATE_ITEM_LIST_UPDATE); its default scan pages through searches.
function C.AuctionatorReplicates()
	local cfg = type(Auctionator) == "table" and Auctionator.Config
	if type(cfg) ~= "table" or type(cfg.Get) ~= "function" or type(cfg.Options) ~= "table" or cfg.Options.REPLICATE_SCAN == nil then return false end
	local ok, on = pcall(cfg.Get, cfg.Options.REPLICATE_SCAN)
	return ok and on == true
end

-- The addon the full scan at the auction house is left to (nil: ours
-- runs as set). Scan.lua asks it before scanning by itself. Left to
-- Auctionator only when its own scan reads the whole house at once: its
-- default scan gives nothing ours can read, and ours then runs.
function C.ScanLeftTo()
	if C.seen.Auctionator and C.AuctionatorAutoscan() and C.AuctionatorReplicates() then return "Auctionator" end
	return nil
end

-- Looks once: which known addons are loaded, what is adapted. Kept in
-- `db.coexist` for the app.
function C.Check()
	local seen, list, adapted = {}, {}, {}
	for _, k in ipairs(C.KNOWN) do
		for _, name in ipairs(k.names) do
			if loaded(name) then
				seen[k.key] = name
				list[#list + 1] = name
				break
			end
		end
	end
	C.seen = seen
	if C.ScanLeftTo() then adapted[#adapted + 1] = "full scan left to Auctionator's autoscan" end
	C.adapted = adapted
	if ns.db then ns.db.coexist = { at = ns.Now(), seen = list, adapted = #adapted > 0 and adapted or nil } end
	return list
end

-- For /ac selftest: one line.
function C.Status()
	local parts = {}
	for _, k in ipairs(C.KNOWN) do
		local name = C.seen[k.key]
		if name then parts[#parts + 1] = name .. " (" .. k.note .. ")" end
	end
	if #parts == 0 then return "other addons: none of the known ones" end
	local text = "other addons: " .. table.concat(parts, "; ")
	if #C.adapted > 0 then text = text .. "; adapted: " .. table.concat(C.adapted, ", ") end
	return text
end

ns.On("PLAYER_LOGIN", function()
	if ns.Later then ns.Later("coexist", function() C.Check() end) else ns.Safe(C.Check) end
end)
-- At the auction house its settings may have changed: asked again.
ns.On("AUCTION_HOUSE_SHOW", function() ns.Safe(C.Check) end)
