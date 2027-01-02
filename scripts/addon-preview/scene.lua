-- The addon's windows on a made-up evening, written to out/<name>.json for
-- draw.cjs. From this folder:
--
--   lua5.1 scene.lua [it|en|de|fr|es] [obsidian|classic|…] [scene …]
--
-- The market, the character and the names are examples, not real data.

local LANG, STYLE = arg[1] or "it", arg[2] or "obsidian"
local wanted = {}
for i = 3, #arg do wanted[arg[i]] = true end

local TESTS = "../../addon/tests/"
local realDofile = dofile
local mock = dofile(TESTS .. "wow_mock.lua")
local D = dofile("frames.lua")
D.install(mock)
if type(Minimap) == "table" then
	Minimap = CreateFrame("Frame", "Minimap", UIParent)
	Minimap:SetSize(140, 140)
	Minimap:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, -20)
end
mock.traceErrors = os.getenv("TRACE") == "1"

-- The game's recipes (AC_RECIPES: a Lua file with them and their items,
-- { recipes = { [spell] = { name, prof, out, n, r } }, items = { [id] =
-- { name en, it, de, fr, es, quality, class, subclass, vendor, price, sold } } }).
local RECIPES = os.getenv("AC_RECIPES") and realDofile(os.getenv("AC_RECIPES"))
if RECIPES then
	local all, column = RECIPES, ({ it = 2, de = 3, fr = 4, es = 5 })[LANG] or 1
	local function named(id)
		local r = all.recipes[id]
		return r and (r.out and all.items[r.out] and all.items[r.out][column] or r.name)
	end
	C_Spell.GetSpellName = named
	C_TradeSkillUI.GetRecipeInfo = function(id) return named(id) and { recipeID = id, name = named(id), learned = false } or nil end
	C_TradeSkillUI.GetRecipeSchematic = function(id)
		local r = all.recipes[id]
		if not r then return { outputItemID = nil } end
		local slots = {}
		for i, x in ipairs(r.r) do slots[i] = { reagentType = 1, quantityRequired = x[2], reagents = { { itemID = x[1] } } } end
		return { outputItemID = r.out, quantityMin = r.n, quantityMax = r.n, reagentSlotSchematics = slots }
	end
end
C_TradeSkillUI.GetTradeSkillTexture = function(line) return "icon:skill" .. line end

C_AddOns.GetAddOnInfo = function(name)
	if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
	return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	dofile(os.getenv("AC_WORLD") or TESTS .. "world_fixture.lua")
	return true
end
local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall", [1453] = "Stormwind City" }
C_Map.GetMapInfo = function(id) return { mapID = id, name = NAMES[id] or "?", parentMapID = 0 } end

local ITEMS = {
	[4625] = "Firebloom", [6371] = "Fire Oil", [8925] = "Crystal Vial", [8846] = "Gromsblood", [4368] = "Flying Tiger Goggles",
	[21546] = "Elixir of Greater Firepower", [13453] = "Elixir of Brute Force", [13444] = "Major Mana Potion", [13463] = "Dreamfoil",
	[13465] = "Mountain Silversage", [13467] = "Icecap", [3858] = "Mithril Ore", [3860] = "Mithril Bar", [7910] = "Star Ruby",
	[14047] = "Runecloth", [12811] = "Righteous Orb", [16203] = "Greater Eternal Essence", [14344] = "Large Brilliant Shard",
	[8838] = "Sungrass", [4338] = "Mageweave Cloth", [13512] = "Flask of Supreme Power", [12803] = "Living Essence", [13442] = "Mighty Rage Potion",
}
for id, name in pairs(ITEMS) do
	mock.itemInfo[id] = mock.itemInfo[id] or { name, id % 3 == 0 and 2 or 1, 40, 35, 20, 300, 7, 9, 0 }
	mock.cachedItems[id] = true
end
C_Item.GetItemNameByID = function(id) return ITEMS[id] or (mock.itemInfo[id] and mock.itemInfo[id][1]) end

GetLocale = function() return ({ it = "itIT", de = "deDE", fr = "frFR", es = "esES" })[LANG] or "enUS" end
local ns = mock.loadAddon("../../addon/AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
local soon = C_Timer.After
C_Timer.After = function(s, f) if s ~= ns.Pack.WAIT then soon(s, f) end end
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
C_Timer.After = soon
if AuctionHouseFrame then AuctionHouseFrame:Hide() end
if ProfessionsFrame then ProfessionsFrame:Hide() end
ns.SetLanguage(LANG)
local db = AzerothCapitalDB
GetCoinTextureString = nil
db.settings.autoScan = false
db.settings.goalInvite = false
db.guide = { done = mock.now }
if STYLE ~= "obsidian" then ns.Theme.Set(STYLE) end

-- AC_SIZE=640x420: the window at another size.
local WIDE, TALL = (os.getenv("AC_SIZE") or ""):match("^(%d+)x(%d+)$")
if WIDE then db.settings.terminalSize = { tonumber(WIDE), tonumber(TALL) } end

mock.player.money = 3128450
mock.player.level = 58
mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }

local function app()
	local now = mock.now
	local prices = {
		[4625] = { 100, 118, 5000 }, [6371] = { 250, 270, 3000 }, [8846] = { 2350, 2600, 900 }, [4368] = { 9000, 15000, 30 },
		[21546] = { 9800, 11200, 640 }, [13453] = { 7400, 8300, 510 }, [13444] = { 21500, 23000, 900 }, [13463] = { 6100, 7300, 2600 },
		[13465] = { 9900, 10400, 1500 }, [3858] = { 1850, 2400, 4100 }, [3860] = { 2700, 2750, 3800 }, [14047] = { 640, 700, 22000 },
		[12811] = { 182000, 239000, 24 }, [16203] = { 71000, 88000, 110 }, [14344] = { 38500, 41000, 260 }, [8838] = { 1700, 1750, 2900 },
		[13512] = { 498000, 540000, 12 }, [12803] = { 46000, 61000, 85 }, [13442] = { 12600, 13400, 330 },
	}
	local history = {}
	for id, p in pairs(prices) do
		local h = {}
		for k = 1, 30 do h[k] = math.floor(p[2] * (1 + 0.12 * math.sin(k / 3 + id) + 0.05 * math.sin(k * 1.7)) + 0.5) end
		history[id] = h
	end
	return {
		version = 3, generated = now - 1500, basis = now - 1500, priced = now - 1500, market = "eu/normal/alliance", attribution = "Data by Umbral Market", lang = LANG,
		prices = prices, usual = {}, paid = {}, sell = {},
		shopping = {
			{ i = 13463, n = 60, cost = 366000, max = 6900, vendor = false, u = { { s = 17580, n = 60 } }, name = "Dreamfoil" },
			{ i = 6371, n = 60, cost = 15000, max = 300, vendor = false, u = { { s = 26277, n = 60 } }, name = "Fire Oil" },
			{ i = 4625, n = 80, cost = 8000, max = 110, vendor = false, u = { { s = 26277, n = 60 }, { s = 17557, n = 20 } }, name = "Firebloom" },
			{ i = 8925, n = 50, cost = 1000, max = 20, vendor = true, u = { { s = 26277, n = 20 }, { s = 17557, n = 10 } }, name = "Crystal Vial" },
		},
		crafts = {
			{ spell = 17580, n = 20, profit = 148000, name = "Major Mana Potion", i = 13444, r = { { i = 13463, n = 3 }, { i = 8925, n = 1, v = true, p = 20 } } },
			{ spell = 26277, n = 20, profit = 96000, name = "Elixir of Greater Firepower", i = 21546, r = { { i = 4625, n = 3 }, { i = 8925, n = 1, v = true, p = 20 }, { i = 6371, n = 3 } } },
			{ spell = 17557, n = 10, profit = 41000, name = "Elixir of Brute Force", i = 13453, r = { { i = 4625, n = 2 }, { i = 8846, n = 2 }, { i = 8925, n = 1, v = true, p = 20 } } },
		},
		plan = { profit = 285000, cash = 390000, gold = 3128450, reserve = 0.25, who = mock.player.guid },
		deals = {
			{ i = 12811, n = 1, max = 185000, sell = 239000, name = "Righteous Orb" },
			{ i = 16203, n = 2, max = 72000, sell = 88000, name = "Greater Eternal Essence" },
			{ i = 12803, n = 2, max = 47000, sell = 61000, name = "Living Essence" },
			{ i = 4368, n = 2, max = 9500, sell = 15000, name = "Flying Tiger Goggles" },
			{ i = 3858, n = 60, max = 1900, sell = 2400, name = "Mithril Ore" },
		},
		resales = {}, routes = {}, carry = {},
		posts = {
			{ i = 13442, n = 10, min = 11800, normal = 13400, max = 14900, name = "Mighty Rage Potion" },
			{ i = 14047, n = 60, min = 600, normal = 700, max = 760, name = "Runecloth" },
			{ i = 8838, n = 20, min = 1600, normal = 1750, max = 1900, name = "Sungrass" },
		},
		notices = { { kind = "undercut", i = 13444, text = "Major Mana Potion: 1 altro sotto di te" } },
		events = { { at = now + 2 * 86400, title = "Darkmoon Faire", items = { 13444, 21546 } } },
		terminal = {
			trend = { up = 34, down = 21, flat = 45, index = 1.8 },
			movers = { { i = 12811, pct = 18.4 }, { i = 13463, pct = -12.1 }, { i = 14344, pct = 9.3 }, { i = 13442, pct = -7.2 }, { i = 8838, pct = 5.1 } },
			best = { { i = 13512, day = 6480000 }, { i = 13444, day = 2070000 }, { i = 13463, day = 1898000 }, { i = 14047, day = 1540000 }, { i = 3860, day = 1045000 }, { i = 3858, day = 984000 }, { i = 21546, day = 716800 }, { i = 12811, day = 573600 } }, history = history, stock = {},
		},
		recipes = {},
	}
end
db.schematics = {
	[17580] = { prof = "Alchemy", out = 13444, r = { { 13463, 3 }, { 8925, 1 } }, name = "Major Mana Potion" },
	[26277] = { prof = "Alchemy", out = 21546, r = { { 4625, 3 }, { 8925, 1 }, { 6371, 3 } }, name = "Elixir of Greater Firepower" },
	[17557] = { prof = "Alchemy", out = 13453, r = { { 4625, 2 }, { 8846, 2 }, { 8925, 1 } }, name = "Elixir of Brute Force" },
}
AzerothCapitalAppData = app()
local bags = { [13442] = 10, [14047] = 60, [8838] = 20, [13463] = 60, [8925] = 12, [4625] = 31 }
C_Item.GetItemCount = function(id) return bags[id] or 0 end
ns.Touch()

-- (The client's coins in a text; the drawing stands for them.)
C_CurrencyInfo.GetCoinTextureString = function(c)
	local function art(n, k) return n .. "|TInterface\\MoneyFrame\\UI-" .. k .. "Icon:14:14:2:0|t" end
	return art(math.floor(c / 10000), "Gold") .. " " .. art(math.floor(c / 100) % 100, "Silver") .. " " .. art(c % 100, "Copper")
end
local T = ns.Terminal
local function shot(name, frame, margin)
	D.write("out/" .. name .. ".json", frame, margin, name)
	for _, c in ipairs(D.cuts(frame)) do
		io.write(string.format("  cut in %s: %s (%.0f of %.0f)\n", name, (c[1]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")), c[2], c[3]))
	end
	io.write("written out/" .. name .. ".json\n")
end
local function wants(name) return next(wanted) == nil or wanted[name] end

local function tab(name, id)
	if not wants(name) then return end
	T.Show()
	T.ShowTab(id)
	T.Refresh()
	shot(name, T.frame, 14)
	T.frame:Hide()
end

tab("today", "today")
tab("market", "market")
if wants("item") then
	T.Show()
	T.ShowItem(13444)
	shot("item", T.frame, 14)
	T.item = nil
	T.frame:Hide()
end
if wants("goal") then
	ns.Goal.Set(1000 * 10000, 14)
	tab("goal", "today")
	ns.Goal.Clear()
end
tab("professions", "professions")
tab("production", "production")
tab("sell", "sell")
tab("services", "services")
tab("commands", "commands")


-- ------------------------------------------- the enchanter's requests
local function open(name, frame, margin)
	if frame then shot(name, frame, margin or 14) frame:Hide() end
end
if wants("requests") or wants("idle") then
	local S = ns.Services
	S.Enchanter = function() return true end
	S.Known = function() return { { spell = 1 }, { spell = 2 } } end
	local list = { { "Liraen", "Enchant Weapon - Crusader", "hai i materiali (24g)" }, { "Varek Stone", "Enchant Boots - Greater Agility", "mancano 2 Large Brilliant Shard (8g 40s)" },
		{ "Mirella Thorn", "Enchant Bracer - Superior Stamina", "hai i materiali (3g 20s)" }, { "Odric", "Enchant Gloves - Healing Power", "mancano 4 materiali (12g)" } }
	local rows = {}
	for k, l in ipairs(list) do rows[k] = { who = l[1], name = l[1], spell = k, at = mock.now - 60 * k, l = l } end
	local has = true
	S.Active = function() return has and rows or {} end
	S.CanInvite = function() return true end
	S.Lines = function(row) return { head = row.l[1] .. " · " .. T.W.GREEN .. row.l[2] .. "|r · 2 min fa · Commercio", brief = row.l[3] .. " · Con i tuoi materiali: mancia libera", short = row.l[1] .. " · " .. T.W.GREEN .. row.l[2] .. "|r", info = row.l[3] .. " · Con i tuoi materiali: mancia libera · Con i miei: almeno 24g + mancia", tip = { "x" } } end
	S.FooterText = function() return "Sessione: 6 richieste · 3 risposte preparate · 2 scambi · 1 servizio" end
	S.Week = function() return { l = 7800, n = 34, k = 21, g = 8, x = 5, u = 3, top = { { label = "Crusader", n = 9, known = true }, { label = "Greater Agility", n = 6, known = true }, { label = "Mighty Spirit", n = 4 } } } end
	S.Services = function() return { { at = mock.now - 1800, e = "Enchant Weapon - Crusader", m = 30000, t = 20000 }, { at = mock.now - 86400, e = "Enchant Boots - Greater Agility", m = 12000, t = 5000 } } end
	T.ServicesIdle = function() return { example = "Weapon Crusader", title = "Le più chieste fra le tue", asked = { { "Weapon - Crusader", "×9 · 24g" }, { "Boots - Greater Agility", "×6 · 9g" } } } end
	if wants("requests") then tab("requests", "services") end
	has = false
	if wants("idle") then tab("idle", "services") end
	has = true
	if wants("panel") or wants("requests") then
		S.Show()
		open("panel", S.frame)
	end
	S.Enchanter = function() return false end
end

-- ------------------------------------------- the crafters' book
if wants("crafters") or wants("maker") or wants("question") then
	local A, N = ns.Artisans, ns.Network
	A.SetOn(true)
	C_TradeSkillUI.GetTradeSkillTexture = function(id) return 130000 + id end
	for k, who in ipairs({ "Varek Stone", "Mirella Thorn", "Odric Vane", "Sable Finch", "Ilvane Dusk", "Bram Hollow" }) do
		A.Note(who, { profs = { [({ "alchemy", "tailoring", "blacksmithing", "alchemy", "enchanting", "alchemy" })[k]] = 300 - 5 * k }, spells = k % 2 == 1 and { 17580 } or {} })
	end
	if wants("crafters") then tab("crafters", "crafters") end
	T.Show()
	T.ShowTab("crafters")
	N.Unasked = function() return false end
	ns.ArtisansUI.Choose({ spell = 17580, name = "Major Mana Potion", slug = "alchemy", out = 13444, r = db.schematics[17580].r })
	if wants("maker") then tab("maker", "crafters") end
	ns.ArtisansUI.asked = true
	if wants("question") then tab("question", "crafters") end
	ns.ArtisansUI.asked = nil
end

-- ------------------------------------------- crates, writs and rewards
-- AC_MARKET and AC_GOODS: Lua files with items' names and prices
-- ([id] = { en, it, de, fr, es, quality, class, subclass, price, usual,
-- units, sold a day }) and the names of the goods sold for Favor ([id] =
-- { name, class, subclass }); without them, the few items of above.
if wants("crates") or wants("writs") or wants("goods") then
	C_TradeSkillUI.GetTradeSkillTexture = function(id) return 130000 + id end
	local F = ns.Favor
	local data = AzerothCapitalAppData
	local column = ({ it = 2, de = 3, fr = 4, es = 5 })[LANG] or 1
	local file = os.getenv("AC_MARKET")
	for id, x in pairs(file and realDofile(file) or {}) do
		mock.itemInfo[id] = mock.itemInfo[id] or { x[column], x[6], 40, 35, 20, 300, 7, 9, 0 }
		mock.cachedItems[id], ITEMS[id] = true, x[column]
		if x[9] then data.prices[id] = { x[9], x[10], x[12] } end
	end
	file = os.getenv("AC_GOODS")
	for id, x in pairs(file and realDofile(file) or {}) do
		mock.itemInfo[id] = { x[1], 2, 1, 35, 1, 300, x[2], x[3], 1 }
		mock.cachedItems[id], ITEMS[id] = true, x[1]
	end
	ITEM_REQ_REPUTATION, ITEM_SPELL_KNOWN = "Requires %s - %s", "Already known"
	for k, w in ipairs({ "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }) do _G["FACTION_STANDING_LABEL" .. k] = w end
	-- (What the profession window lists to learn, so that a recipe has its
	-- profit: two of them here.)
	db.unlearned = { [90001] = { prof = "Alchemy", out = 13442, r = { { 8846, 3 }, { 8925, 1 } }, name = "Elixir of Lesser Spirit" }, [90002] = { prof = "Alchemy", out = 13453, r = { { 4625, 4 }, { 8925, 1 } }, name = "Frenzy Potion" } }
	data.prices[13442][3], data.prices[13453][3] = 60, 40
	C_TooltipInfo = C_TooltipInfo or {}
	C_TooltipInfo.GetItemByID = function(id)
		return { lines = { { leftText = ITEMS[id] }, { leftText = "Requires Azeroth Commerce Authority - " .. _G["FACTION_STANDING_LABEL" .. (5 + id % 3)] }, id % 5 == 0 and { leftText = "Already known" } or nil } }
	end
	C_QuestLog = { IsQuestFlaggedCompleted = function(q) return q % 11 == 0 end, IsOnQuest = function() return false end }
	bags[ns.FavorData.crates[4][1]] = 1
	bags[ns.FavorData.crates[4][4][1]] = 40
	ns.Touch()
	for _, view in ipairs(ns.FavorUI.VIEWS) do
		ns.FavorUI.View(view)
		if view == "goods" then ns.FavorUI.pick.goods = "alchemy" end
		tab(view, "favor")
	end
end

-- ------------------------------------------- quests and their goods
-- (AC_MARKET as above, with the goods of data/quest-goods.json.)
if wants("asked") or wants("mine") then
	local data = AzerothCapitalAppData
	local column = ({ it = 2, de = 3, fr = 4, es = 5 })[LANG] or 1
	local file = os.getenv("AC_MARKET")
	for id, x in pairs(file and realDofile(file) or {}) do
		mock.itemInfo[id] = mock.itemInfo[id] or { x[column], x[6], 40, 35, 20, 300, 7, 9, 0 }
		mock.cachedItems[id], ITEMS[id] = true, x[column]
		if x[9] then data.prices[id] = { x[9], x[10], x[12] } end
	end
	db.schematics[17181] = { prof = "Enchanting", out = 12810, min = 1, max = 1, r = { { 8170, 1 }, { 16202, 1 } }, name = "Enchanted Leather" }
	local c = ns.Char()
	c.recipes = c.recipes or {}
	c.recipes[17181] = true
	mock.player.level = 60
	C_QuestLog = { IsQuestFlaggedCompleted = function(q) return q % 7 == 0 end, IsOnQuest = function(q) return q == 8947 end }
	bags[12810], bags[14342] = 20, 1
	data.levels = { now = { 0.02, 0.05, 0.08, 0.11, 0.17, 0.27, 0.30 }, was = { 0.03, 0.07, 0.11, 0.14, 0.19, 0.25, 0.21 }, later = { 0.01, 0.03, 0.05, 0.08, 0.14, 0.27, 0.42 }, total = 1.04, median = 54, before = 51, ahead = 58, days = 7 }
	ns.Touch()
	ns.Moved()
	ns.QuestsUI.View("goods")
	ns.QuestsUI.pick.goods = 12810
	tab("asked", "quests")
	ns.QuestsUI.View("mine")
	ns.QuestsUI.pick.mine = 8947
	tab("mine", "quests")
end

-- ------------------------------------------- my gold, where it comes from
-- (Every figure made up; other characters of the same player.)
if wants("goldfrom") or wants("golddays") or wants("goldsold") or wants("goldchars") then
	local c, now = ns.Char(), ns.Now()
	local function day(back) return (ns.Earnings.DayBack(back)) end
	c.purse = {}
	for back = 0, 24 do
		if back % 6 ~= 5 then
			local k = 1 + (back * 7 % 5) / 3
			c.purse[day(back)] = { g = 3120000, i = { a = math.floor(184300 * k), v = math.floor(9400 * k), q = back % 3 == 0 and 21500 or nil, l = math.floor(12800 * k), d = 2100 },
				o = { b = math.floor(91200 * k), d = 3900, r = back % 2 == 0 and 6100 or nil, f = 420, s = back == 3 and 45000 or nil, m = math.floor(2600 * k) } }
		end
	end
	c.purse[day(24)].n, c.purse[day(24)].i, c.purse[day(24)].o = 41000, {}, {}
	db.characters.mirella = { name = "Mirella Thorn", guid = "Player-1403-0C0C0C0C", money = 1874000, seen = { money = now - 7200 }, purse = { [day(0)] = { g = 1874000, i = { a = 64000, l = 3100 }, o = { b = 12000 } } } }
	db.characters.varek = { name = "Varek Stone", guid = "Player-1403-0D0D0D0D", money = 220500, seen = { money = now - 200000 }, purse = {} }
	local n = 0
	c.invoices = {}
	c.recipes = c.recipes or {}
	for spell, s in pairs(db.schematics) do
		c.recipes[spell] = true
		if n < 9 and type(s) == "table" and s.out then
			n = n + 1
			local low = ns.GetPrice(s.out) or 4000
			c.invoices[n] = { kind = "sale", item = s.name, itemId = s.out, n = 4 + n * 3, amount = math.floor(low * 0.95) * (4 + n * 3), at = now - n * 40000 }
		end
	end
	ns.Touch()
	ns.Moved()
	for _, x in ipairs({ { "goldfrom", "sources" }, { "golddays", "days" }, { "goldsold", "goods" }, { "goldchars", "chars" }, }) do
		ns.EarningsUI.View(x[2])
		-- (One that pays to make again.)
		local again = x[2] == "goods" and ns.Earnings.Again()[1]
		if again then ns.EarningsUI.Choose(again.out) end
		tab(x[1], "gold")
	end
end

-- ------------------------------------------- every recipe of the game
-- (AC_RECIPES as above; AC_WORLD: the world catalogue's WorldData.lua.)
if (wants("recipes") or wants("tolearn") or wants("enchants") or wants("recipesearch")) and RECIPES then
	local data, all = AzerothCapitalAppData, RECIPES
	local column = ({ it = 2, de = 3, fr = 4, es = 5 })[LANG] or 1
	for id, x in pairs(all.items) do
		mock.itemInfo[id] = { x[column], x[6], 55, 50, 20, x[9], x[7], x[8], 0 }
		mock.cachedItems[id], ITEMS[id] = true, x[column]
		if x[10] then data.prices[id] = { x[10], math.floor(x[10] * 0.96), x[11] or 0 } end
	end
	-- What the character knows: of its professions, all up to its skill but
	-- one in six.
	local c, U = ns.Char(), ns.RecipesUI
	c.professions = { { name = "Alchemy", rank = 285, max = 300 }, { name = "Enchanting", rank = 300, max = 300 }, { name = "Cooking", rank = 210, max = 225 } }
	c.recipes = c.recipes or {}
	for id, r in pairs(all.recipes) do
		local skill = ({ alchemy = 285, enchanting = 300, cooking = 210 })[r.prof]
		local t = skill and ns.Planner.Thresholds(r.prof)[id]
		if t and t[1] - 25 < skill and id % 6 ~= 0 then c.recipes[id] = true end
	end

	db.merchants = db.merchants or {}
	ns.Touch()
	ns.Moved()
	local function draw(name, slug, view, pick, text)
		U.Show(slug)
		if text then U.Search(text) end
		U.View(view)
		U.pick[view] = pick
		tab(name, "recipes")
	end
	draw("recipes", "alchemy", "all")
	draw("tolearn", "alchemy", "learn")
	draw("enchants", "enchanting", "known")
	draw("recipesearch", "alchemy", "all", nil, ({ it = "Incant", de = "Verz", fr = "ench", es = "enc" })[LANG] or "enchanted")
end

-- ------------------------------------------- the network's window
if wants("orders") then
	local N, O, U, A = ns.Network, ns.Orders, ns.OrdersUI, ns.Artisans
	db.settings.network = true
	N.state = "channel"
	N.ChannelNumber = function() return 5 end
	N.To = function(_, _, done) if done then done(true) end return true end
	N.Back = function() return true end
	A.Price = function() return { m = { all = false, parts = {}, missing = { { i = 13463, name = "Dreamfoil" } } }, cost = 185000, out = 13444, units = 1, auction = 230000, room = 45000, way = "make" } end
	A.Own = function() return { "Liraen" }, true end
	A.RecipeOf = A.RecipeOf
	U.Show(O.ALL)
	mock.fire("CHAT_MSG_CHANNEL", "chi fa pozioni di mana stasera?", "Mirella Thorn", "", "5. AzCapNet", "", "", 0, 5, "AzCapNet", 0, 41, "Player-1403-0000AAAA")
	O.Open("Varek Stone", { spell = 17580, name = "Major Mana Potion" })
	U.Show("Varek Stone")
	open("orders", U.frame)
end

-- ------------------------------------------- under the merchant's price
if wants("vendor") then
	local V = ns.Vendor
	local groups = {}
	for k, x in ipairs({ { 14047, 640, 780, 40 }, { 4338, 210, 300, 60 }, { 3860, 900, 1150, 12 }, { 7910, 7200, 9000, 2 }, { 8838, 380, 420, 30 }, { 13467, 1500, 1580, 8 } }) do
		groups[k] = { i = x[1], k = "", n = x[4], low = x[2], c = x[2] * x[4], p = (x[3] - x[2]) * x[4], vs = x[3], r = x[3] * x[4], state = k < 3 and "live" or "cache", at = mock.now - 600, lots = { { n = x[4], u = x[2], p = (x[3] - x[2]) * x[4] } }, name = ITEMS[x[1]] }
	end
	for _, g in ipairs(groups) do g.roi = math.floor(g.p / g.c * 10000) end
	V.state = { groups = groups, market = V.Here(), at = mock.now - 600, listings = {}, prices = {} }
	V.selected = 14047
	tab("vendor", "vendor")
end

-- ------------------------------------------- the small windows
if wants("bar") then
	ns.Hud.SetOn(true)
	ns.Hud.Update()
	open("bar", ns.Hud.frame, 30)
	ns.Hud.SetOn(false)
end
-- The app's path of a profession: its first stretch, a little already in
-- the bags.
local ALCHEMY = {
	name = "Alchemy", from = 60, to = 75, target = 300, steps = { { k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", p = 118,
		m = { { 2447, 22, 3, 19, 0, 1900, "auction", 0, "Peacebloom" }, { 765, 22, 10, 12, 0, 700, "auction", 0, "Silverleaf" }, { 3371, 22, 0, 22, 0, 440, "vendor", 0, "Empty Vial" } }, t = {} } },
	buy = { { 2447, 22, 0, 2200, false, "Peacebloom" }, { 765, 22, 0, 1300, false, "Silverleaf" }, { 3371, 22, 0, 440, true, "Empty Vial" } },
}
-- A profession followed to 300 (Follow.lua): its step on the bar, with the
-- option that shows it off; and the bar over the game's window.
if wants("barfollow") then
	local c = ns.Char()
	local was = c.professions
	c.professions = { { name = "Alchemy", rank = 62, max = 75 } }
	AzerothCapitalAppData.chars = { [mock.player.guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = ALCHEMY } } }
	ns.Follow.Path("alchemy")
	ns.Hud.Update()
	open("barfollow", ns.Hud.frame, 30)
	ns.Follow.Stop()
	c.professions = was
end
-- The foot of the game's recipe pane (a plain shape here): the facts of one
-- craft, how many to buy for, the button. As it opens, and with fifty asked.
if wants("recipe") then
	local K, c = ns.NativeCraft, ns.Char()
	local spell = tonumber(os.getenv("AC_SPELL") or "") or 17557
	ProfessionsFrame = CreateFrame("Frame", "ProfessionsFrame", UIParent)
	ProfessionsFrame:SetSize(360, 484)
	ProfessionsFrame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 100, -100)
	local form = CreateFrame("Frame", nil, ProfessionsFrame)
	form:SetAllPoints(ProfessionsFrame)
	local back = form:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints(form)
	back:SetColorTexture(0.10, 0.085, 0.07, 1)
	local rec = db.schematics[spell] or ns.CraftQueue.Record(spell)
	local title = form:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	title:SetPoint("TOPLEFT", form, "TOPLEFT", 80, -40)
	title:SetText(rec and rec.name or "#" .. spell)
	form.Reagents = CreateFrame("Frame", nil, form)
	form.Reagents:SetPoint("TOPLEFT", form, "TOPLEFT", 22, -130)
	form.Reagents:SetSize(316, 44 * #(rec and rec.r or {}))
	for i, x in ipairs(rec and rec.r or {}) do
		local t = form.Reagents:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		t:SetPoint("TOPLEFT", form.Reagents, "TOPLEFT", 50, -44 * (i - 1) - 14)
		t:SetText("0/" .. x[2] .. " " .. ns.Items.Name(x[1]))
	end
	ProfessionsFrame:Show()
	c.recipes = c.recipes or {}
	c.recipes[spell] = true
	K.BuyButton(form)
	K.Detail({ SchematicForm = form }, spell)
	shot("recipe", ProfessionsFrame, 14)
	for _ = 1, 40 do if K.buy.state and K.buy.state.set.crafts < 50 then K.Nudge(1) K.Detail({ SchematicForm = form }, spell) end end
	shot("recipefifty", ProfessionsFrame, 14)
	ProfessionsFrame:Hide()
end
-- The shopping list beside the auction house (Basket.lua): what a followed
-- profession and the plan lack, checked; after the first purchase; with a
-- price gone up; bought.
if wants("basket") then
	local B, c = ns.Basket, ns.Char()
	local was, chars = c.professions, AzerothCapitalAppData.chars
	c.professions = { { name = "Alchemy", rank = 62, max = 75 } }
	AzerothCapitalAppData.chars = { [mock.player.guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = ALCHEMY } } }
	ns.Follow.Path("alchemy")
	AuctionHouseFrame = AuctionHouseFrame or CreateFrame("Frame", "AuctionHouseFrame", UIParent)
	AuctionHouseFrame:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	if B.Shown() or B.Open() then
		for _, l in ipairs(B.st.lines) do
			local ask = math.max(1, math.floor(l.max * 0.8))
			B.OnResults(l.i, { { unit = ask, qty = math.ceil(l.need * 0.6) }, { unit = ask + 2, qty = l.need * 3 } }, true, true)
		end
		B.Draw()
		shot("basket", B.frame, 20)
		local function quote(more) if B.pending then mock.fire("COMMODITY_PRICE_UPDATED", 0, math.floor(B.pending.cost * (more or 1))) end end
		B.frame.button:Click()
		quote()
		mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
		B.Draw()
		shot("basketbuy", B.frame, 20)
		-- The server's price is higher than the list's.
		B.frame.button:Click()
		quote(1.11)
		B.Draw()
		shot("basketup", B.frame, 20)
		-- Bought: the step after.
		B.HOLD = -1
		if B.pending then B.Confirm(true) end
		mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
		for _ = 1, 9 do
			if B.st.phase == "done" then break end
			B.Press()
			quote()
			mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
		end
		B.st.hold = nil
		B.Draw()
		shot("basketdone", B.frame, 20)
	else
		io.stderr:write("basket: nothing to buy\n")
	end
	B.Close()
	mock.fire("AUCTION_HOUSE_CLOSED")
	ns.Follow.Stop()
	c.professions, AzerothCapitalAppData.chars = was, chars
end
-- The path bar over the game's profession window, with the button that
-- follows it: before and after the click.
if wants("pathbar") then
	local K, L = ns.NativeCraft, ns.Leveling
	local window = CreateFrame("Frame", nil, UIParent)
	window:SetSize(792, 540)
	window:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	window.CraftingPage = CreateFrame("Frame", nil, window)
	window.CraftingPage:SetAllPoints(window)
	local was, wasBar, info, listed = ProfessionsFrame, K.bar, C_TradeSkillUI.GetBaseProfessionInfo, ns.Char().professions
	ProfessionsFrame, K.bar = window, nil
	C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 62, maxSkillLevel = 75 } end
	ns.Char().professions = { { name = "Alchemy", rank = 62, max = 75 } }
	AzerothCapitalAppData.chars = { [mock.player.guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = ALCHEMY } } }
	if K.BuildBar() then
		for _, on in ipairs({ false, true }) do
			if on then ns.Follow.Path("alchemy") end
			K.RefreshBar()
			K.bar:Show()
			shot(on and "pathbarfollow" or "pathbar", K.bar, 30)
		end
		ns.Follow.Stop()
	end
	window:Hide()
	ProfessionsFrame, K.bar, C_TradeSkillUI.GetBaseProfessionInfo, ns.Char().professions = was, wasBar, info, listed
end
-- The farming's meter (Meter.lua): the way to the spot, the farming, the
-- bags about to end.
if wants("barfarm") then
	local M, F = ns.Meter, ns.Farming
	local now, room, greys = F.Now, F.Room, F.Greys
	ns.Hud.SetOn(false)
	F.cur = nil
	ns.Touch()
	M.Start({ map = 1436, x = 50.2, y = 61.4, n = "Harvest Golem", z = "Westfall" }, ns.T("Farma Harvest Golem (liv. 11–12)", "Farm Harvest Golem (lvl 11–12)"), "c36")
	M.Update()
	shot("barfarmgo", M.frame, 30)
	F.Now = function() return { zone = "Westfall", minutes = 12, gold = 12000, hour = 60000, best = 45000, kills = 30 } end
	ns.Touch()
	M.Update()
	shot("barfarm", M.frame, 30)
	F.Room, F.Greys = function() return 2 end, function() return 1400 end
	local near = ns.Session.PlaceFor
	ns.Session.PlaceFor = function(kind) return kind == "merchant" and { map = 1436, x = 57, y = 53, n = "William MacGregor", k = "merchant" } or near(kind) end
	local at = ns.PlayerPosition
	ns.PlayerPosition = function() return 1436, 50, 60 end
	M.Update()
	shot("barfarmbags", M.frame, 30)
	ns.PlayerPosition, ns.Session.PlaceFor = at, near
	F.Now, F.Room, F.Greys = now, room, greys
	M.Stop()
end
if wants("recap") then
	ns.Recap.Allowed = function() return true end
	db.recapCount = 9
	ns.Recap.Show({ when = "today", minutes = 95, gold = 281640, rate = 177800, best = "Crea 20× Major Mana Potion", bestGold = 148000 })
	open("recap", ns.Recap.frame, 30)
end
if wants("never") then
	ns.Never.Set(4338, true)
	ns.Never.Set(7910, true)
	ns.Never.ShowList()
	open("never", ns.Never.frame, 30)
	ns.Never.Set(4338, false)
	ns.Never.Set(7910, false)
end
if wants("menu") then
	T.Show()
	ns.Never.Menu(13444, T.frame)
	open("menu", _G.AzerothCapitalItemMenu, 30)
	T.frame:Hide()
end
if wants("results") then
	T.Show()
	T.ShowTab("commands")
	T.RunCommand("status")
	T.Refresh()
	shot("results", T.frame, 14)
	T.frame:Hide()
	-- (In a fight the terminal stays shut: the window of its own.)
	local calm = InCombatLockdown
	InCombatLockdown = function() return true end
	ns.Results.Present()
	open("resultwindow", ns.Results.Window(), 30)
	InCombatLockdown = calm
end
if wants("copybox") then
	ns.Items.Copy("https://azerothcapital.com/download/", "Scarica l'app", "Premi Ctrl+C, poi incolla nel browser.")
	open("copybox", ns.Items.Box(), 30)
end
if wants("selftest") then
	ns.SelftestWindow()
	open("selftest", _G.AzerothCapitalSelftestWindow, 30)
end
-- Not a drawing: the addon's full check (/ac check), every page measured
-- as drawn here; its report to the terminal.
if wanted["check"] then
	ns.Checkup.Start()
	for _, line in ipairs(ns.Checkup.Report()) do io.stdout:write(line, "\n") end
	open("check", _G.AzerothCapitalSelftestWindow, 30)
end
if wants("options") or wants("gameoptions") or wants("advanced") then
	-- (The other addons' rows: drawn as in the game of a player who has them.)
	if wants("gameoptions") then mock.addons.Auctionator, mock.addons.TomTom = true, true end
	ns.Options.Layout()
	local f = ns.Options.frame
	f:ClearAllPoints()
	f:SetParent(UIParent)
	f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 100, -60)
	f:SetWidth(620)
	f.bg:Show() -- (the game's options canvas is as dark)
	f:Show()
	ns.Options.ShowPage("main")
	if wants("options") then shot("options", f, 10) end
	ns.Options.ShowPage("game")
	if wants("gameoptions") then shot("gameoptions", f, 10) end
	if wants("gameoptions") then mock.addons.Auctionator, mock.addons.TomTom = nil, nil end
	ns.Options.ShowPage("advanced")
	if wants("advanced") then shot("advanced", f, 10) end
	f:Hide()
end
if wants("welcome") then
	local guide = db.guide
	db.guide = nil
	AzerothCapitalAppData = nil
	ns.Touch()
	tab("welcome", "today")
	db.guide = guide
end
if wants("folded") then
	T.Show()
	T.SetMini(true)
	shot("folded", T.frame, 30)
	T.SetMini(false)
	T.frame:Hide()
end

if #(db.errors or {}) > 0 then for _, e in ipairs(db.errors) do io.stderr:write("addon error: " .. tostring(e.m) .. "\n") end end
