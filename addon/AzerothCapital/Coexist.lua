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
--   * GatherMate2: it shows the gathered nodes on the map, so ours stay
--     off it (the options turn them on);
--   * TomTom: its arrow takes the player to a place (the options give the
--     way back to the map's own pin);
--   * an addon that takes the place of the game's profession window: what
--     is drawn in the game's own cannot be seen; said once, in the chat.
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
	{ key = "GatherMate2", names = { "GatherMate2" }, note = "the gathered nodes on the map are its own; ours stay off it unless asked for" },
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

-- Whether one of the known addons runs (by its key).
function C.Loaded(key)
	for _, k in ipairs(C.KNOWN) do
		if k.key == key then
			for _, name in ipairs(k.names) do if loaded(name) then return true end end
		end
	end
	return false
end

local function settings() return ns.db and ns.db.settings or {} end

-- Whether the gathering points the addon noted go on the map: not beside
-- an addon made for them, unless the player wants both.
function C.OwnNodes()
	return not C.Loaded("GatherMate2") or settings().ownNodes == true
end

-- Whether TomTom takes the player to a place, rather than the map's pin.
function C.TomTom()
	return type(TomTom) == "table" and type(TomTom.AddWaypoint) == "function" and settings().tomtom ~= false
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
	if ns.db then
		-- (That the profession window is another addon's was said: kept.)
		local told = type(ns.db.coexist) == "table" and ns.db.coexist.craft or nil
		ns.db.coexist = { at = ns.Now(), seen = list, adapted = #adapted > 0 and adapted or nil, craft = told }
	end
	return list
end

-- A profession open and the game's own window nowhere: another addon shows
-- its own in its place. Said once, for nothing of ours in the game's would
-- explain why it is missing.
local opened = false
function C.CraftCheck()
	if not (opened and ns.db) or not ns.Windows.On("craft") then return false end
	if type(ns.db.coexist) ~= "table" then ns.db.coexist = {} end
	-- (The whole interface hidden, Alt+Z: nothing can be said of it.)
	if UIParent.IsVisible and UIParent:IsVisible() == false then return false end
	if ns.Windows.Seen(ProfessionsFrame) then
		ns.db.coexist.craft = nil
		return false
	end
	if ns.db.coexist.craft then return false end
	ns.db.coexist.craft = true
	ns.Print(ns.T("la finestra delle professioni del gioco non si vede: un altro addon è al suo posto. Quanto rende ogni ricetta e «Compra i materiali» stanno in quella del gioco: per averli, riaccendila nelle opzioni di quell'addon.",
		"the game's profession window is not on screen: another addon is in its place. What each recipe earns and \"Buy the materials\" are in the game's own: to have them, turn it back on in that addon's options."))
	return true
end

-- For /ac selftest: one line.
function C.Status()
	local parts = {}
	for _, k in ipairs(C.KNOWN) do
		local name = C.seen[k.key]
		if name then parts[#parts + 1] = name .. " (" .. k.note .. ")" end
	end
	local text = "other addons: " .. (#parts > 0 and table.concat(parts, "; ") or "none of the known ones")
	if #C.adapted > 0 then text = text .. "; adapted: " .. table.concat(C.adapted, ", ") end
	if ns.db and type(ns.db.coexist) == "table" and ns.db.coexist.craft then text = text .. "; the game's profession window was not on screen" end
	return text
end

ns.On("PLAYER_LOGIN", function()
	if ns.Later then ns.Later("coexist", function() C.Check() end) else ns.Safe(C.Check) end
end)
-- At the auction house its settings may have changed: asked again.
ns.On("AUCTION_HOUSE_SHOW", function() ns.Safe(C.Check) end)
-- (A moment after: the game loads its window the first time, and another
-- addon's may slide it away.)
ns.On("TRADE_SKILL_SHOW", function()
	opened = true
	if C_Timer and C_Timer.After then C_Timer.After(2, function() ns.Safe(C.CraftCheck) end) end
end)
ns.On("TRADE_SKILL_CLOSE", function() opened = false end)
