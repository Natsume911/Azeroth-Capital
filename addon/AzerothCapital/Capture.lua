-- Azeroth Capital — capture of the player's own data.
-- Every section records when it was last observed: the bank, the mailbox
-- and the auction house can only be read while their window is open.

local _, ns = ...

local MAX_INVOICES = 1000
local AH_MAIL_DAYS = 30 -- auction house mail expires after 30 days

-- ------------------------------------------------------------ containers

local function readContainers(bagIDs)
	local out = {}
	if not (C_Container and C_Container.GetContainerNumSlots) then return out, 0 end
	local slots = 0
	for _, bag in ipairs(bagIDs) do
		local n = C_Container.GetContainerNumSlots(bag) or 0
		slots = slots + n
		for slot = 1, n do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID then
				if ns.NoteItem then ns.NoteItem(info.itemID) end
				local entry = { i = info.itemID, n = info.stackCount or 1 }
				if info.isBound then entry.b = true end
				local v = ns.VariantFromLink(info.hyperlink)
				if v ~= "" then entry.v = v end
				out[#out + 1] = entry
				-- Gear in the bags: its stats for the app's comparisons.
				if ns.LearnStats and info.hyperlink then ns.LearnStats(info.hyperlink) end
			end
		end
	end
	return out, slots
end

-- What was read, or the list kept when it says the same: a new list is a
-- change for all that is worked out from it (Core.lua look), and the client
-- says the bags changed also when nothing came or went.
local function unchanged(kept, items)
	if type(kept) ~= "table" or #kept ~= #items then return items end
	for k, e in ipairs(items) do
		local was = kept[k]
		if type(was) ~= "table" or was.i ~= e.i or was.n ~= e.n or was.b ~= e.b or was.v ~= e.v then return items end
	end
	return kept
end

local function bagIDs()
	local ids = { 0, 1, 2, 3, 4 }
	if Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag then
		ids[#ids + 1] = Enum.BagIndex.ReagentBag
	end
	return ids
end

local function bankIDs()
	local ids = {}
	local seen = {}
	if Enum and Enum.BagIndex then
		for i = 1, 9 do
			local id = Enum.BagIndex["CharacterBankTab_" .. i]
			if id and not seen[id] then
				ids[#ids + 1] = id
				seen[id] = true
			end
		end
		local legacy = Enum.BagIndex.Bank
		if legacy and not seen[legacy] then ids[#ids + 1] = legacy end
	end
	if #ids == 0 then ids = { -1, 6, 7, 8, 9, 10, 11, 12, 13, 14 } end
	return ids
end
ns.BagIDs, ns.BankIDs = bagIDs, bankIDs

-- Gold over time, for "gold earned today": one point when the amount
-- changes, at most every 10 minutes (and always at login), last 300 kept.
local MONEY_STEP, MONEY_POINTS = 600, 300
function ns.LogMoney(c, force)
	local money = GetMoney()
	c.moneyLog = c.moneyLog or {}
	local log = c.moneyLog
	local last = log[#log]
	local now = ns.Now()
	if last and last[2] == money and not force then return end
	if last and not force and now - last[1] < MONEY_STEP then
		last[2] = money -- same window: keep the latest amount
		return
	end
	log[#log + 1] = { now, money }
	while #log > MONEY_POINTS do table.remove(log, 1) end
end

function ns.CaptureBags()
	local c = ns.Char()
	if not c then return end
	c.bags = unchanged(c.bags, (readContainers(bagIDs())))
	c.money = GetMoney()
	ns.LogMoney(c)
	ns.Seen(c, "bags")
	ns.Seen(c, "money")
end

local bankOpen = false
function ns.CaptureBank()
	if not bankOpen then return end
	local c = ns.Char()
	if not c then return end
	local items, slots = readContainers(bankIDs())
	if slots > 0 then
		c.bank = unchanged(c.bank, items)
		ns.Seen(c, "bank")
	end
end

-- What was read a moment after the event that said so changed what the
-- pages rest on: what was worked out in between knew nothing of it, and
-- what is on screen is drawn again.
local function captured()
	ns.Moved()
	local T, U = ns.Terminal, ns.Hud
	if T and T.frame and T.frame:IsShown() then ns.Debounce("terminal", 0.5, T.Redraw) end
	if U and U.Soon then U.Soon() end
end

function ns.CaptureEquipment()
	local c = ns.Char()
	if not c or not GetInventoryItemID then return end
	local out = {}
	for slot = 1, 19 do
		local id = GetInventoryItemID("player", slot)
		if id then
			local entry = { i = id, n = 1, b = true }
			local v = ns.VariantFromLink(GetInventoryItemLink and GetInventoryItemLink("player", slot))
			if v ~= "" then entry.v = v end
			out[#out + 1] = entry
		end
	end
	c.equipped = out
	ns.Seen(c, "equipped")
	captured()
end

-- ---------------------------------------------------- currencies and rep

local FAVOR_CURRENCY = 3402        -- Merchant's Favor
local COMMERCE_FACTIONS = { 2586, 2587 } -- Azeroth Commerce Authority / Durotar Supply and Logistics

function ns.CaptureCurrencies()
	local c = ns.Char()
	if not c then return end
	local list = {}
	if C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo then
		local info = C_CurrencyInfo.GetCurrencyInfo(FAVOR_CURRENCY)
		if info and info.name then
			list[#list + 1] = { id = FAVOR_CURRENCY, name = info.name, n = info.quantity or 0 }
		end
	end
	c.currencies = list
	local reps = {}
	if C_Reputation and C_Reputation.GetFactionDataByID then
		for _, id in ipairs(COMMERCE_FACTIONS) do
			local f = C_Reputation.GetFactionDataByID(id)
			if f and f.name then
				local low = f.currentReactionThreshold or 0
				local high = f.nextReactionThreshold or low
				reps[#reps + 1] = {
					id = id,
					name = f.name,
					reaction = f.reaction or 0,
					value = (f.currentStanding or 0) - low,
					max = high - low,
				}
			end
		end
	end
	c.reputations = reps
	ns.Seen(c, "currencies")
end

-- ----------------------------------------------------------- professions

function ns.CaptureProfessionLevels()
	local c = ns.Char()
	if not c or not GetProfessions then return end
	local out, count = {}, 0
	for _, index in pairs({ GetProfessions() }) do
		if index then
			count = count + 1
			local name, _, rank, maxRank = GetProfessionInfo(index)
			-- (`off`: the player does not raise it, Leveling.lua L.Off; at 300
			-- there is nothing left to raise.)
			local slug = name and ns.ProfessionSlug and ns.ProfessionSlug(name)
			local off = slug and type(c.levelOff) == "table" and c.levelOff[slug] == true or nil
			if off and (rank or 0) >= 300 then off, c.levelOff[slug] = nil, nil end
			if name then out[#out + 1] = { name = name, rank = rank or 0, max = maxRank or 0, off = off } end
		end
	end
	c.professions = out
	ns.Seen(c, "professions")
	-- The recipes of a profession the character has left (leatherworking
	-- for herbalism) are no longer known: the list the profession windows
	-- fill only grows, and the plans would go on listing them. Only when the
	-- game named every profession and each is one the addon can read.
	local held = count > 0 and #out == count and ns.ProfessionSlug and {} or nil
	for _, p in ipairs(held and out or {}) do
		local slug = ns.ProfessionSlug(p.name)
		if not slug then held = nil break end
		held[slug] = true
	end
	if held and ns.Follow then ns.Follow.Keep(held) end
	if held and type(c.recipes) == "table" then
		local schematics = type(ns.db.schematics) == "table" and ns.db.schematics or {}
		local effects = type(ns.db.effects) == "table" and ns.db.effects or {}
		for id in pairs(c.recipes) do
			local known = schematics[id] or effects[id]
			local slug = type(known) == "table" and ns.ProfessionSlug(known.prof)
			if slug and not held[slug] then
				c.recipes[id] = nil
				if type(c.cooldowns) == "table" then c.cooldowns[id] = nil end
			end
		end
		-- Recipes learned with the profession window closed (a trainer, a
		-- book): the game says which recipe spells the character knows.
		-- Only ever added here: what it leaves out may be a spell it does
		-- not report, and a recipe goes only with its profession.
		if IsPlayerSpell then
			local unlearned = type(ns.db.unlearned) == "table" and ns.db.unlearned or {}
			for _, catalogue in ipairs({ schematics, effects, unlearned }) do
				for id, s in pairs(catalogue) do
					local slug = type(s) == "table" and ns.ProfessionSlug(s.prof)
					if slug and held[slug] and not c.recipes[id] then
						local ok, knows = pcall(IsPlayerSpell, id)
						if ok and knows then c.recipes[id] = true end
					end
				end
			end
		end
	end
end

-- Reads the open profession window: which recipes the character knows and
-- the schematic of each known recipe (product, yield, reagents). This is
-- the first-party recipe catalogue the desktop app plans with.
-- What a recipe makes and from what, as the game's schematic tells it
-- (nil when it has no product or no fixed reagents).
-- Second value: for a recipe that makes no item (an enchantment), its
-- name and reagents alone; the path to 300 counts those too.
local function schematicOf(T, id, name, profession)
	local s = T.GetRecipeSchematic(id, false)
	if not s then return nil end
	local reagents = {}
	for _, slot in ipairs(s.reagentSlotSchematics or {}) do
		local basic = (slot.reagentType == nil) or (Enum and Enum.CraftingReagentType and slot.reagentType == Enum.CraftingReagentType.Basic) or slot.required
		local first = slot.reagents and slot.reagents[1]
		if basic and first and first.itemID and (slot.quantityRequired or 0) > 0 then
			reagents[#reagents + 1] = { first.itemID, slot.quantityRequired }
		end
	end
	if #reagents == 0 then return nil end
	if not s.outputItemID then return nil, { name = name, prof = profession, r = reagents } end
	return { name = name, prof = profession, out = s.outputItemID, min = s.quantityMin or 1, max = s.quantityMax or s.quantityMin or 1, r = reagents }
end
ns.SchematicOf = schematicOf

-- Recipes not learned yet are kept up to this many (every profession's).
local MAX_UNLEARNED = 2000
local function unlearnedCount()
	local n = 0
	for _ in pairs(ns.db.unlearned or {}) do n = n + 1 end
	return n
end

-- Recipes that make no item, learned or not (every profession's).
local MAX_EFFECTS = 600
local function keepEffect(id, effect)
	if not effect then return false end
	ns.db.effects = type(ns.db.effects) == "table" and ns.db.effects or {}
	if ns.db.effects[id] then return false end
	local n = 0
	for _ in pairs(ns.db.effects) do n = n + 1 end
	if n >= MAX_EFFECTS then return false end
	ns.db.effects[id] = effect
	return true
end

-- The tools each recipe asks for (a rod, a spanner), read once a session
-- per recipe where the client tells them, kept on its record.
local toolsRead = {}
local function noteTools(id)
	if toolsRead[id] or not (ns.CraftQueue and ns.CraftQueue.ReadTools) then return end
	toolsRead[id] = true
	local tools = ns.CraftQueue.ReadTools(id)
	if not tools then return end
	local rec = ns.CraftQueue.Record(id)
	if type(rec) ~= "table" then return end
	rec.tools = #tools > 0 and tools or nil
end

-- A hotfix changes a recipe's materials with no new client (11 December
-- 2026: a third fewer herbs in the flasks), and a record is written once:
-- each is read again once a session, where the game answers for it, and
-- corrected in place. What the client does not tell in full (no item made
-- where there was one) leaves the record as it is.
local readAgain = {}
local function again(T, id, rec)
	local ok, made, effect = pcall(schematicOf, T, id, rec.name, rec.prof)
	local new = ok and (rec.out and made or not rec.out and not made and effect) or nil
	if not new then return false end
	readAgain[id] = true
	local same = rec.out == new.out and rec.min == new.min and rec.max == new.max and type(rec.r) == "table" and #rec.r == #new.r
	for i = 1, same and #new.r or 0 do
		local was = rec.r[i]
		if type(was) ~= "table" or was[1] ~= new.r[i][1] or was[2] ~= new.r[i][2] then same = false break end
	end
	if same then return false end
	rec.out, rec.min, rec.max, rec.r = new.out, new.min, new.max, new.r
	return true
end

-- The plans, the path and the lists of recipes are worked out again.
local function materialsMoved()
	captured()
	if ns.Planner and ns.Planner.Listed then ns.Planner.Listed() end
end

-- Every record kept, at the login, a few a frame (the game answers for a
-- recipe with its window closed; one that does not is read when the window
-- opens: ns.CaptureRecipes).
function ns.ReadRecipesAgain(pause)
	local T = C_TradeSkillUI
	if not (T and T.GetRecipeSchematic and ns.db) then return end
	local changed, n = false, 0
	for _, set in ipairs({ "schematics", "effects", "unlearned" }) do
		local ids = {}
		for id in pairs(type(ns.db[set]) == "table" and ns.db[set] or {}) do ids[#ids + 1] = id end
		for _, id in ipairs(ids) do
			local rec = ns.db[set] and ns.db[set][id]
			if type(rec) == "table" and not readAgain[id] and again(T, id, rec) then changed = true end
			n = n + 1
			if pause and n % 20 == 0 then pause() end
		end
	end
	if changed then materialsMoved() end
end
ns.On("PLAYER_LOGIN", function() if ns.Later then ns.Later("later", ns.ReadRecipesAgain) end end)

-- Whether the profession window shows somebody else's: another player's
-- (a link in the chat), the guild's, an NPC's.
function ns.OthersProfession()
	local T = C_TradeSkillUI
	if not T then return false end
	return (T.IsTradeSkillLinked and T.IsTradeSkillLinked()) or (T.IsTradeSkillGuild and T.IsTradeSkillGuild())
		or (T.IsNPCCrafting and T.IsNPCCrafting()) or false
end

-- The game's facts of the profession whose window is open (its name, the
-- skill of this very moment and its cap), when it is the character's own.
function ns.OpenProfession()
	local T = C_TradeSkillUI
	local info = T and T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
	if type(info) ~= "table" or ns.OthersProfession() then return nil end
	return info
end

function ns.CaptureRecipes()
	local T = C_TradeSkillUI
	if not (T and T.GetAllRecipeIDs and T.GetRecipeInfo) or ns.OthersProfession() then return end
	local c = ns.Char()
	if not c then return end
	c.recipes = c.recipes or {}
	local profession
	if T.GetBaseProfessionInfo then
		local info = T.GetBaseProfessionInfo()
		profession = info and info.professionName
	end
	local learned = 0
	local now = ns.Now()
	-- Whether the list of recipes or what the character knows changed: the
	-- path to 300 is then worked out again.
	local changed, waits = false, false
	local effects = type(ns.db.effects) == "table" and ns.db.effects or {}
	for _, id in ipairs(T.GetAllRecipeIDs() or {}) do
		local info = T.GetRecipeInfo(id)
		if info then
			if info.learned then
				if not c.recipes[id] then changed = true end
				c.recipes[id] = true
				learned = learned + 1
				-- Cooldowns (transmutes, Mooncloth…): when the recipe is
				-- ready again. A recipe seen on cooldown and now at 0 is ready.
				-- One seen starting again after it was ready: the time the
				-- game gives is its length (`cdlen`, the longest kept, to the
				-- minute), read instead of a table of names.
				if T.GetRecipeCooldown then
					local cd = T.GetRecipeCooldown(id)
					if type(cd) == "number" and cd > 0 then
						c.cooldowns = c.cooldowns or {}
						local was = c.cooldowns[id]
						if was and was <= now then
							ns.db.cdlen = type(ns.db.cdlen) == "table" and ns.db.cdlen or {}
							local length = math.ceil(cd / 60) * 60
							if length > (tonumber(ns.db.cdlen[id]) or 0) then ns.db.cdlen[id] = length end
						end
						c.cooldowns[id] = now + math.floor(cd)
						waits = waits or not was or was <= now
					elseif c.cooldowns and c.cooldowns[id] and c.cooldowns[id] > now then
						c.cooldowns[id] = now
						waits = true
					end
				end
				if T.GetRecipeSchematic and not ns.db.schematics[id] and not effects[id] then
					local sch, effect = schematicOf(T, id, info.name, profession)
					ns.db.schematics[id] = sch
					if sch or keepEffect(id, effect) then changed, readAgain[id] = true, true end
					effects = ns.db.effects or effects
				end
				if ns.db.unlearned then ns.db.unlearned[id] = nil end
			else
				if c.recipes[id] then changed = true end
				c.recipes[id] = nil
				-- A recipe the window lists but this character has not
				-- learned: its reagents are kept too, so the item that
				-- teaches it can be valued before it is bought.
				if T.GetRecipeSchematic and not ns.db.schematics[id] and not effects[id] and not (ns.db.unlearned and ns.db.unlearned[id]) and unlearnedCount() < MAX_UNLEARNED then
					local sch, effect = schematicOf(T, id, info.name, profession)
					if sch then
						ns.db.unlearned = ns.db.unlearned or {}
						ns.db.unlearned[id] = sch
						changed, readAgain[id] = true, true
					elseif keepEffect(id, effect) then
						changed, readAgain[id] = true, true
						effects = ns.db.effects or effects
					end
				end
			end
			local kept = ns.db.schematics[id] or effects[id] or (ns.db.unlearned and ns.db.unlearned[id])
			if T.GetRecipeSchematic and type(kept) == "table" and not readAgain[id] then
				if again(T, id, kept) then changed = true end
				readAgain[id] = true -- asked with its window open: once
			end
			noteTools(id)
		end
	end
	if learned > 0 then ns.Seen(c, "recipes") end
	if changed or waits then captured() end
	if changed and ns.Planner and ns.Planner.Listed then ns.Planner.Listed() end
end

-- ------------------------------------------------------------------ mail

local mailOpen, mailUnread = false, false

-- Which letters are kept already. A letter is known by what it says (sale
-- or purchase, item, units, gold) and by when it came, to the second: ten
-- lots sold at one price in one hour are ten letters, also when the
-- mailbox was emptied between the first and the others.
local LETTER = { SLACK = 10 } -- seconds two reads of one letter may differ by
-- { [days left] = when first read }, of the letters of the last read: the
-- client may give the same days left as long as the mailbox stays open.
LETTER.read = {}
-- { [record] = true }: a letter taken while the mailbox held more than it
-- showed. It stands for none of those that come in its place (a buyer who
-- took ten lots at once leaves ten letters of one second).
LETTER.gone, LETTER.shown = {}, {}

-- Auction mail lives 30 days: received ≈ then − (30 − daysLeft) days.
function LETTER.At(daysLeft, reads)
	local left = tonumber(daysLeft) or AH_MAIL_DAYS
	local read = LETTER.read[left] or ns.Now()
	reads[left] = read
	return read - math.floor((AH_MAIL_DAYS - left) * 86400)
end

-- A record's place among those that say the same: `body` its words, `at`
-- when it came, `who` the record itself.
function LETTER.Add(rows, body, at, who)
	rows[body] = rows[body] or {}
	table.insert(rows[body], { at = tonumber(at) or 0, who = who })
end

-- The record a letter is, of those that say the same and that no other
-- letter of this read is: the nearest within a few seconds. One kept by an
-- earlier version (before `since`): of the same hour.
function LETTER.Match(rows, body, at, since)
	local best, gap
	for _, r in ipairs(rows[body] or {}) do
		local d = math.abs(r.at - at)
		if not r.used and not LETTER.gone[r.who] and d <= LETTER.SLACK and (not gap or d < gap) then best, gap = r, d end
	end
	if not best then
		for _, r in ipairs(rows[body] or {}) do
			if not best and not r.used and r.at < since and math.floor(r.at / 3600) == math.floor(at / 3600) then best = r end
		end
	end
	if best then
		best.used = true
		LETTER.now[best.who] = true
	end
	return best ~= nil
end

-- The first copy number free for a key.
function LETTER.Copy(taken, key)
	local k = 1
	while taken[key .. "#" .. k] do k = k + 1 end
	return key .. "#" .. k
end

local function invoiceBody(e)
	-- The empty fifth field once held the other player's name: it is never
	-- kept (the copy number tells identical letters apart).
	return table.concat({ e.kind or "", e.item or "", tostring(e.n or 1), tostring(e.amount), "" }, "|")
end

-- With the hour it came, as the app's database is keyed.
local function invoiceKey(e) return invoiceBody(e) .. "|" .. tostring(math.floor((tonumber(e.at) or 0) / 3600)) end

-- Saves written by earlier versions kept the name of the buyer or seller
-- of each invoice, and in its id: both go, once, at the first start after
-- the update. The ids lose the name and the copies of one key are
-- numbered again in order, as the app keys them (so nothing is counted
-- twice).
function ns.ForgetNames(db)
	for _, c in pairs(db.characters or {}) do
		if type(c) == "table" and type(c.invoices) == "table" then
			local copies = {}
			for _, e in ipairs(c.invoices) do
				if type(e) == "table" then
					e.who = nil
					local id = type(e.id) == "string" and e.id or nil
					local body = id and id:match("^(.*)#%d+$")
					local rest, hour
					if body then rest, hour = body:match("^(.*)|[^|]*|(%-?%d+)$") end
					if rest then
						local base = rest .. "||" .. hour
						copies[base] = (copies[base] or 0) + 1
						e.id = base .. "#" .. copies[base]
					end
				end
			end
		end
	end
	db.noNames = true
end

-- The number of the item a letter names. The client answers by name only
-- for goods it has at hand, and those just sold are gone from the bags:
-- then by the names of what the character deals in (its posts, its
-- auctions, what it holds and what it makes). nil: none of them, or two of
-- that name.
local function namesOf(c)
	local out, seen = {}, {}
	local get = C_Item and C_Item.GetItemNameByID
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local function add(id, ask)
		id = tonumber(id)
		if not id or seen[id] then return end
		seen[id] = true
		local name = get and get(id) or info and (info(id)) or nil
		if type(name) == "string" and name ~= "" then
			if out[name] == nil then out[name] = id elseif out[name] ~= id then out[name] = false end
		elseif ask and ns.RequestItem then
			ns.RequestItem(id) -- (Known at the next read of the mailbox.)
		end
	end
	for _, p in ipairs(ns.Auctions and type(c.posts) == "table" and ns.Auctions.Posts(c) or {}) do add(p.item, true) end
	for _, place in ipairs({ "auctions", "bags", "bank", "mail" }) do
		for _, h in ipairs(type(c[place]) == "table" and c[place] or {}) do add(type(h) == "table" and h.i) end
	end
	local made = ns.db and type(ns.db.schematics) == "table" and ns.db.schematics or {}
	for spell in pairs(type(c.recipes) == "table" and c.recipes or {}) do add(type(made[spell]) == "table" and made[spell].out) end
	return out
end

local function itemNamed(name, c, names)
	local id = type(name) == "string" and name ~= "" and C_Item and C_Item.GetItemInfoInstant and C_Item.GetItemInfoInstant(name)
	if type(id) == "number" then return id end
	if not names.by then names.by = namesOf(c) end
	return names.by[name] or nil
end

-- The letters kept without their item's number (the client did not know
-- the name when they were read) get it as soon as something says it: the
-- sales of an item count together, and an auction its letter says sold is
-- no longer counted as on sale (LETTER_END: older ones have run out).
local LETTER_END = 26 * 3600
local function nameInvoices(c, names)
	local tried, found = {}, false
	for _, e in ipairs(c.invoices) do
		if type(e) == "table" and not tonumber(e.itemId) and type(e.item) == "string" and e.item ~= "" then
			if tried[e.item] == nil then tried[e.item] = itemNamed(e.item, c, names) or false end
			local id = tried[e.item]
			if id then
				e.itemId, found = id, true
				local at, n = tonumber(e.at) or 0, tonumber(e.n) or 0
				if e.kind == "sale" and n > 0 and at >= ns.Now() - LETTER_END and ns.Auctions then
					ns.Auctions.RecordEnd(0, id, n, "s", "m", at, math.floor(((tonumber(e.amount) or 0) + (tonumber(e.cut) or 0)) / n + 0.5))
				end
			end
		end
	end
	if found and ns.OwnSalesChanged then ns.OwnSalesChanged() end
	return found
end

function ns.CaptureMail()
	if not mailOpen then return end
	local c = ns.Char()
	if not c or not GetInboxNumItems then return end
	local holdings, money = {}, 0
	-- The sale letters whose gold is still to take (Auctions.lua A.Waiting).
	local sales = { n = 0, gold = 0 }
	c.invoices = c.invoices or {}
	local names = {}
	nameInvoices(c, names)
	-- Identical letters are counted apart: the k-th of its hour gets "#k".
	local now = ns.Now()
	local oldest = now - AH_MAIL_DAYS * 86400
	local ids, rows, reads = {}, {}, {}
	for _, e in ipairs(c.invoices) do
		ids[e.id or (invoiceKey(e) .. "#1")] = true
		if (tonumber(e.at) or 0) >= oldest - 86400 then LETTER.Add(rows, invoiceBody(e), e.at, e) end
	end
	-- Letters returning goods (an auction expired or cancelled), told
	-- apart like the invoices: kept a month, by key.
	if type(c.mailEnds) ~= "table" then c.mailEnds = {} end
	for key, at in pairs(c.mailEnds) do
		local body = type(key) == "string" and key:match("^(.*)|%-?%d+#%d+$")
		if body then LETTER.Add(rows, body, at, key) end
	end
	-- (What earlier versions kept is known to the hour.)
	if type(c.mailSince) ~= "number" then c.mailSince = next(rows) and now or 0 end
	local since = c.mailSince
	if since < oldest then since = 0 end
	LETTER.now = {}
	local count, all = GetInboxNumItems()
	count = count or 0
	for i = 1, count do
		local _, _, _, subject, mailMoney, cod, daysLeft, itemCount, _, _, _, canReply = GetInboxHeaderInfo(i)
		money = money + (mailMoney or 0)
		-- (A letter that can be answered is a player's: its subject may say
		-- anything, it ends no auction. Goods to pay for are not yours yet.)
		local back = not canReply and ns.Auctions and ns.Auctions.ReturnKind(subject)
		if itemCount and itemCount > 0 and GetInboxItem and (tonumber(cod) or 0) <= 0 then
			for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
				local _, itemID, _, n = GetInboxItem(i, a)
				if itemID then
					holdings[#holdings + 1] = { i = itemID, n = n or 1 }
					if back then
						local at = LETTER.At(daysLeft, reads)
						local body = table.concat({ back, itemID, n or 1 }, "|")
						if not LETTER.Match(rows, body, at, since) then
							local key = LETTER.Copy(c.mailEnds, body .. "|" .. math.floor(at / 3600))
							c.mailEnds[key] = at
							LETTER.now[key] = true
							ns.Auctions.RecordEnd(0, itemID, n or 1, back, "m", at)
						end
					end
				end
			end
		end
		if GetInboxInvoiceInfo then
			-- The third value names the other player: never read.
			local kind, itemName, _, bid, _, deposit, consignment, _, _, _, qty = GetInboxInvoiceInfo(i)
			if kind == "seller" and (mailMoney or 0) > 0 then sales.n, sales.gold = sales.n + 1, sales.gold + mailMoney end
			local entry
			-- The client gives the item's name a moment after the mail: an
			-- invoice read before is left for the next read, or it would be
			-- kept twice (once without its name, once with it).
			if type(itemName) ~= "string" or itemName == "" then
				kind = nil
			end
			if kind == "seller" and bid and bid > 0 then
				local cut = consignment or 0
				entry = { kind = "sale", item = itemName, n = qty or 1, amount = bid - cut, cut = cut }
				if tonumber(deposit) and deposit > 0 then entry.dep = deposit end
			elseif kind == "buyer" and bid and bid > 0 then
				entry = { kind = "purchase", item = itemName, n = qty or 1, amount = bid }
			end
			if entry then
				entry.at = LETTER.At(daysLeft, reads)
				if not LETTER.Match(rows, invoiceBody(entry), entry.at, since) then
					entry.id = LETTER.Copy(ids, invoiceKey(entry))
					ids[entry.id] = true
					LETTER.now[entry] = true
					-- The item's number, by its name (any language).
					entry.itemId = itemNamed(itemName, c, names)
					c.invoices[#c.invoices + 1] = entry
					if ns.OwnSalesChanged then ns.OwnSalesChanged() end
					-- A sale: how one of your auctions ended.
					if entry.kind == "sale" and entry.itemId and ns.Auctions then
						ns.Auctions.RecordEnd(0, entry.itemId, entry.n, "s", "m", entry.at, bid and entry.n and math.floor(bid / entry.n + 0.5))
					end
				end
			end
		end
	end
	LETTER.read = reads
	-- More than the mailbox shows: those taken since the last read.
	if (tonumber(all) or 0) > count then
		for who in pairs(LETTER.shown) do if not LETTER.now[who] then LETTER.gone[who] = true end end
	end
	LETTER.shown = LETTER.now
	while #c.invoices > MAX_INVOICES do table.remove(c.invoices, 1) end
	for key, at in pairs(c.mailEnds) do
		if type(at) ~= "number" or at < oldest then c.mailEnds[key] = nil end
	end
	c.mail = holdings
	c.mailMoney = money
	c.mailSales = sales.n > 0 and sales or nil
	mailUnread = false
	ns.Seen(c, "mail")
end

-- ---------------------------------------------------------- own auctions

local ahOpen = false

-- Blackwater (neutral) auction houses are in the goblin towns: Booty Bay
-- (Stranglethorn), Gadgetzan (Tanaris) and Everlook (Winterspring). The
-- rest of those zones is no Blackwater: a character farming there sells at
-- its faction's house. By zone: the town's area in the game's table (its
-- name in the client's language comes from it) and the part of the map it
-- takes, in hundredths ({ x from, to, y from, to }).
local GOBLIN_TOWNS = {
	[1434] = { area = 35, 24.5, 31, 70.5, 83.5 },
	[1446] = { area = 976, 49.5, 54.5, 25, 32 },
	[1452] = { area = 2255, 59, 63.5, 35, 41 },
}

-- Whether the character stands in the town of that zone: by the name of
-- the place it is in, or by where it is on the zone's map (inside a
-- building the name may be the building's).
local function inTown(town, zone)
	local sub = GetSubZoneText and GetSubZoneText()
	local name = C_Map.GetAreaInfo and C_Map.GetAreaInfo(town.area)
	if type(sub) == "string" and sub ~= "" and sub == name then return true end
	local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(zone, "player")
	if not pos then return false end
	local x, y = pos:GetXY()
	if not (x and y) then return false end
	x, y = x * 100, y * 100
	return x >= town[1] and x <= town[2] and y >= town[3] and y <= town[4]
end

local asHouse -- the house a call asks for (ns.AtHouse)

-- The house the character trades at where it stands: "neutral" in a goblin
-- town, or in its zone with an auction house open; else "faction".
local function houseHere()
	local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	if map and C_Map.GetMapInfo then
		-- Walk up to the zone (a place may have a map of its own).
		local info = C_Map.GetMapInfo(map)
		local guard = 0
		while info and guard < 5 do
			local zone = info.mapID or map
			local town = GOBLIN_TOWNS[zone]
			if town then return (ahOpen or inTown(town, zone)) and "neutral" or "faction" end
			if not info.parentMapID or info.parentMapID == 0 then break end
			info = C_Map.GetMapInfo(info.parentMapID)
			guard = guard + 1
		end
	end
	return "faction"
end
function ns.CurrentHouse()
	if asHouse then return asHouse end
	-- (Nobody walks in the middle of a piece of work: asked once in it.)
	local pass = ns.Pass and ns.Pass()
	if not pass then return houseHere() end
	if not pass.house then pass.house = houseHere() end
	return pass.house
end

-- `fn(...)` as if the character stood at `house` ("faction", "neutral"):
-- its prices, its cut and its deposits. An error in it is raised again
-- once the real house is back.
function ns.AtHouse(house, fn, ...)
	local was = asHouse
	asHouse = house
	local ok, a, b, c = pcall(fn, ...)
	asHouse = was
	if not ok then error(a, 0) end
	return a, b, c
end

-- The client answers with OWNED_AUCTIONS_UPDATED. It wants a sort, like
-- its own Auctions tab sends.
function ns.RequestOwnedAuctions()
	if ahOpen and C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions then
		local order = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Name or 0
		pcall(C_AuctionHouse.QueryOwnedAuctions, { { sortOrder = order, reverseSort = false } })
	end
end

-- The unit price of an auction of yours already sold: the list gives some
-- of them the price of a unit and some the whole sale's (seen in game: 21
-- at 1g 89s 99c beside 10 at 19g 50s). The reading nearest to what it was
-- posted at, else to the usual price; with neither, as for one on sale.
local function soldUnitPrice(buyout, qty, item, posted)
	local unit = ns.OwnUnitPrice(buyout, qty)
	if qty <= 1 then return unit end
	local near = posted
	if not near then
		local low, usual = ns.GetPrice(item)
		near = tonumber(usual) or tonumber(low)
	end
	if not (near and near > 0) then return unit end
	local each = math.floor(buyout / qty)
	if each < 1 then return buyout end
	-- (Times too much against times too little.)
	local function off(x) return x > near and x / near or near / x end
	return off(each) < off(buyout) and each or buyout
end

function ns.CaptureOwnedAuctions()
	if not (ahOpen and C_AuctionHouse and C_AuctionHouse.GetOwnedAuctions) then return end
	local c = ns.Char()
	if not c then return end
	local list = C_AuctionHouse.GetOwnedAuctions()
	if type(list) ~= "table" then return end
	local house = ns.CurrentHouse()
	-- Keep the auctions of the other house type: each auction house only
	-- lists its own.
	local out, before = {}, {}
	for _, old in ipairs(c.auctions or {}) do
		local oldHouse = old.h == "neutral" and "neutral" or "faction"
		if oldHouse ~= house then out[#out + 1] = old else before[#before + 1] = old end
	end
	local mine, posted, was = {}, {}, {}
	for _, old in ipairs(before) do if old.a then was[old.a] = old.p end end
	for _, p in ipairs(ns.Auctions and type(c.posts) == "table" and ns.Auctions.Posts(c) or {}) do
		if p.id ~= 0 then posted[p.id] = p.price end
	end
	for _, a in ipairs(list) do
		local id = a.itemKey and a.itemKey.itemID
		if id then
			local qty = a.quantity or 1
			local entry = { i = id, n = qty, a = a.auctionID }
			-- status 1 = sold, waiting for the mail: no longer ours to sell,
			-- kept (marked) for the record of how it ended.
			if a.status == 1 then entry.s = 1 end
			if a.buyoutAmount and a.buyoutAmount > 0 and qty > 0 then
				entry.p = entry.s and soldUnitPrice(a.buyoutAmount, qty, id, posted[a.auctionID]) or ns.OwnUnitPrice(a.buyoutAmount, qty)
			elseif entry.s then
				-- (A sale listed without its price: what it was on sale at.)
				entry.p = was[a.auctionID]
			end
			local v = ns.VariantFromLink(a.itemLink)
			if v ~= "" then entry.v = v end
			if a.timeLeftSeconds and a.timeLeftSeconds > 0 then entry.t = a.timeLeftSeconds end
			if house == "neutral" then entry.h = "neutral" end
			out[#out + 1] = entry
			mine[#mine + 1] = entry
		end
	end
	local seen = c.seen and c.seen.auctions
	c.auctions = out
	ns.Seen(c, "auctions")
	-- (The whole list of this house, when it was read: what is not in it is
	-- no longer on sale, Auctions.lua A.OnSale.)
	if not C_AuctionHouse.HasFullOwnedAuctionResults or C_AuctionHouse.HasFullOwnedAuctionResults() then
		c.owned = type(c.owned) == "table" and c.owned or {}
		c.owned[house == "neutral" and "n" or "f"] = ns.Now()
	end
	captured()
	if ns.Auctions then ns.Auctions.FromOwnedList(before, mine, seen) end
end

-- ---------------------------------------------------------------- wiring

-- At login the game builds every addon's frames in one frame: what is
-- read here is put off to the next frames (ns.Later, Perf.lua), a few
-- milliseconds each. The saved record holds the last session's until then.
ns.On("PLAYER_LOGIN", function()
	local steps = { ns.CaptureBags, ns.CaptureEquipment, ns.CaptureCurrencies, ns.CaptureProfessionLevels }
	if not ns.Later then
		for _, f in ipairs(steps) do ns.Safe(f) end
		return
	end
	ns.Later("capture", function(pause)
		for _, f in ipairs(steps) do
			ns.Safe(f)
			pause()
		end
	end)
end)
ns.On("BAG_UPDATE_DELAYED", function() ns.Debounce("bags", 1, ns.CaptureBags) end)
ns.On("PLAYER_MONEY", function() ns.Debounce("bags", 1, ns.CaptureBags) end)
ns.On("PLAYER_EQUIPMENT_CHANGED", function() ns.Debounce("equip", 1, ns.CaptureEquipment) end)
ns.On("CURRENCY_DISPLAY_UPDATE", function() ns.Debounce("currency", 2, ns.CaptureCurrencies) end)
ns.On("UPDATE_FACTION", function() ns.Debounce("currency", 2, ns.CaptureCurrencies) end)
ns.On("SKILL_LINES_CHANGED", function() ns.Debounce("profs", 2, ns.CaptureProfessionLevels) end)

ns.On("BANKFRAME_OPENED", function() bankOpen = true; ns.Debounce("bank", 0.5, ns.CaptureBank) end)
ns.On("BANKFRAME_CLOSED", function() bankOpen = false end)
ns.On("PLAYERBANKSLOTS_CHANGED", function() ns.Debounce("bank", 0.5, ns.CaptureBank) end)
ns.On("BAG_UPDATE", function() if bankOpen then ns.Debounce("bank", 0.5, ns.CaptureBank) end end)

ns.On("TRADE_SKILL_SHOW", function() ns.Debounce("recipes", 0.5, ns.CaptureRecipes) end)
ns.On("TRADE_SKILL_LIST_UPDATE", function() ns.Debounce("recipes", 0.5, ns.CaptureRecipes) end)
-- A recipe learned is known at once, the profession window open or not
-- (the event names it); the window, when open, then reads the rest.
ns.On("NEW_RECIPE_LEARNED", function(_, recipeID)
	local c, id = ns.Char(), tonumber(recipeID)
	if c and id and id > 0 then
		c.recipes = type(c.recipes) == "table" and c.recipes or {}
		c.recipes[id] = true
		-- (Its materials too, as the window listed them before: what the bags
		-- allow of it is known at the trainer's already.)
		local un = ns.db.unlearned
		if type(un) == "table" and un[id] then ns.db.schematics[id], un[id] = ns.db.schematics[id] or un[id], nil end
	end
	ns.Debounce("recipes", 0.5, ns.CaptureRecipes)
end)

ns.On("MAIL_SHOW", function() mailOpen = true end)
ns.On("MAIL_INBOX_UPDATE", function()
	mailUnread = true
	ns.Debounce("mail", 0.5, ns.CaptureMail)
end)
ns.On("MAIL_CLOSED", function()
	mailOpen = false
	-- Closed before the last change was read (a letter just taken): what
	-- waits is not known, and not said.
	local c = mailUnread and ns.Char()
	if c then c.mailSales = nil end
end)

ns.On("AUCTION_HOUSE_SHOW", function()
	ahOpen = true
	ns.RequestOwnedAuctions()
	-- The client may ignore a query the instant the window opens.
	if C_Timer and C_Timer.After then C_Timer.After(1.5, function() ns.Safe(ns.RequestOwnedAuctions) end) end
end)
ns.On("OWNED_AUCTIONS_UPDATED", function()
	ns.Debounce("auctions", 0.5, function()
		ns.CaptureOwnedAuctions()
		if ns.Queue and ns.Queue.OnOwnedAuctions then ns.Queue.OnOwnedAuctions() end
	end)
end)
ns.On("AUCTION_HOUSE_CLOSED", function() ahOpen = false end)

-- Last chance before the client writes SavedVariables.
ns.On("PLAYER_LOGOUT", function()
	local c = ns.Char()
	if c then
		c.money = GetMoney()
		ns.LogMoney(c)
		c.updated = ns.Now()
	end
end)
