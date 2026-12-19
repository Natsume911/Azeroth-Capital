-- Azeroth Capital — the character sheet for the app: gear with item level,
-- enchant and gems, talents and base stats. (The equipment slot of the
-- items on sale comes from the app's price source.)

local _, ns = ...

-- Equipment slots 1–19 (head … tabard), as GetInventoryItemLink numbers them.
local SLOTS = 19

-- item:ID:enchant:gem1:gem2:gem3:gem4:…
local function parseLink(link)
	if type(link) ~= "string" then return nil end
	local body = link:match("|Hitem:([%-%d:]+)") or link:match("^item:([%-%d:]+)")
	if not body then return nil end
	-- Empty fields keep their position.
	local parts, n = {}, 0
	for v in (body .. ":"):gmatch("([^:]*):") do
		n = n + 1
		parts[n] = tonumber(v)
	end
	local gems = {}
	for k = 3, 6 do
		if parts[k] and parts[k] > 0 then gems[#gems + 1] = parts[k] end
	end
	return parts[1], (parts[2] and parts[2] > 0) and parts[2] or nil, gems
end
ns.ParseItemLink = parseLink

-- ------------------------------------------------------------ item stats
-- Stats as the game computes them, random suffix included: the keys of
-- GetItemStats without ITEM_MOD_ and _SHORT (AGILITY, STAMINA, ARMOR…).
-- nil while the client has not loaded the item.

local function statsFunction()
	if C_Item and C_Item.GetItemStats then return C_Item.GetItemStats end
	return GetItemStats
end

function ns.ItemStats(link)
	local f = statsFunction()
	if not (f and type(link) == "string") then return nil end
	if C_Item and C_Item.GetItemInfo and not C_Item.GetItemInfo(link) then return nil end
	local ok, raw = pcall(f, link)
	if not ok or type(raw) ~= "table" then return nil end
	local out = {}
	for k, v in pairs(raw) do
		if type(k) == "string" and type(v) == "number" and v == v and v ~= 0 and not (issecretvalue and issecretvalue(v)) then
			local key = k:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", "")
			if key == "RESISTANCE0_NAME" then key = "ARMOR" end
			if #key <= 40 and key:match("^[A-Z0-9_]+$") then out[key] = v end
		end
	end
	return out
end

local function equipLocOf(link)
	if not (C_Item and C_Item.GetItemInfoInstant) then return nil end
	local _, _, _, loc = C_Item.GetItemInfoInstant(link)
	if type(loc) ~= "string" or loc == "" or loc == "INVTYPE_NON_EQUIP_IGNORE" or loc == "INVTYPE_BAG" or loc == "INVTYPE_AMMO" then return nil end
	return loc
end
ns.EquipLoc = equipLocOf

-- "<id>", or "<id>|of the Monkey" for a random suffix: what the link's name
-- adds to the plain item's name (English names, as the app's prices have).
function ns.StatsKey(link)
	local id = tonumber(link:match("item:(%d+)"))
	if not id then return nil end
	local shown = link:match("|h%[(.-)%]|h")
	local base = C_Item and C_Item.GetItemInfo and C_Item.GetItemInfo(id)
	if shown and type(base) == "string" and #shown > #base + 1 and shown:sub(1, #base + 1) == base .. " " then
		local suffix = shown:sub(#base + 2)
		if suffix:match("^of ") and #suffix <= 48 then return id .. "|" .. suffix end
	end
	return tostring(id)
end

local STATS_MAX = 3000
local statsCount

-- Keeps the stats of a piece of gear the game showed (worn, in the bags, in
-- a tooltip, at the auction house): the app compares upgrades with them.
function ns.LearnStats(link)
	if not (ns.db and type(link) == "string" and link:find("item:", 1, true)) or not equipLocOf(link) then return end
	local key = ns.StatsKey(link)
	local known = key and ns.db.itemStats and ns.db.itemStats[key]
	-- Seen today already: bags are read often.
	if known and ns.Now() - (tonumber(known.at) or 0) < 86400 then return end
	local s = key and ns.ItemStats(link)
	if not s then return end
	local cache = ns.db.itemStats
	if not cache then
		cache = {}
		ns.db.itemStats = cache
	end
	if not statsCount then
		statsCount = 0
		for _ in pairs(cache) do statsCount = statsCount + 1 end
	end
	if not cache[key] then
		statsCount = statsCount + 1
		-- Full: the oldest tenth goes.
		if statsCount > STATS_MAX then
			local list = {}
			for k, e in pairs(cache) do list[#list + 1] = { k, tonumber(e.at) or 0 } end
			table.sort(list, function(a, b) return a[2] < b[2] end)
			for i = 1, math.floor(#list / 10) do cache[list[i][1]] = nil end
			statsCount = #list - math.floor(#list / 10) + 1
		end
	end
	cache[key] = { at = ns.Now(), s = s }
end

-- The items the app asked about (on sale for this character's slots):
-- read now when loaded, else when the client has loaded them.
local wanting = {}
local function readWanted(id)
	if not equipLocOf("item:" .. id) then return false end
	local s = ns.ItemStats("item:" .. id)
	if not s then return false end
	ns.db.itemStats = ns.db.itemStats or {}
	ns.db.itemStats[tostring(id)] = { at = ns.Now(), s = s }
	wanting[id] = nil
	return true
end

function ns.ReadWantedStats()
	local d = ns.AppData()
	local guid = UnitGUID and UnitGUID("player")
	local mine = d and type(d.chars) == "table" and guid and d.chars[guid]
	local want = type(mine) == "table" and mine.want
	if type(want) ~= "table" then return 0 end
	local asked = 0
	for i, raw in ipairs(want) do
		if i > 200 then break end
		local id = tonumber(raw)
		if id and id > 0 and not (ns.db.itemStats and ns.db.itemStats[tostring(id)]) and not readWanted(id) then
			if C_Item and C_Item.RequestLoadItemDataByID then
				wanting[id] = true
				C_Item.RequestLoadItemDataByID(id)
				asked = asked + 1
			end
		end
	end
	return asked
end

ns.On("GET_ITEM_INFO_RECEIVED", function(_, id, ok)
	if id and wanting[id] and ok ~= false then ns.Safe(readWanted, id) end
end)

local function itemLevel(link)
	if C_Item and C_Item.GetDetailedItemLevelInfo then
		local level = C_Item.GetDetailedItemLevelInfo(link)
		if level and level > 0 then return level end
	end
	if C_Item and C_Item.GetItemInfo then
		local _, _, _, level = C_Item.GetItemInfo(link)
		return level
	end
	return nil
end

function ns.CaptureGear()
	local c = ns.Char()
	if not (c and GetInventoryItemLink) then return end
	local gear = {}
	for slot = 1, SLOTS do
		local link = GetInventoryItemLink("player", slot)
		local id, enchant, gems = parseLink(link)
		if id then
			local entry = { s = slot, i = id, l = itemLevel(link), e = enchant }
			if gems and #gems > 0 then entry.g = gems end
			if C_Item and C_Item.GetItemInfo then
				local _, _, quality = C_Item.GetItemInfo(link)
				entry.q = quality
			end
			-- The name as the link shows it (with its suffix): soulbound
			-- pieces are in no price catalogue, and the link always has it.
			local shown = link:match("|h%[(.-)%]|h")
			if shown and shown ~= "" then
				entry.n = shown:sub(1, 80)
			elseif C_Item and C_Item.GetItemInfo then
				local name = C_Item.GetItemInfo(link)
				if type(name) == "string" then entry.n = name:sub(1, 80) end
			end
			entry.st = ns.ItemStats(link)
			ns.LearnStats(link)
			gear[#gear + 1] = entry
		end
	end
	c.gear = gear
	ns.Seen(c, "gear")
end

local function spellName(id)
	if not id then return nil end
	if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
	if GetSpellInfo then return (GetSpellInfo(id)) end
	return nil
end

-- The named groups of a trait tree: on Forever the three Classic trees
-- (Balance, Feral Combat, Restoration…) are groups of one tree, as the
-- game's own talent frame shows them (C_Traits.GetGroupDisplayInfoByTreeID).
local function groupNames(treeIDs)
	local names, order = {}, {}
	if not C_Traits.GetGroupDisplayInfoByTreeID then return names, order end
	for _, treeID in ipairs(treeIDs) do
		local ok, infos = pcall(C_Traits.GetGroupDisplayInfoByTreeID, treeID)
		if ok and type(infos) == "table" then
			for _, g in ipairs(infos) do
				if g.groupID and type(g.displayName) == "string" and g.displayName ~= "" then
					names[g.groupID] = g.displayName
					order[g.groupID] = tonumber(g.orderIndex) or 0
				end
			end
		end
	end
	return names, order
end

-- Forever builds its Classic-style trees on the trait system: every node
-- with points, grouped by tree (the named group the node is in, else the
-- sub-tree when the client tells them apart).
local function traitTrees()
	if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits and C_Traits.GetConfigInfo) then return nil end
	local config = C_ClassTalents.GetActiveConfigID()
	local info = config and C_Traits.GetConfigInfo(config)
	if not (info and info.treeIDs) then return nil end
	local trees, byKey, free = {}, {}, nil
	local names, order = groupNames(info.treeIDs)
	for _, treeID in ipairs(info.treeIDs) do
		if C_Traits.GetTreeCurrencyInfo and free == nil then
			local currency = C_Traits.GetTreeCurrencyInfo(config, treeID, false)
			if type(currency) == "table" and currency[1] then free = currency[1].quantity end
		end
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local node = C_Traits.GetNodeInfo(config, nodeID)
			local rank = node and (node.activeRank or node.ranksPurchased or 0) or 0
			if rank > 0 and node.activeEntry then
				local entry = C_Traits.GetEntryInfo(config, node.activeEntry.entryID)
				local def = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
				local name = def and (def.overrideName or spellName(def.spellID))
				local key, groupName
				for _, g in ipairs(node.groupIDs or {}) do
					if names[g] then
						key, groupName = "g" .. g, names[g]
						break
					end
				end
				key = key or node.subTreeID or treeID
				local tree = byKey[key]
				if not tree then
					local sub = not groupName and node.subTreeID and C_Traits.GetSubTreeInfo and C_Traits.GetSubTreeInfo(config, node.subTreeID)
					tree = { n = groupName or (sub and sub.name) or ns.T("Talenti", "Talents"), p = 0, t = {}, o = groupName and order[tonumber(key:match("%d+"))] or nil }
					byKey[key] = tree
					trees[#trees + 1] = tree
				end
				tree.p = tree.p + rank
				tree.t[#tree.t + 1] = { n = name or ("#" .. nodeID), r = rank, m = node.maxRanks or rank }
			end
		end
	end
	-- In the game's order (left to right on the talent frame).
	table.sort(trees, function(a, b) return (a.o or 99) < (b.o or 99) end)
	for _, t in ipairs(trees) do t.o = nil end
	return trees, free
end

-- The specialization's name, when the client has specializations.
function ns.SpecName()
	if GetSpecialization and GetSpecializationInfo then
		local index = GetSpecialization()
		if index then
			local _, name = GetSpecializationInfo(index)
			if type(name) == "string" and name ~= "" then return name end
		end
	end
	return nil
end

-- How the trait trees are laid out, for the self-test: lets the app split
-- Forever's talents into their three trees once the shape is known.
function ns.TalentShape()
	if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits and C_Traits.GetConfigInfo) then return nil end
	local config = C_ClassTalents.GetActiveConfigID()
	local info = config and C_Traits.GetConfigInfo(config)
	if not (info and info.treeIDs) then return nil end
	local nodes, taken, subs, minX, maxX = 0, 0, {}, nil, nil
	local keys = {}
	for _, treeID in ipairs(info.treeIDs) do
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local node = C_Traits.GetNodeInfo(config, nodeID)
			if node then
				nodes = nodes + 1
				if (node.activeRank or 0) > 0 then taken = taken + 1 end
				if node.subTreeID then subs[node.subTreeID] = true end
				if node.posX then
					minX = math.min(minX or node.posX, node.posX)
					maxX = math.max(maxX or node.posX, node.posX)
				end
				if nodes == 1 then for k in pairs(node) do keys[#keys + 1] = k end end
			end
		end
	end
	local nsub = 0
	for _ in pairs(subs) do nsub = nsub + 1 end
	table.sort(keys)
	local names = groupNames(info.treeIDs)
	local groups = {}
	for _, n in pairs(names) do groups[#groups + 1] = n end
	table.sort(groups)
	return string.format("talents: config type %s, trees %d, nodes %d (%d taken), subtrees %d, groups %s, x %s..%s, spec %s, node keys %s",
		tostring(info.type), #info.treeIDs, nodes, taken, nsub, #groups > 0 and table.concat(groups, "/") or "none",
		tostring(minX), tostring(maxX), tostring(ns.SpecName()), table.concat(keys, ","):sub(1, 160))
end

-- Talent trees: points per tree and the talents taken, plus unspent points.
-- The classic functions when the client has them, else the trait system.
function ns.CaptureTalents()
	local c = ns.Char()
	if not c then return end
	if not (GetNumTalentTabs and GetTalentTabInfo and (GetNumTalentTabs() or 0) > 0) then
		local trees, free = traitTrees()
		if trees and #trees > 0 then
			c.talents, c.freeTalents = trees, free
			c.spec = ns.SpecName()
			ns.Seen(c, "talents")
		end
		return
	end
	local trees = {}
	for tab = 1, (GetNumTalentTabs() or 0) do
		local name, _, spent = GetTalentTabInfo(tab)
		-- Newer clients return (id, name, description, icon, spent, …).
		if type(name) == "number" then
			local _, tabName, _, _, points = GetTalentTabInfo(tab)
			name, spent = tabName, points
		end
		local taken = {}
		for t = 1, (GetNumTalents and GetNumTalents(tab) or 0) do
			local tname, _, tier, column, rank, maxRank = GetTalentInfo(tab, t)
			if tname and (rank or 0) > 0 then
				taken[#taken + 1] = { n = tname, r = rank, m = maxRank, y = tier, x = column }
			end
		end
		trees[#trees + 1] = { n = name, p = spent or 0, t = taken }
	end
	if #trees == 0 then return end
	c.talents = trees
	c.spec = ns.SpecName and ns.SpecName() or nil
	c.freeTalents = UnitCharacterPoints and UnitCharacterPoints("player") or nil
	ns.Seen(c, "talents")
end

local STAT_KEYS = { "str", "agi", "sta", "int", "spi" }

-- Read out of combat: in a fight the stats carry its buffs, and the client
-- may keep them secret. A secret value is never added up or kept.
function ns.CaptureStats()
	local c = ns.Char()
	if not (c and UnitStat) or ns.InCombat() then return end
	local s = {}
	for k, key in ipairs(STAT_KEYS) do
		local _, effective = UnitStat("player", k)
		s[key] = effective
	end
	if UnitArmor then
		local _, armor = UnitArmor("player")
		s.armor = armor
	end
	if UnitAttackPower then
		local base, pos, neg = UnitAttackPower("player")
		if not (ns.Secret(base) or ns.Secret(pos) or ns.Secret(neg)) then
			s.ap = (tonumber(base) or 0) + (tonumber(pos) or 0) + (tonumber(neg) or 0)
		end
	end
	if GetCritChance then s.crit = GetCritChance() end
	if GetSpellCritChance then s.spellCrit = GetSpellCritChance(2) end
	if GetHitModifier then s.hit = GetHitModifier() end
	if GetSpellBonusDamage then s.spellPower = GetSpellBonusDamage(2) end
	if GetSpellBonusHealing then s.healing = GetSpellBonusHealing() end
	if UnitHealthMax then s.health = UnitHealthMax("player") end
	if UnitPowerMax then s.mana = UnitPowerMax("player", 0) end
	-- Values the client keeps secret from addons are left out.
	for k, v in pairs(s) do
		if type(v) ~= "number" or ns.Secret(v) then s[k] = nil end
	end
	c.stats = s
	ns.Seen(c, "stats")
end

-- ------------------------------------------------------------ gear fit
-- How a piece compares with what this character wears in its slot, in the
-- app's points for the character's role (exported with its lists).

local FIT_SLOTS = {
	INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 },
	INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
	INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 },
	INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16 }, INVTYPE_2HWEAPON = { 16 },
	INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 },
	INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 },
	INVTYPE_RELIC = { 18 },
}
-- The app's points per unit of each stat (ratings already per rating
-- point, for this character's level).
local function points(stats, w)
	local total = 0
	for k, v in pairs(stats) do
		local wk = tonumber(w[k])
		if wk then total = total + wk * v end
	end
	return total
end

local function weights()
	local d = ns.AppData()
	local guid = UnitGUID and UnitGUID("player")
	local mine = d and type(d.chars) == "table" and guid and d.chars[guid]
	local w = type(mine) == "table" and mine.w
	if type(w) ~= "table" or next(w) == nil then return nil end
	return w, mine.role
end

-- Heaviest armor each class wears (cloth 1, leather 2, mail 3, plate 4):
-- hunters and shamans learn mail, warriors and paladins plate, at 40.
local ARMOR = {
	WARRIOR = { 3, 4 }, PALADIN = { 3, 4 }, HUNTER = { 2, 3 }, SHAMAN = { 2, 3 },
	ROGUE = { 2, 2 }, DRUID = { 2, 2 }, MAGE = { 1, 1 }, PRIEST = { 1, 1 }, WARLOCK = { 1, 1 },
}
local SHIELDS = { WARRIOR = true, PALADIN = true, SHAMAN = true }

-- False for armor this character cannot wear (too heavy, or a shield it
-- cannot use): no points for it.
local function canWear(link)
	if not (C_Item and C_Item.GetItemInfoInstant and UnitClass) then return true end
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(link)
	if classID ~= 4 then return true end
	local _, class = UnitClass("player")
	local limits = ARMOR[class]
	if subclassID == 6 then return SHIELDS[class] == true end
	if not limits or not subclassID or subclassID < 1 or subclassID > 4 then return true end
	local level = UnitLevel and UnitLevel("player") or 60
	return subclassID <= (level >= 40 and limits[2] or limits[1])
end
ns.CanWear = canWear

-- gain (points over the worn piece), the changes that count most, the role.
-- nil when the app sent no weights, the item is no gear, not loaded yet, or
-- armor the class cannot wear.
-- Whether an item has an effect its stats do not tell (a use, a chance on
-- hit): the points cannot value it, and the tooltip says so.
local function hasEffect(link)
	local f = (C_Item and C_Item.GetItemSpell) or GetItemSpell
	if not (f and link) then return false end
	local ok, name = pcall(f, link)
	return ok and name ~= nil
end

-- The points a piece gives against the one worn in its slot, the stats
-- that change (largest first), the role, and whether either piece has an
-- effect the points leave out.
function ns.Fit(link)
	local w, role = weights()
	if not w or type(link) ~= "string" or not canWear(link) then return nil end
	local loc = equipLocOf(link)
	local slots = loc and FIT_SLOTS[loc]
	local new = slots and ns.ItemStats(link)
	if not new then return nil end
	-- One-hand weapons can also go in the off hand when it holds a weapon.
	if loc == "INVTYPE_WEAPON" then
		local off = GetInventoryItemLink and GetInventoryItemLink("player", 17)
		local offLoc = off and equipLocOf(off)
		if offLoc == "INVTYPE_WEAPON" or offLoc == "INVTYPE_WEAPONOFFHAND" then slots = { 16, 17 } end
	end
	local worst, worstStats, worstLink
	for _, slot in ipairs(slots) do
		local worn = GetInventoryItemLink and GetInventoryItemLink("player", slot)
		local stats = worn and ns.ItemStats(worn) or {}
		-- A two-hander replaces both hands.
		if loc == "INVTYPE_2HWEAPON" then
			local off = GetInventoryItemLink and GetInventoryItemLink("player", 17)
			for k, v in pairs(off and ns.ItemStats(off) or {}) do stats[k] = (stats[k] or 0) + v end
		end
		local p = points(stats, w)
		if not worst or p < worst then worst, worstStats, worstLink = p, stats, worn end
	end
	if worstLink and worstLink == link then return nil end
	local changes = {}
	local keys = {}
	for k in pairs(new) do keys[k] = true end
	for k in pairs(worstStats) do keys[k] = true end
	for k in pairs(keys) do
		local delta = (new[k] or 0) - (worstStats[k] or 0)
		local p = points({ [k] = delta }, w)
		if delta ~= 0 and p ~= 0 then changes[#changes + 1] = { k = k, d = delta, p = p } end
	end
	table.sort(changes, function(a, b) return math.abs(a.p) > math.abs(b.p) end)
	return points(new, w) - worst, changes, role, hasEffect(link) or hasEffect(worstLink)
end

local function captureAll()
	ns.CaptureGear()
	ns.CaptureTalents()
	ns.CaptureStats()
	ns.ReadWantedStats()
end

-- Three seconds after login, one reading a frame at most (ns.Later).
local function captureLater()
	if not ns.Later then return ns.Safe(captureAll) end
	ns.Later("capture", function(pause)
		for _, f in ipairs({ ns.CaptureGear, ns.CaptureTalents, ns.CaptureStats, ns.ReadWantedStats }) do
			ns.Safe(f)
			pause()
		end
	end)
end
ns.On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.After then
		C_Timer.After(3, captureLater)
	else
		ns.Safe(captureAll)
	end
end)
ns.On("PLAYER_EQUIPMENT_CHANGED", function()
	ns.Debounce("gear", 1, function()
		ns.CaptureGear()
		ns.CaptureStats()
	end)
end)
ns.On("CHARACTER_POINTS_CHANGED", function() ns.Debounce("talents", 1, ns.CaptureTalents) end)
ns.On("PLAYER_LEVEL_UP", function() ns.Debounce("stats", 2, function() ns.CaptureStats() ns.CaptureTalents() end) end)
-- Last chance before the client writes SavedVariables.
ns.On("PLAYER_LOGOUT", function()
	ns.CaptureStats()
	ns.CaptureGear()
end)
