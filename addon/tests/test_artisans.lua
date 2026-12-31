-- The crafter book (Artisans.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_artisans.lua
--
-- What a line of chat says of a craft (offers, requests, goods, groups and
-- small talk, in five languages, with links of every kind), the book (who
-- goes in it, how long, how many, the switch, the names hidden, the player's
-- own characters, one realm and side), another player's profession window,
-- the recipes found by name, what having a thing made is worth, the requests
-- the account can fulfil and what is written in the chat box: never sent.

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function eq(a, b, msg) check(a == b, msg .. " (" .. tostring(a) .. " / " .. tostring(b) .. ")") end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

-- Recipes the client knows beside the stand-in's own: a robe (tailoring), a
-- sword and a helm that binds when picked up (blacksmithing), an enchant.
local RECIPES = {
	[18456] = { name = "Truefaith Vestments", out = 14154, r = { { 14342, 6 }, { 12811, 1 } } },
	[16990] = { name = "Arcanite Champion", out = 12790, r = { { 12360, 15 }, { 12811, 1 } } },
	[16994] = { name = "Arcanite Reaper", out = 12784, r = { { 12360, 20 } } },
	[23632] = { name = "Helm of Binding", out = 19000, r = { { 12360, 2 } } },
	[20034] = { name = "Enchant Weapon - Crusader", r = { { 16204, 5 } } },
}
mock.itemInfo[14154] = { "Truefaith Vestments", 4, 63, 58, 1, 40000, 4, 1, 2, "INVTYPE_ROBE" }
mock.itemInfo[12790] = { "Arcanite Champion", 4, 63, 58, 1, 60000, 2, 8, 2, "INVTYPE_2HWEAPON" }
mock.itemInfo[12784] = { "Arcanite Reaper", 4, 63, 58, 1, 60000, 2, 1, 2, "INVTYPE_2HWEAPON" }
mock.itemInfo[19000] = { "Helm of Binding", 4, 63, 58, 1, 60000, 4, 4, 1, "INVTYPE_HEAD" }
mock.itemInfo[14342] = { "Mooncloth", 3, 55, 0, 20, 2000, 7, 5, 0 }
mock.itemInfo[12811] = { "Righteous Orb", 3, 55, 0, 20, 2000, 7, 12, 0 }
mock.cachedItems[14342], mock.cachedItems[12811] = true, true
mock.itemInfo[16204] = { "Illusion Dust", 1, 55, 0, 20, 500, 7, 12, 0 }
local theirs = C_TradeSkillUI.GetRecipeSchematic
C_TradeSkillUI.GetRecipeSchematic = function(id, ...)
	local rec = RECIPES[id]
	if not rec then return theirs(id, ...) end
	local slots = {}
	for i, x in ipairs(rec.r) do slots[i] = { reagentType = 1, quantityRequired = x[2], reagents = { { itemID = x[1] } } } end
	return { outputItemID = rec.out, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = slots }
end
C_Spell.GetSpellName = function(id)
	if RECIPES[id] then return RECIPES[id].name end
	return ({ [2330] = "Minor Healing Potion", [3170] = "Elixir of Lion's Strength" })[id]
end
local later = {}
C_Timer = { After = function(_, f) later[#later + 1] = f end, NewTicker = function() return { Cancel = function() end } end }
local function settle()
	for _ = 1, 4000 do
		local f = table.remove(later, 1)
		if not f then return end
		f()
	end
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
-- 0.22 saved who asked and who answered in the news.
ns.db.news = { { at = mock.now - 60, kind = "crafters", text = "Old Asker wants Truefaith Vestments made", key = "craftask", action = "crafters" },
	{ at = mock.now - 50, kind = "crafters", text = "Old Answer is online and can make it", key = "craftanswer", action = "crafters" },
	{ at = mock.now - 40, kind = "sale", text = "Sold: Black Lotus", action = "sell" } }
mock.fire("PLAYER_LOGIN")
check(#ns.db.news == 1 and ns.db.news[1].kind == "sale", "the login clears the last session's requests and answers, and nothing else")
ns.db.news = nil
settle()
local A, S = ns.Artisans, ns.Services
ns.SetLanguage("en")

-- ------------------------------------------------------------ the reading

local GUID = "Player-1403-00000001"
local function trade(name, line, guid) return "|cffffd000|Htrade:" .. (guid or GUID) .. ":3908:" .. line .. "|h[" .. name .. "]|h|r" end
local function item(id, name) return "|cffa335ee|Hitem:" .. id .. "::::::::60:::::|h[" .. name .. "]|h|r" end
local function ench(id, name) return "|cffffd000|Henchant:" .. id .. "|h[" .. name .. "]|h|r" end
local VEST, CHAMP, REAPER = item(14154, "Truefaith Vestments"), item(12790, "Arcanite Champion"), item(12784, "Arcanite Reaper")

-- What a line reads as, in short: "offer tailoring:300 s18456 i14154", "ask
-- make i14154", "ask prof tailoring", "-".
local function reads(msg, guid)
	local r = A.Read(msg, guid or GUID)
	if not r then return "-" end
	local out = {}
	if r.offer then
		out[1] = "offer"
		local p = {}
		for slug, n in pairs(r.profs) do p[#p + 1] = slug .. (n > 0 and ":" .. n or "") end
		table.sort(p)
		for _, x in ipairs(p) do out[#out + 1] = x end
		for _, x in ipairs(r.spells) do out[#out + 1] = "s" .. x end
		for _, x in ipairs(r.items) do out[#out + 1] = "i" .. x end
	end
	for _, a in ipairs(r.asks) do
		out[#out + 1] = "ask " .. a.kind .. " " .. (a.slug or a.spell and "s" .. a.spell or "i" .. a.item)
	end
	return table.concat(out, " ")
end

for _, c in ipairs({
	-- Offers.
	{ trade("Tailoring", 197) .. " LFW, your mats + tip", "offer tailoring" },
	{ trade("Schneiderei", 197) .. " biete alles, eure Mats", "offer tailoring" },
	{ "300 tailor LFW, " .. VEST .. " your mats", "offer tailoring:300 i14154" },
	{ "Blacksmith 300 LFW", "offer blacksmithing:300" },
	{ "LF work! Leatherworker 285, tips appreciated", "offer leatherworking:285" },
	{ "Can craft " .. REAPER .. " and " .. CHAMP .. ", your mats", "offer i12784 i12790" },
	{ "Anyone need a tailor? free crafts for guildies, tips welcome", "offer tailoring" },
	{ "Free crafts: tailoring and engineering, just bring mats, tips welcome", "offer engineering tailoring" },
	{ "WTS " .. ench(20034, "Enchanting: Enchant Weapon - Crusader") .. " 40g", "offer s20034" },
	{ trade("Blacksmithing", 164) .. " " .. REAPER .. " WTB " .. item(12360, "Arcanite Bar"), "offer blacksmithing i12784" },
	{ "Sarto 300, posso creare " .. VEST .. " con i tuoi materiali", "offer tailoring:300 i14154" },
	{ "Fabbro disponibile per creazioni, mance gradite, offro servizio", "offer blacksmithing" },
	{ "Schmied 300 LFW, eure Mats", "offer blacksmithing:300" },
	{ "Couturier 300 propose ses services, vos compos", "offer tailoring:300" },
	{ "Travailleur du cuir LFW", "offer leatherworking" },
	{ "Ofrezco sastre 300, tus materiales y propina", "offer tailoring:300" },
	-- The profession, its skill and «available»; the short names.
	{ "Tailor 300 available, pst", "offer tailoring:300" },
	{ "Blacksmith 300 available in IF", "offer blacksmithing:300" },
	{ "Sarto 300 disponibile", "offer tailoring:300" },
	{ "Herrero 300 disponible", "offer blacksmithing:300" },
	{ "Couturier 300 dispo", "offer tailoring:300" },
	{ "Schneider 300 verfügbar", "offer tailoring:300" },
	{ "VZ 300 in IF, eure Mats", "offer enchanting:300" },
	-- Requests.
	{ "LF blacksmith", "ask prof blacksmithing" },
	{ "LF a tailor pls", "ask prof tailoring" },
	{ "any engineer here?", "ask prof engineering" },
	{ "leatherworker needed, good tip", "ask prof leatherworking" },
	{ "LF tailor to craft " .. VEST .. " my mats", "ask make i14154" },
	{ "LF " .. VEST .. " crafter, tip 5g", "ask make i14154" },
	{ "can anyone craft " .. REAPER .. "? have mats", "ask make i12784" },
	{ "who can make " .. REAPER .. "?", "ask make i12784" },
	{ "WTB " .. VEST, "ask buy i14154" },
	{ "WTB " .. ench(20034, "Enchanting: Enchant Weapon - Crusader") .. " have mats", "ask make s20034" },
	{ ench(20034, "Enchanting: Enchant Weapon - Crusader") .. " anyone?", "ask make s20034" },
	{ "cerco sarto per " .. VEST .. ", ho i materiali", "ask make i14154" },
	{ "Cerco un fabbro, mancia", "ask prof blacksmithing" },
	{ "suche Schneider für " .. VEST, "ask make i14154" },
	{ "Schneider gesucht", "ask prof tailoring" },
	{ "cherche forgeron svp", "ask prof blacksmithing" },
	{ "busco herrero, doy propina", "ask prof blacksmithing" },
	{ "Suche VZ", "ask prof enchanting" },
	{ "Suche Ingi", "ask prof engineering" },
	{ "LF chanter", "ask prof enchanting" },
	{ "Guild LF tailor for " .. VEST .. ", have mats", "ask make i14154" },
	-- Neither.
	{ "WTS " .. VEST .. " 200g", "-" },
	{ "WTS " .. REAPER .. " " .. CHAMP, "-" },
	{ "LFM Stratholme need tank and healer", "-" },
	{ "Level 40 blacksmith LF guild", "-" },
	{ "LF tailoring mats", "-" },
	{ "WTB enchanting recipes", "-" },
	{ "WTB " .. item(14466, "Pattern: Truefaith Vestments"), "-" },
	{ "anyone up for " .. VEST:gsub("Truefaith Vestments", "Runecloth") .. " farm?", "-" },
	{ "is tailoring worth it?", "-" },
	{ "gz on the " .. REAPER .. "!", "-" },
	-- A guild or a group that wants players.
	{ "Guild LF blacksmith and alchemist, casual raiding", "-" },
	{ "Guilde recherche forgeron et alchimiste", "-" },
	{ "Gilda cerca fabbro e alchimista", "-" },
	{ "<Dawn> recruiting, need tailor, alchemist and enchanter", "-" },
	{ "LFM need tailor, alchemist, any dps", "-" },
	{ "LF1M need a blacksmith to open the door", "-" },
	{ "tailor available", "-" },
	{ "Tailor 300 available?", "-" },
	{ "bs", "-" },
	{ "that is bs lol", "-" },
	{ "hello world", "-" },
	{ "", "-" },
}) do eq(reads(c[1]), c[2], "reads: " .. S.Readable(c[1])) end
eq(reads("have you seen this? " .. trade("Tailoring", 197, "Player-1403-0000000F")), "-", "somebody else's profession shown around is nobody's offer")
eq(reads(trade("Alta sartoria", 197) .. " LFW"), "offer tailoring", "a profession link named in words not known: by the game's skill line")
eq(reads("|Htrade:3908:300:300:0A1B:xyz|h[Tailoring]|h your mats"), "offer tailoring", "the older form of a profession's link")
eq(reads(trade("Fishing", 356) .. " LFW"), "-", "fishing makes nothing for others")
check(A.Read(nil) == nil and A.Read(42) == nil, "what is no text reads as nothing")
do
	-- A transmutation by its name, said either way round.
	local names = { [" transmute arcanite "] = 17187, [" transmute water to air "] = 17562 }
	for msg, spell in pairs({ ["LF transmute arcanite, my mats 3g"] = 17187, ["LF arcanite transmute, my mats 3g"] = 17187, ["LF arcanite xmute"] = 17187, ["LF water to air transmute"] = 17562 }) do
		local r = A.Read(msg, GUID, names)
		eq(r and r.asks[1] and r.asks[1].kind .. " " .. tostring(r.asks[1].spell), "make " .. spell, "reads: " .. msg)
	end
end
eq(A.Read("cerco sarto per " .. VEST .. ", ho i materiali", GUID).lang, "it", "the language it was written in")
-- A stranger's line costs a bounded time and can hold no trick.
local long = trade("Tailoring", 197) .. string.rep(" " .. VEST, 200)
check(#(A.Read(long, GUID).items) <= A.LINKS, "a line of two hundred links: a few are read")
eq(reads("|Hitem:99999999999999|h[X]|h can craft your mats"), "-", "a number no item has")
eq(reads("LFW tailor |Hurl:evil|h[x]|h"), "offer tailoring", "a link of another kind is left out")

-- --------------------------------------------------------------- the book

local function say(msg, who, o)
	o = o or {}
	o.channel, o.index, o.base, o.guid = 2, 2, "Trade", o.guid or GUID
	mock.chat(o.event or "CHAT_MSG_CHANNEL", msg, who, o)
	settle()
end
local function holds(t, word, depth)
	for k, v in pairs(t) do
		if type(k) == "string" and k:find(word, 1, true) or type(v) == "string" and v:find(word, 1, true) then return true end
		if type(v) == "table" and depth < 8 and holds(v, word, depth + 1) then return true end
	end
	return false
end
local function book(name) return A.Book()[name] end

say(trade("Tailoring", 197) .. " 300 LFW, " .. VEST .. " your mats", "Varek Stonehand")
local r = book("Varek Stonehand")
check(r and r.p.tailoring == 300 and A.HasNumber(r.i, 14154) and r.t == mock.now and r.l == "en", "an offer goes in the book, with name, profession, skill and item")
say("LFW blacksmith, your mats", "Varek Stonehand")
check(r.p.blacksmithing == 0 and r.p.tailoring == 300, "another profession of theirs is added")
say("WTB " .. VEST, "Buyer One")
check(book("Buyer One") == nil, "who asks is no crafter")
for _, e in ipairs({ "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_GUILD" }) do
	say("Tailor LFW", "From " .. e:sub(10):lower(), { event = e })
	check(book("From " .. e:sub(10):lower()) ~= nil, "read from " .. e)
end
say("Tailor LFW", "Whisperer", { event = "CHAT_MSG_WHISPER" })
check(book("Whisperer") == nil, "a whisper is never read for the book")
say("Tailor LFW", "Liraen Ashwood")
say("Tailor LFW", "Liraen")
say("Tailor LFW", "Somebody", { guid = mock.player.guid })
check(not book("Liraen Ashwood") and not book("Liraen") and not book("Somebody"), "the player's own lines are left out")
say("Tailor LFW", "Evil|cffff0000Name")
check(not book("Evil|cffff0000Name"), "a name with the game's escapes is not kept")
mock.chatLockdown = true
say("Tailor LFW", "Locked")
mock.chatLockdown = false
check(not book("Locked"), "nothing read while the game locks the chat")
local secret = ns.Secret
ns.Secret = function(v) return v == "Hidden Name" or secret(v) end
say("Tailor LFW", "Hidden Name")
ns.Secret = secret
check(not book("Hidden Name"), "a secret value is left alone")

-- One realm and side: the Horde's character of the account has another book.
local n = A.Count()
check(n >= 4, "the crafters are counted")
mock.player.faction = "Horde"
if ns.Pass then ns.Touch() end
eq(A.Count(), 0, "the other side has its own book")
mock.player.faction = "Alliance"
eq(A.Count(), n, "and this one stands")
ns.CurrentHouse, r = function() return "neutral" end, ns.CurrentHouse
eq(A.Count(), n, "at Blackwater's house the book is the character's side's")
ns.CurrentHouse = r

-- Hidden: gone, and not back at their next line.
A.Hide("Varek Stonehand")
settle()
say("Tailor LFW", "Varek Stonehand")
check(not book("Varek Stonehand") and A.Hidden("Varek Stonehand"), "a name hidden does not come back")
-- (Still seen, still hidden: the thirty days run from the last time.)
ns.db.craftersHidden["Varek Stonehand"] = mock.now - 29 * 86400
say("Tailor LFW", "Varek Stonehand")
check(ns.db.craftersHidden["Varek Stonehand"] == mock.now, "and the day is the last they were seen")
ns.db.craftersHidden = nil
-- What a damaged file holds in place of numbers does not stop the page.
do
	local b = A.Book(true)
	b["Broken Entry"] = { t = "1", p = {} }
	b["Broken Time"] = { t = {}, p = {} }
	b["Text Time"] = { t = tostring(mock.now - 60), p = { tailoring = "250" }, n = "x" }
	b["No Trades"] = { t = mock.now - 50, p = "tailor" }
	A.Trim()
	check(not b["Broken Entry"] and not b["Broken Time"], "a time that is none: forgotten")
	check(b["Text Time"].t == mock.now - 60 and b["Text Time"].p.tailoring == 250 and b["Text Time"].n == nil and next(b["No Trades"].p) == nil, "the rest is put right")
	check(#A.Latest() >= 2, "and the page draws")
	b["Text Time"], b["No Trades"] = nil, nil
end

-- Thirty days, MAX names, the switch.
local t0 = mock.now
say("Tailor LFW", "Old One")
mock.now = t0 + 29 * 86400
say("Tailor LFW", "New One")
mock.now = t0 + 30 * 86400 + 60
A.Trim()
check(not book("Old One") and book("New One"), "thirty days after the last time seen a name goes")
local max = A.MAX
A.MAX = 5
for i = 1, 9 do
	mock.now = mock.now + 10
	say("Tailor LFW", "Many " .. i)
end
eq(A.Count(), 5, "no more than MAX")
check(book("Many 9") and not book("New One"), "the one seen longest ago leaves")
A.MAX = max
ns.db.settings.crafters = nil
check(A.On() and A.SetOn(false) == false and ns.db.crafters == nil, "off, every name is forgotten")
say("Tailor LFW", "While Off")
check(A.Count() == 0 and ns.db.crafters == nil, "off, nothing is read")
A.SetOn(true)
check(A.On() and ns.db.settings.crafters == nil, "on again")

-- ------------------------------------------------- another player's window

local real = { C_TradeSkillUI.IsTradeSkillLinked, C_TradeSkillUI.GetBaseProfessionInfo, C_TradeSkillUI.GetAllRecipeIDs, C_TradeSkillUI.GetRecipeInfo }
C_TradeSkillUI.IsTradeSkillLinked = function() return true, "Mirel Dawnweaver" end
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Tailoring", skillLevel = 300 } end
C_TradeSkillUI.GetAllRecipeIDs = function() return { 18456, 16990 } end
C_TradeSkillUI.GetRecipeInfo = function(id) return { recipeID = id, name = "x", learned = id == 18456 } end
mock.fire("TRADE_SKILL_LIST_UPDATE")
settle()
r = book("Mirel Dawnweaver")
check(r and r.p.tailoring == 300 and A.HasNumber(r.r, 18456) and not A.HasNumber(r.r, 16990) and r.w.tailoring == mock.now, "a profession opened from the chat: the recipes they know")
local me = ns.Char()
check(not (me.recipes and me.recipes[18456]), "and none of them becomes the player's")
C_TradeSkillUI.IsTradeSkillLinked, C_TradeSkillUI.GetBaseProfessionInfo, C_TradeSkillUI.GetAllRecipeIDs, C_TradeSkillUI.GetRecipeInfo = unpack(real)

-- ------------------------------------------------------------ the recipes

ns.db.schematics = ns.db.schematics or {}
ns.db.schematics[2330] = { name = "Minor Healing Potion", prof = "Alchemy", out = 118, min = 1, max = 1, r = { { 2447, 1 }, { 765, 1 } } }
local lines = ns.SkillData.lines
local th = ns.Planner.Thresholds
ns.Planner.Thresholds = function(slug)
	if slug == "tailoring" then return { [18456] = { 300, 340 } } end
	if slug == "blacksmithing" then return { [16990] = { 300, 340 }, [16994] = { 300, 340 }, [23632] = { 300, 340 } } end
	if slug == "enchanting" then return { [20034] = { 300, 340 } } end
	return {}
end
local told
A.Index(function() told = true end)
check(A.index.reading, "the recipes are read over the next frames")
settle()
check(told and not A.index.reading and A.index.bySpell[18456].out == 14154 and A.index.bySpell[20034].out == nil, "every recipe the client knows, by what it makes")
eq(A.Find("arcanite")[1].name, "Arcanite Reaper", "found by a piece of the name, the shortest first")
eq(#A.Find("arcanite"), 2, "both of them")
eq(A.Find("champion")[1].name, "Arcanite Champion", "by a later word")
eq(A.Find("ARCANITE CHAMPION")[1].spell, 16990, "the whole name, in any case")
eq(A.Find(VEST)[1].spell, 18456, "an item's link finds what makes it")
eq(A.Find("14154")[1].spell, 18456, "and its number")
eq(A.Find(ench(20034, "x"))[1].spell, 20034, "an enchant's link")
check(#A.Find("a") == 0 and #A.Find("") == 0 and #A.Find("zzzz") == 0 and #A.Find("%") == 0, "one letter, nothing, no match, a sign")

-- Who can make it: those who showed it, then those of the profession, but
-- not one whose whole list was read without it.
say("Tailor 280 LFW", "Plain Tailor")
say("LFW " .. VEST .. " your mats", "Shown It")
local vest = A.Entry(18456)
local list = A.For(vest)
check(#list == 3 and list[1].sure and list[2].sure and not list[3].sure and list[3].name == "Plain Tailor", "sure ones first, then the profession's")
RECIPES[18457] = { name = "Robe of the Void", out = 14153, r = { { 14342, 12 } } }
list = A.For({ spell = 18457, out = 14153, slug = "tailoring" })
check(#list == 1 and list[1].name == "Plain Tailor", "not one whose whole list was read and lacks it")
eq(#A.For({ slug = "tailoring" }), 2, "a profession alone: who has it")
local by, total = A.Professions()
check(by.tailoring == 2 and total == 3, "the book by profession")
check(has(A.ItemLine(14154), "2 crafters") and A.ItemLine(2447) == nil, "the item's line counts who showed it")

-- What a crafter gave up goes: the whole list of a profession takes the old
-- one's place, and all their professions, told by the network, leave no
-- other behind.
do
	ns.db.schematics[18457] = { name = "Robe of the Void", prof = "Tailoring", out = 14153, min = 1, max = 1, r = { { 14342, 12 } } }
	A.Note("Changes Trade", { profs = { tailoring = 300, blacksmithing = 290 }, spells = { 18456, 18457, 16990, 777777 }, items = { 14154, 12790, 424242 } })
	r = book("Changes Trade")
	A.Note("Changes Trade", { profs = { tailoring = 280 }, spells = { 18457 }, window = "tailoring" })
	check(A.HasNumber(r.r, 18457) and not A.HasNumber(r.r, 18456), "their window read again: a recipe it no longer has is gone")
	check(not A.HasNumber(r.i, 14154) and A.HasNumber(r.i, 12790), "and the thing it made; another profession's stays")
	check(A.HasNumber(r.r, 16990) and A.HasNumber(r.r, 777777) and A.HasNumber(r.i, 424242), "what nothing says the profession of stays")
	eq(r.p.tailoring, 280, "the skill the window says, under the one written before")
	for _, x in ipairs(A.For(vest)) do check(x.name ~= "Changes Trade", "nobody is sent to them for it") end
	A.Note("Changes Trade", { profs = { tailoring = 270 } })
	eq(r.p.tailoring, 280, "a lower skill written in the chat changes nothing")
	A.Note("Changes Trade", { profs = { tailoring = 0 }, spells = { 18457 }, window = "tailoring" })
	eq(r.p.tailoring, 280, "nor a window that tells none")
	A.Note("Changes Trade", { profs = {}, all = true, net = true })
	check(r.p.tailoring == 280 and r.p.blacksmithing == 290, "an empty list of professions drops nothing")
	A.Note("Changes Trade", { profs = { blacksmithing = 295, cooking = 10 }, all = true, net = true })
	check(r.p.tailoring == nil and r.w.tailoring == nil and r.p.blacksmithing == 295 and r.p.cooking == 10, "a profession the network no longer says was left")
	check(not A.HasNumber(r.r, 18457) and A.HasNumber(r.r, 16990) and A.HasNumber(r.i, 12790), "its recipes with it, not the other's")
	A.Note("Changes Trade", { profs = { tailoring = 1 }, all = true })
	check(r.p.blacksmithing == nil and not A.HasNumber(r.r, 16990) and not A.HasNumber(r.i, 12790) and A.HasNumber(r.r, 777777), "and the other")
	-- By their name.
	local who = A.FindNames("changes")
	check(#who == 1 and who[1].who == "Changes Trade" and #A.FindNames("TRADE") == 1 and #A.FindNames("ch") == 0 and #A.FindNames("%a+") == 0 and #A.FindNames("") == 0, "a crafter by a piece of their name")
	local one = A.For(who[1])
	check(#one == 1 and one[1].name == "Changes Trade" and one[1].heard == nil and not one[1].online and #A.For({ who = "Nobody Here" }) == 0, "them alone")
	A.Book()["Changes Trade"], ns.db.schematics[18457] = nil, nil
end

-- -------------------------------------------------------------- the price

local PRICES = { [14342] = 40000, [12811] = 70000, [12360] = 300000, [14154] = 450000, [12790] = 4000000, [12784] = 9000000, [16204] = 5000, [19000] = 9000000 }
ns.Guard.Ask = function(id) return PRICES[id], PRICES[id], 1, "scan" end
ns.GetPrice = function(id) return PRICES[id], PRICES[id], 1 end
ns.NobodySells = function(id) return PRICES[id] == nil end
ns.VendorBuyPrice = function() return nil end
local p = A.Price(vest)
check(p.cost == 310000 and p.auction == 450000 and p.room == 140000 and p.way == "make", "materials 31g, 45g made: up to 14g of fee")
local l1, l2 = A.PriceLines(p)
check(has(l1, "6 Mooncloth") and has(l1, ns.Coins(310000)) and has(l2, ns.Coins(450000)) and has(l2, ns.Coins(140000)), "and says so: " .. tostring(l2))
p = A.Price(A.Entry(16990))
check(p.way == "buy" and p.room < 0 and has(select(2, A.PriceLines(p)), "Buy it there"), "made costs less: buy it")
-- A craft that makes more than one: what so many cost, not so many at the
-- price of the only cheap one; the player's own auctions are not for sale.
do
	local source, current, tobuy = ns.PriceSource, ns.Scan.Current, ns.Scan.ToBuy
	RECIPES[18458] = { name = "Bundle of Vestments", out = 14154, r = { { 12811, 1 } } }
	ns.db.schematics[18458] = { name = "Bundle of Vestments", prof = "Tailoring", out = 14154, min = 5, max = 5, r = { { 12811, 1 } } }
	local five = { spell = 18458, name = "Bundle of Vestments", out = 14154, slug = "tailoring" }
	eq(A.Price(five).auction, 2250000, "without a scan: five at the lowest price")
	ns.PriceSource, ns.Scan.Current = function() return "scan" end, function() return {} end
	ns.Scan.ToBuy = function() return { 450000, 1, 600000, 2, 900000, 1 } end
	eq(A.Price(five).auction, 450000 + 2 * 600000 + 2 * 900000, "with one: the cheapest listings in turn, past the last at its price")
	eq(A.Price(vest).auction, 450000, "one alone: the lowest")
	ns.Scan.ToBuy = function() return {} end
	eq(A.Price(five).auction, 2250000, "no listing known: as without a scan")
	ns.PriceSource, ns.Scan.Current, ns.Scan.ToBuy = source, current, tobuy
	ns.db.schematics[18458], RECIPES[18458] = nil, nil
end
PRICES[12784] = nil
p = A.Price(A.Entry(16994))
check(p.way == "only" and p.nobody and has(select(2, A.PriceLines(p)), "Nobody sells it"), "nobody sells it made")
PRICES[12360] = nil
PRICES[12784] = 9000000
p = A.Price(A.Entry(16994))
check(p.way == "unknown" and p.cost == nil and has(select(2, A.PriceLines(p)), "Arcanite Bar"), "a material with no price: said, no sum made up")
PRICES[12360] = 300000
local bound = ns.Bound
ns.Bound = function(id) return id == 19000 end
p = A.Price(A.Entry(23632))
check(p.way == "bound" and p.room == nil, "what binds when picked up cannot be made for you")
ns.Bound = bound
p = A.Price(A.Entry(20034))
check(p.way == "only" and p.cost == 25000 and has(select(2, A.PriceLines(p)), "a tip"), "an enchant: the materials and a tip")
check(A.Price(nil) == nil and A.Price({ spell = 999999 }) == nil and has(A.PriceLines(nil), "not known"), "a recipe nobody tells: no price")

-- ------------------------------------------------------- what is written

local function box() return mock.chatOpened[#mock.chatOpened] or {} end
A.PrepareRequest(vest, A.Price(vest).m)
check(box().text == "/2 LF tailor to make Truefaith Vestments, can pay mats + tip", "the request for Trade: " .. tostring(box().text))
A.PrepareRequest({ slug = "tailoring" })
eq(box().text, "/2 LF tailor, tip", "for a profession")
A.Whisper("Shown It", vest, { all = true })
check(box().to == "Shown It" and box().text == "Hi! Could you make Truefaith Vestments for me? I have the mats, tip.", "the whisper: " .. tostring(box().text))
book("Shown It").l = "it"
A.Whisper("Shown It", vest, { all = false })
check(has(box().text, "Ciao! Mi faresti Truefaith Vestments?"), "in Italian to who writes in Italian")

-- ------------------------------------------------------ the requests

me.recipes = me.recipes or {}
me.recipes[18456] = true
me.professions = { { name = "Tailoring", rank = 300, max = 300 }, { name = "Enchanting", rank = 300, max = 300 } }
ns.db.schematics[18456] = { name = "Truefaith Vestments", prof = "Tailoring", out = 14154, min = 1, max = 1, r = { { 14342, 6 }, { 12811, 1 } } }
ns.db.characters["Player-1403-0000AAAA"] = { name = "Bram", faction = "Alliance", region = me.region, ruleset = me.ruleset, recipes = { [16994] = true } }
ns.db.characters["Player-1403-0000BBBB"] = { name = "Grokk", faction = "Horde", region = me.region, ruleset = me.ruleset, recipes = { [16990] = true } }
A.ForgetKnown()
local news = #ns.News.session
say("LF tailor to craft " .. VEST .. " have mats", "Asker One")
local asks = A.Asks()
check(#asks == 1 and asks[1].name == "Asker One" and asks[1].kind == "make" and asks[1].me and asks[1].spell == 18456, "a request the character can fulfil is listed")
check(#ns.News.session == news + 1 and ns.News.session[#ns.News.session].action == "crafters", "and said once in the news")
check(not holds(ns.db, "Asker", 0) and has(ns.News.session[#ns.News.session].text, "Truefaith"), "without who asks: the news are saved")
say("LF tailor to craft " .. VEST .. " have mats", "Asker One")
eq(#A.Asks(), 1, "the same again is the same")
say("LF " .. REAPER .. " crafter", "Asker Two")
asks = A.Asks()
check(#asks == 2 and asks[2].can[1] == "Bram" and not asks[2].me, "one another character of the account can fulfil")
eq(#ns.News.session, news + 1, "that one is only listed")
say("LF " .. CHAMP .. " crafter", "Asker Three")
eq(#A.Asks(), 2, "not what only a character of the other side can do")
say("WTB " .. VEST, "Buyer Two")
asks = A.Asks()
check(#asks == 3 and asks[3].kind == "buy", "who buys what you make comes last")
say("LF tailor", "Asker Four")
check(#A.Asks() == 4 and has(A.AskText(A.Asks()[1]), "Tailoring 300"), "who asks for the profession: " .. A.AskText(A.Asks()[1]))
say("LF enchanter", "Asker Five")
eq(#A.Asks(), 4, "enchanting's requests are the Services view's")
say("anyone can craft truefaith vestments? got the mats", "Asker Six")
check(A.Asks()[1].name == "Asker Six" and A.Asks()[1].spell == 18456, "a thing written without a link, by its name")
A.Reply(A.Asks()[1])
check(box().to == "Asker Six" and has(box().text, "I can make Truefaith Vestments") and has(box().text, ns.Coins(310000)), "the answer with both prices: " .. tostring(box().text))
check(A.Asks()[1].answered, "marked as answered")
for _, a in ipairs(A.Asks()) do
	if a.kind == "buy" then
		A.Reply(a)
		check(has(box().text, ns.Coins(450000)), "to who buys, its price: " .. tostring(box().text))
	elseif a.kind == "prof" then
		A.Reply(a)
		check(has(box().text, "tailor 300"), "to who asks for a tailor: " .. tostring(box().text))
	end
end
local before = #A.Asks()
A.Dismiss(A.Asks()[1])
eq(#A.Asks(), before - 1, "one dismissed goes")
mock.now = mock.now + A.EXPIRE + 1
eq(#A.Asks(), 0, "after a quarter of an hour they are gone")
for i = 1, 60 do say("LF tailor", "Flood " .. i) end
check(#A.Asks() <= A.ASKS, "no more than ASKS kept")
eq(#mock.chatSent, 0, "nothing was ever sent to the chat")

-- -------------------------------------------------------------- the page

local T, U = ns.Terminal, ns.ArtisansUI
local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function shown(col)
	local out = {}
	for _, b in ipairs(col.rows) do if b:IsShown() then out[#out + 1] = b end end
	return out
end
local function texts(col)
	local out = {}
	for _, b in ipairs(shown(col)) do out[#out + 1] = plain(b.left:GetText()) .. " | " .. plain(b.right:GetText()) end
	return table.concat(out, "\n")
end
do
	mock.now = mock.now + A.EXPIRE + 1
	say("Tailor 280 LFW", "Plain Tailor")
	say("LFW " .. VEST .. " your mats", "Shown It")
	settle()
	ns.Command("crafters")
	settle()
	local p = T.panes.crafters
	check(T.tab == "crafters" and p:IsShown() and T.TabShown("crafters") and T.frame.tabs.hire.label:GetText() == "Crafters" and T.frame.tabs.hire.underline:IsShown(), "/ac crafters opens the view, a tab of its own")
	eq(#shown(p.list), 7, "nothing searched: the seven professions")
	check(has(texts(p.list), "Tailoring | 2 crafters"), "with how many of each: " .. texts(p.list))
	check(has(texts(p.crafters), "Shown It") and plain(p.crafters.title:GetText()):upper() == "LAST SEEN", "and the last seen")
	check(not p.ask:IsShown() and not p.askNet:IsShown(), "nothing chosen: nothing to ask")
	-- A profession.
	for _, b in ipairs(p.list.rows) do if has(plain(b.left:GetText()), "Tailoring") then b:Click() break end end
	settle()
	check(U.entry and U.entry.slug == "tailoring" and p.name:GetText() == "Tailoring" and #shown(p.crafters) == 2, "a click: who has it")
	check(p.ask:IsShown(), "and the request ready")
	p.ask:Click()
	eq(box().text, "/2 LF tailor, tip", "written in the chat box")
	-- A thing searched by hand, chosen, its price, its crafters.
	p.search:SetText("vestm")
	p.search.OnTextChanged(p.search, true)
	settle()
	check(#shown(p.list) == 1 and has(texts(p.list), "Truefaith Vestments"), "searched: " .. texts(p.list))
	p.list.rows[1]:Click()
	settle()
	check(p.name:GetText() == "Truefaith Vestments" and has(p.cost:GetText(), ns.Coins(310000)) and has(p.verdict:GetText(), ns.Coins(450000)), "chosen: what the materials and the thing cost")
	check(has(texts(p.crafters), "can make it") and has(plain(p.crafters.rows[3].left:GetText()), "Tailoring 280: ask"), "who can, then who may: " .. texts(p.crafters))
	p.ask:Click()
	check(has(box().text, "LF tailor to make Truefaith Vestments"), "the request for it")
	p.crafters.rows[1]:Click()
	check(box().to and has(box().text, "Truefaith Vestments") and has(texts(p.crafters), box().to), "a click on one: the whisper, written")
	-- Right click: off the book.
	local gone = plain(p.crafters.rows[3].left:GetText()):match("^(%S+ %S+)")
	p.crafters.rows[3].OnClick(p.crafters.rows[3], "RightButton")
	settle()
	check(not book(gone) and A.Hidden(gone) and #shown(p.crafters) == 2, "a right click takes " .. gone .. " off")
	-- The requests: a click answers, a right click dismisses.
	say("LF tailor", "Wants Tailor")
	settle()
	check(has(texts(p.asks), "Wants Tailor is looking for"), "a request shows: " .. texts(p.asks))
	p.asks.rows[1]:Click()
	settle()
	check(box().to == "Wants Tailor" and has(texts(p.asks), "answered"), "a click: the reply written, marked")
	p.asks.rows[1].OnClick(p.asks.rows[1], "RightButton")
	settle()
	check(#A.Asks() == 0, "a right click: gone")
	-- A crafter's name: them, what they showed, a whisper on a click.
	A.Note("Zorina Vale", { profs = { tailoring = 300 }, spells = { 18456 } })
	p.search:SetText("zori")
	p.search.OnEnterPressed(p.search)
	settle()
	check(has(texts(p.list), "Zorina Vale") and has(texts(p.list), "crafter"), "a crafter found by name: " .. texts(p.list))
	p.list.rows[1]:Click()
	settle()
	check(U.entry and U.entry.who == "Zorina Vale" and p.name:GetText() == "Zorina Vale" and has(p.cost:GetText(), "One recipe") and p.ask:GetText() == "Tell me when they're back" and not p.askNet:IsShown(), "their card: " .. tostring(p.cost:GetText()))
	check(has(texts(p.crafters), "Zorina Vale") and has(texts(p.crafters), "Tailoring 300"), "and their row")
	p.ask:Click()
	settle()
	check(A.Waits("Zorina Vale") and p.ask:GetText() == "No longer tell me" and has(texts(p.crafters), "I'll tell you"), "waited for from their card: " .. texts(p.crafters))
	p.ask:Click()
	settle()
	check(not A.Waits("Zorina Vale") and not has(texts(p.crafters), "I'll tell you"), "and no longer")
	local shift = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	p.crafters.rows[1]:Click()
	IsShiftKeyDown = shift
	settle()
	check(A.Waits("Zorina Vale"), "with a shift-click on the row too")
	check(has(table.concat(U.CrafterLines(5)[1][4], " / "), "Shift-click: no longer tell me."), "said on hover")
	U.CrafterLines(5)[1][6]()
	settle()
	check(U.entry == nil and A.Book()["Zorina Vale"] == nil, "taken off the book: the page goes back")
	-- Escape empties the search; words with no recipe say so.
	p.search:SetText("qqqq")
	p.search.OnEnterPressed(p.search)
	settle()
	check(has(texts(p.list), "No recipe and no crafter with this name"), "nothing found: said")
	p.search.OnEscapePressed(p.search)
	settle()
	check(p.search:GetText() == "" and #shown(p.list) == 7, "Escape: the professions again")
	-- By an item's link, from the command and the item's page.
	ns.Command("crafters " .. CHAMP)
	settle()
	check(U.entry.spell == 16990 and p.name:GetText() == "Arcanite Champion" and p.search:GetText() == "Arcanite Champion", "/ac crafters [link]: chosen at once")
	T.ShowItem(14154)
	settle()
	local market = T.panes.market
	check(market.makers:IsShown() and market.makers:GetText() == "Who makes it · 2", "the item's page says how many can make it: " .. tostring(market.makers:GetText()))
	market.makers:Click()
	settle()
	check(T.tab == "crafters" and U.entry.spell == 18456, "and its button opens them")
	T.ShowItem(2447)
	settle()
	check(not market.makers:IsShown(), "not for what nobody makes")
	-- Scrolling a list longer than the room.
	for i = 1, 30 do say("Tailor " .. (100 + i) .. " LFW", "Scroll N" .. i) end
	T.ShowTab("crafters")
	U.Choose({ slug = "tailoring", name = "Tailoring" })
	settle()
	local room = p.crafters:Capacity()
	local top = plain(p.crafters.rows[1].left:GetText())
	eq(#shown(p.crafters), room, "as many as fit")
	p.crafters.rows[1].OnMouseWheel(p.crafters.rows[1], -1)
	settle()
	check(plain(p.crafters.rows[1].left:GetText()) ~= top, "the wheel moves the list")
	for _ = 1, 60 do p.crafters.rows[1].OnMouseWheel(p.crafters.rows[1], -1) end
	settle()
	eq(#shown(p.crafters), room, "and stops at the end")
	-- Every size: the parts one under the other, inside the pane.
	for _, size in ipairs({ { T.MIN_W, T.MIN_H }, { 738, 476 }, { 819, 522 }, { 1400, 888 } }) do
		T.Resize(size[1], size[2])
		settle()
		local at = size[1] .. "x" .. size[2] .. ": "
		local w, h = p.w, p.h
		local net = p.netTop
		check(-p.list.y + 20 + p.list:Capacity() * 20 <= net + 1 and net + U.P.netH <= h + 1, at .. "the list above the network's card, the card inside: " .. table.concat({ p.list.y, p.list:Capacity(), net, h }, " "))
		check(-p.crafters.y + 20 + p.crafters:Capacity() * 20 <= -p.asks.y and -p.asks.y + 20 + p.asks:Capacity() * 20 <= h + 1, at .. "the crafters above the requests, both inside")
		check(p.crafters:Capacity() >= 3 and p.asks:Capacity() >= 2 and p.list:Capacity() >= 7, at .. "room for some of each")
		check(U.P.rx + p.crafters.width <= w + 1, at .. "the width too: " .. w)
	end
	T.Resize(819, 522)
	-- Off: said, with its button.
	A.SetOn(false)
	settle()
	check(p.name:GetText() == "The book is off" and p.ask:IsShown() and p.ask:GetText() == "Turn the book on" and has(texts(p.crafters), "remembers nobody"), "off: said")
	p.ask:Click()
	settle()
	check(A.On(), "and turned on from there")
	-- In every language each text comes out, none with a hole.
	for _, lang in ipairs({ "it", "de", "fr", "es", "en" }) do
		ns.SetLanguage(lang)
		for _, e in ipairs({ false, { slug = "tailoring", name = "x" }, vest, A.Entry(16990) }) do
			U.entry = e or nil
			U.Refresh()
			settle()
			for _, t in ipairs({ p.name:GetText(), p.cost:GetText(), p.verdict:GetText(), p.ask:GetText(), texts(p.list), texts(p.crafters), texts(p.asks), p.net:GetText(), p.netTitle:GetText() }) do
				check(t and not t:find("%%[ds]") and not t:find("nil"), lang .. ": " .. tostring(t))
			end
		end
	end
	eq(#mock.chatSent, 0, "and still nothing was sent")
	T.frame:Hide()
end

-- --------------------------------------- «tell me when they are back»
do
	ERR_FRIEND_ONLINE_SS = "|Hplayer:%s|h[%s]|h has come online."
	ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
	ns.db.news, mock.onScreen, mock.sounds = nil, {}, 0
	A.Note("Borin Ashvale", { profs = { tailoring = 300 }, spells = { 18456 } })
	A.Note("Elda Marsh", { profs = { alchemy = 300 } })
	local said = function(text, who) A.OnChat("CHAT_MSG_CHANNEL", text, who, nil, "2. Trade - City", nil, nil, 0, 2, "Trade - City") end
	said("anyone for a dungeon tonight?", "Borin Ashvale")
	check(#ns.News.Items() == 0 and #mock.onScreen == 0, "nobody waited for: nothing said")
	check(A.Wait("Nobody Known", 18456) == false, "who is not in the book cannot be waited for")
	check(A.Wait("Borin Ashvale", 18456) and A.Waits("Borin Ashvale") and not A.Waits("Elda Marsh"), "waited for, for a thing")
	said("anyone for a dungeon tonight?", "Elda Marsh")
	check(#ns.News.Items() == 0, "another one writes: not them")
	said("anyone for a dungeon tonight?", "Borin Ashvale")
	local news = ns.News.Items()
	check(#news == 1 and news[1].text == "The crafter you were waiting for is online: Truefaith Vestments." and news[1].action == "back", "whatever they write, they are back: " .. tostring(news[1] and news[1].text))
	check(not holds(ns.db.news, "Borin", 0), "the saved news without the name")
	check(#mock.onScreen == 1 and mock.onScreen[1] == "Borin Ashvale is online: Truefaith Vestments" and mock.sounds == 1, "with it in the middle of the screen, and a sound: " .. tostring(mock.onScreen[1]))
	check(not A.Waits("Borin Ashvale"), "once")
	said("lfm one more", "Borin Ashvale")
	check(#ns.News.Items() == 1 and #mock.onScreen == 1, "and no more")
	-- The click: the thing they are wanted for, with them under it.
	ns.News.Open(news[1])
	settle()
	check(T.tab == "crafters" and U.entry and U.entry.spell == 18456 and has(texts(T.panes.crafters.crafters), "Borin Ashvale"), "a click on the news: the page on the thing")
	-- They leave before the news are read: waited for again; read, not.
	A.Wait("Elda Marsh")
	mock.fire("CHAT_MSG_SYSTEM", "|Hplayer:Elda Marsh|h[Elda Marsh]|h has come online.")
	check(ns.News.Items(1)[1].text == "The crafter you were waiting for is online." and not A.Waits("Elda Marsh"), "a friend's own notice from the game counts")
	A.Left("Elda Marsh")
	check(A.Waits("Elda Marsh") and #ns.News.Items() == 0, "gone before you read it: waited for again, the news gone")
	mock.fire("CHAT_MSG_SYSTEM", "|Hplayer:Elda Marsh|h[Elda Marsh]|h has come online.")
	ns.News.Open(ns.News.Items(1)[1])
	settle()
	check(U.entry and U.entry.who == "Elda Marsh", "a click with no thing: them")
	A.Left("Elda Marsh")
	check(not A.Waits("Elda Marsh"), "read, then gone: enough")
	-- Written to and not in the game: waited for by itself, and said.
	mock.onScreen = {}
	A.Whisper("Borin Ashvale", { spell = 18456, name = "Truefaith Vestments" })
	mock.fire("CHAT_MSG_SYSTEM", "No player named 'Elda Marsh' is currently playing.")
	check(not A.Waits("Elda Marsh"), "another name: nothing")
	mock.fire("CHAT_MSG_SYSTEM", "No player named 'Borin Ashvale' is currently playing.")
	check(A.Waits("Borin Ashvale") and A.Book()["Borin Ashvale"].b.s == 18456 and has(mock.onScreen[1], "Borin Ashvale is not in the game: I will tell you"), "waited for by itself: " .. tostring(mock.onScreen[1]))
	A.Whisper("Elda Marsh", {})
	mock.now = mock.now + 700
	mock.fire("CHAT_MSG_SYSTEM", "No player named 'Elda Marsh' is currently playing.")
	check(not A.Waits("Elda Marsh"), "a whisper of long ago says nothing")
	-- The mark goes with the entry, and holds it when the book is full.
	A.Hide("Borin Ashvale")
	check(not A.Waits("Borin Ashvale"), "off the book: no longer waited for")
	A.Wait("Elda Marsh")
	local book, most = A.Book(), A.MAX
	A.MAX = 2
	for i = 1, 3 do book["Later " .. string.char(64 + i)] = { t = mock.now + i, p = {} } end
	A.Trim(mock.now + 10)
	A.MAX = most
	check(A.Waits("Elda Marsh"), "a full book keeps who is waited for")
	book["Elda Marsh"].b = "broken"
	A.Trim()
	check(not A.Waits("Elda Marsh"), "a damaged mark goes")
	eq(#mock.chatSent, 0, "nothing sent to anybody")
	ERR_FRIEND_ONLINE_SS, ERR_CHAT_PLAYER_NOT_FOUND_S = nil, nil
	T.frame:Hide()
end

-- Nothing of a request is kept in the saved data: names only in the book.
check(not holds(ns.db, "Asker", 0) and not holds(ns.db, "Flood", 0), "who asks is not kept in the saved data")
check(A.SelftestRow().ok and has(A.SelftestRow().x, "crafters"), "the self-test's row")
check(#(ns.db.errors or {}) == 0, "no error recorded: " .. tostring(ns.db.errors and ns.db.errors[1] and (ns.db.errors[1].msg or ns.db.errors[1])))

io.write(string.format("artisans tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
