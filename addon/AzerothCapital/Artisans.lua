-- Azeroth Capital — who can make it. A book of the crafters seen in the
-- chat, for every profession, and what having something made is worth.
--
--  * What is read: the public lines of the chat (channels, say, yell, the
--    guild's), never a whisper. An offer («[Tailoring] LFW, your mats») is
--    kept in the book: the crafter's name as the game gives it, when they
--    were last seen, their professions, the recipes and items they linked.
--    When you open the profession another player linked, the recipes the
--    game lists as theirs are kept too.
--  * A request («LF blacksmith», «LF [item] crafter», «WTB [item]») that a
--    character of yours can fulfil is listed, with the answer ready.
--  * The price: the materials at your auction house, what the thing costs
--    there already made, and so the most a fee can be before buying it made
--    is better.
--
-- Nothing is ever sent from here: a whisper or a request is written in the
-- chat box and the player presses Enter. The book stays in this account's
-- saved data, for the characters of one realm and side; a name goes 30 days
-- after it was last seen (as every other player's name here), and the
-- switch in the options (`crafters` = false) clears it all. The requests
-- live in memory only.

local _, ns = ...
local A = { asks = {}, stats = { offers = 0, asks = 0, read = 0 } }
ns.Artisans = A

local function T(it, en) return ns.T(it, en) end
-- The language what is written to others is in (Services.lua's rule: in
-- English, unless they wrote in Italian or in the addon's own language).
local function TL(lang, it, en)
	if lang == "it" then return it end
	if lang == "en" then return en end
	return ns.T(it, en)
end
local function OUT(lang)
	if lang == "it" then return "it" end
	if lang and lang ~= "en" and lang == ns.Language() then return lang end
	return "en"
end

-- The book: KEEP seconds after they were last seen a crafter goes; MAX
-- crafters a realm and side, the one seen longest ago leaves; MAX_R recipes
-- and MAX_I items each. LINKS read in one message. The requests: the same
-- one within DEDUPE seconds is one, it goes after EXPIRE, ASKS at most;
-- a news item for one at most every ALERT seconds.
A.KEEP, A.MAX, A.MAX_R, A.MAX_I, A.LINKS = 30 * 86400, 400, 700, 60, 12
A.DEDUPE, A.EXPIRE, A.ASKS, A.ALERT = 300, 900, 30, 60
A.ASKS_EACH = 5 -- requests of one player in the list: the sixth takes the place of their first
-- The crafter's «seen» is moved on at most once in this time.
A.FRESH = 60

-- ------------------------------------------------------- the professions

-- The professions that make something for others, and the game's skill line
-- of each (a profession's link carries it).
A.CRAFTS = { "alchemy", "blacksmithing", "cooking", "enchanting", "engineering", "leatherworking", "tailoring" }
local LINE = { [171] = "alchemy", [164] = "blacksmithing", [185] = "cooking", [333] = "enchanting", [202] = "engineering", [165] = "leatherworking", [197] = "tailoring" }
local IS_CRAFT = {}
for _, slug in ipairs(A.CRAFTS) do IS_CRAFT[slug] = true end

-- The professions and who has them as players write them, folded
-- (Services.lua S.Fold: lower case, no accents), in the five languages.
local WORD = {}
for slug, words in pairs({
	alchemy = "alchemist alchemists alch alchemy alchimista alchimisti alchimia alchemistin alchi alchemie alchimiste alchimistes alchimie alquimista alquimistas alquimia",
	blacksmithing = "blacksmith blacksmiths bs blacksmithing smith weaponsmith armorsmith swordsmith hammersmith axesmith fabbro fabbri forgiatura schmied schmiede "
		.. "schmiedekunst waffenschmied rustungsschmied forgeron forgerons forge herrero herreros herreria",
	cooking = "cook cooking chef cuoco cuochi cucina koch kochkunst cuisinier cuisine cocinero cocina",
	enchanting = "enchanter enchanters chanter enchanting incantatore incantatori incantamento verzauberer vz verzauberkunst enchanteur enchanteurs enchantement "
		.. "encantador encantadores encantamiento",
	engineering = "engineer engineers engi engineering ingegnere ingegneri ingegneria ingenieur ingi ingenieurskunst ingenieurs ingenierie ingeniero ingenieros ingenieria",
	leatherworking = "leatherworker leatherworkers lw leatherworking conciatore conciatori conciatura lederer lederverarbeiter lederverarbeitung travailleurcuir "
		.. "tdc peletero peleteros peleteria",
	tailoring = "tailor tailors tailoring sarto sarti sarta sartoria schneider schneiderei couturier couturiers couture sastre sastres sastreria",
}) do
	for w in words:gmatch("%S+") do WORD[w] = slug end
end
-- A profession of more than one word, as one: what is read, what it is read
-- as, in turns.
local PHRASES = { " xmute ", " transmute ", " travailleur du cuir ", " travailleurcuir ", " travail du cuir ", " travailleurcuir ", " looking for work ", " lfw ", " lf work ", " lfw ",
	" looking for crafter ", " lf crafter ", " looking for a crafter ", " lf crafter " }
-- What comes after a profession's word that is not a crafter («LF tailoring
-- mats», «WTB enchanting recipes»).
local GOODS = {}
for w in ("mats materials material mat recipe recipes pattern patterns plans plan schematic schematics formula formulas trainer guide leveling lvling book books "
	.. "bag bags materiali ricetta ricette rezept rezepte recette recettes receta recetas materialien compos rod rods hammer"):gmatch("%S+") do GOODS[w] = true end

-- ------------------------------------------------------------- the words

local function set(words)
	local out = {}
	for w in words:gmatch("%S+") do out[w] = true end
	return out
end
-- Asking for someone or something, and among those what buys.
local BUY = set("wtb buying lf need needs needing looking cerco compro serve servirebbe suche such kaufe brauche brauch cherche recherche achete besoin busco necesito lfc")
local WHO = set("any anyone anybody someone somebody who qualcuno qualche chi jemand wer quelqu qui alguien algun quien")
-- Goods bought, whoever writes («WTB [Rune Thread]» beside a tailor's link).
local GOODS_BUY = set("wtb buying compro kaufe achete")
-- Selling: what follows is goods, not a craft.
local SELL = set("wts wtt sell selling vendo verkaufe vk vends vente")
-- Said after the person: «tailor needed», «Schneider gesucht».
local WANTED = set("needed wanted gesucht here online around available da disponibile dispo")
-- With one's skill, an offer: «Tailor 300 available».
local READY = set("available disponibile dispo disponible verfugbar")
-- Making it.
local CRAFTY = set("make made making makes combine combined transmute xmute create creates creare crea creato fabbricare fa fai fare herstellen herstellt stellt "
	.. "machen macht bauen fabriquer fabrique faire fait fabricar fabrica hacer hace hecho")
-- The one writing offers, whatever else they say: «LFW», «anyone need a
-- tailor?».
local FIRM = { " lfw ", " anyone need ", " anyone needs ", " anybody need ", " anybody needs ", " who needs ", " need anything ", " need something ", " if you need ",
	" need any crafts ", " need crafts ", " need any craft ", " do you need ", " qualcuno ha bisogno ", " chi ha bisogno ", " se vi serve ", " se ti serve ", " serve qualcosa ",
	" braucht jemand ", " braucht wer ", " wer braucht ", " falls jemand ", " quelqu un a besoin ", " qui a besoin ", " si besoin ", " alguien necesita ", " quien necesita ",
	" si necesitas " }
-- An offer, when nothing asks.
local OFFER = { " can craft ", " i craft ", " crafting ", " crafts ", " craft for ", " your mats ", " ur mats ", " your materials ", " free craft ", " tips appreciated ",
	" tips welcome ", " tip appreciated ", " tips ", " for tip ", " for a tip ", " offering ", " open for ", " taking orders ", " orders ", " all recipes ", " most recipes ",
	" service ", " services ", " at your service ",
	" posso creare ", " posso craftare ", " posso fare ", " so fare ", " creo ", " crafto ", " offro ", " vostri materiali ", " tuoi materiali ", " vostri mats ", " tuoi mats ",
	" mance ", " servizio ",
	" biete ", " stelle her ", " kann herstellen ", " eure mats ", " deine mats ", " trinkgeld ", " crafte ",
	" propose ", " je craft ", " je fabrique ", " vos compos ", " tes compos ", " vos mats ", " tes mats ", " pourboire ",
	" ofrezco ", " fabrico ", " hago ", " tus mats ", " vuestros mats ", " tus materiales ", " propina " }

-- Who recruits for a guild, or fills a group, wants the player and not a craft.
local RECRUITS = { " guild ", " gilda ", " gilde ", " guilde ", " hermandad ", " gremio ", " recruit", " reclut", " rekrut", " recrut", " lfm " }

local function any(s, list)
	for _, w in ipairs(list) do
		if s:find(w, 1, true) then return true end
	end
	return false
end

-- A cheap look before reading: a link, or a piece of a profession's word or
-- of a request's («lf » alone is every group's: with craft).
local STEMS = { "|H", "smith", "tailor", "leatherw", "engi", "alch", "nchant", "ncant", "erzaub", "craft", " bs", " lw", "bs ", "lw ", "lfw", "schmied", "schneider", "leder",
	"fabbro", "forgi", "sart", "concia", "ngegner", "forgeron", "coutur", "cuir", "tdc", "herrer", "sastre", "peleter", "ingeni", "alquim", "wtb", "cook", "koch", "cuoc", "cuisin",
	"cociner", "vz", "ingi", "chanter", "transmut", "xmute" }
local function mayMatter(msg)
	local low = msg:lower()
	for _, w in ipairs(STEMS) do
		if w == "|H" and msg:find("|H", 1, true) or w ~= "|H" and low:find(w, 1, true) then return true end
	end
	return false
end

-- ------------------------------------------------------- reading a line

local function valid(id)
	id = tonumber(id)
	return id and id >= 1 and id <= 2147483647 and id or nil
end

-- What a line of chat says: { offer = true with profs = { [slug] = skill or
-- 0 }, spells = { id… }, items = { id… } }, or { asks = { { kind = "make" |
-- "buy" | "prof", spell | item | slug, name } } }; `lang` the language it is
-- written in when it shows. nil when it says nothing of a craft. `guid`: the
-- writer's, so that a profession's link counts for its owner only. `names`:
-- the recipes to look for by name in a request without links ({ name folded
-- → spell }).
function A.Read(msg, guid, names)
	local S = ns.Services
	if type(msg) ~= "string" or not (S and S.Fold) then return nil end
	msg = S.Cut(msg, S.MAX_READ)
	if not mayMatter(msg) then return nil end
	local links, trades, linked = {}, {}, false
	local text = msg:gsub("|cn[^:|]*:", ""):gsub("|H(%a+):([^|]*)|h(.-)|h", function(kind, data, shown)
		if #links >= A.LINKS then return " " end
		shown = S.Readable(shown):gsub("^%[", ""):gsub("%]$", ""):gsub("^%s+", ""):gsub("%s+$", "")
		local link
		if kind == "trade" then
			local owner, line = data:match("^(Player%-[^:]+):%d+:(%d+)")
			linked = true
			-- Another player's profession shown around is nobody's offer.
			if owner and type(guid) == "string" and guid:find("^Player%-") and owner ~= guid then return " " end
			local slug = ns.ProfessionSlug and ns.ProfessionSlug(shown) or (line and LINE[tonumber(line)]) or nil
			if not (slug and IS_CRAFT[slug]) then return " " end
			trades[#trades + 1] = slug
			link = { trade = slug }
		elseif kind == "enchant" or kind == "spell" or kind == "tradeskill" then
			link = { spell = valid(data:match("^(%d+)")), name = shown:match("^[^:]+:%s*(.+)$") or shown }
			if not link.spell then return " " end
		elseif kind == "item" then
			-- («Plans: …», «Recipe: …»: the sheet that teaches it is goods.)
			link = { item = valid(data:match("^(%d+)")), name = shown, sheet = shown:find("^[^:]+: ") ~= nil }
			if not link.item then return " " end
		else
			return " "
		end
		links[#links + 1] = link
		return " zqk" .. #links .. " "
	end)
	-- (The question mark goes with the folding: kept as a word.)
	local question = text:find("?", 1, true) ~= nil
	local s = S.Fold(S.Readable(text))
	for i = 1, #PHRASES, 2 do s = s:gsub(PHRASES[i], PHRASES[i + 1]) end
	local words = {}
	for w in s:gmatch("%S+") do words[#words + 1] = w end

	local out = { profs = {}, spells = {}, items = {}, asks = {}, lang = S.LanguageOf and S.LanguageOf(s) or nil }
	local firm = #trades > 0 or any(s, FIRM)
	local offers = firm or any(s, OFFER)
	local crafty = false
	for _, w in ipairs(words) do
		if CRAFTY[w] or w:find("^craft") then crafty = true break end
	end
	-- A profession named: whether it is asked for (a word of asking up to
	-- four words before it, or «needed» just after), its skill beside it.
	local wanted, named = {}, {}
	local function skill(i)
		for _, j in ipairs({ i + 1, i - 1 }) do
			local n = words[j] and tonumber((words[j]:gsub("%+", "")))
			if n and n >= 75 and n <= 300 and n % 1 == 0 then return n end
		end
		return 0
	end
	for i, w in ipairs(words) do
		local slug = WORD[w]
		if slug and not GOODS[words[i + 1] or ""] then
			local ask = false
			for j = i - 1, math.max(1, i - 4), -1 do
				local b = words[j]
				if SELL[b] or b:find("^zqk") then break end
				if BUY[b] or WHO[b] then ask = true break end
			end
			if not ask then
				local a = words[i + 1]
				if a and WANTED[a] and (question or a == "needed" or a == "wanted" or a == "gesucht") then ask = true end
				if #words <= 2 and question then ask = true end
			end
			-- («LFW» is no «LF»: a firm offer asks for nothing.)
			if ask and not firm then
				wanted[#wanted + 1] = slug
			else
				named[slug] = math.max(named[slug] or 0, skill(i))
			end
		end
	end
	if not offers and not question and #wanted == 0 then
		local ready, known = false, false
		for _, w in ipairs(words) do ready = ready or READY[w] or false end
		for _, n in pairs(named) do known = known or n > 0 end
		offers = ready and known
	end
	-- Each link by the last word before it that asks or sells.
	local mode, bought, goods = nil, false, false
	for i, w in ipairs(words) do
		local n = tonumber(w:match("^zqk(%d+)$"))
		local l = n and links[n]
		if BUY[w] or WHO[w] then
			mode, bought, goods = "ask", BUY[w] or false, GOODS_BUY[w] or false
		elseif SELL[w] then
			mode, goods = "sell", false
		elseif l and l.trade then
			named[l.trade] = math.max(named[l.trade] or 0, skill(i))
		elseif l and l.spell then
			if not firm and (mode == "ask" or (mode == nil and question and not offers)) then
				out.asks[#out.asks + 1] = { kind = "make", spell = l.spell, name = l.name }
			else
				out.spells[#out.spells + 1] = l.spell
			end
		elseif l and l.item and not l.sheet then
			if firm then
				if not goods and (mode ~= "sell" or crafty) then out.items[#out.items + 1] = l.item end
			elseif mode == "ask" or (mode == nil and question and crafty) then
				local make = crafty or #wanted > 0
				if make or bought then out.asks[#out.asks + 1] = { kind = make and "make" or "buy", item = l.item, name = l.name } end
			elseif offers and (mode ~= "sell" or crafty) then
				out.items[#out.items + 1] = l.item
			end
		end
	end
	-- A request with the thing written, not linked: a recipe of yours by its
	-- name.
	if #out.asks == 0 and not firm and #links == 0 and names and (#wanted > 0 or mode == "ask" and (bought or crafty)) then
		local best
		for name, spell in pairs(names) do
			-- («arcanite transmute» is said for «Transmute: Arcanite».)
			local turned = name:match("^ transmute (.+ )$")
			if (not best or #name > #best) and (s:find(name, 1, true) or turned and s:find(" " .. turned .. "transmute ", 1, true)) then best = name end
			if best == name then out.asks[1] = { kind = (crafty or #wanted > 0) and "make" or "buy", spell = spell, name = best:gsub("^ ", ""):gsub(" $", "") } end
		end
	end
	if #out.asks == 0 and not any(s, RECRUITS) and not s:find(" lf%dm ") then
		for _, slug in ipairs(wanted) do out.asks[#out.asks + 1] = { kind = "prof", slug = slug } end
	end
	-- An offer: a profession linked, or named with words of offering; the
	-- recipes linked without asking.
	if #out.asks == 0 or firm then
		if offers then
			for slug, n in pairs(named) do out.profs[slug] = n end
		end
		out.offer = next(out.profs) ~= nil or #out.spells > 0 or #out.items > 0
	end
	if firm then out.asks = {} end
	if not out.offer and #out.asks == 0 then return nil end
	out.linked = linked or nil
	return out
end

-- ------------------------------------------------------------- the book

local marks -- whether a crafter of any book is waited for (A.Wait); nil: to look again

-- The characters a crafter can meet: the region, the ruleset and the side
-- (Blackwater's own house has both sides': the character's counts).
function A.Key()
	local key = ns.Scan and ns.Scan.Market and ns.Scan.Market() or "eu/normal/alliance"
	return (key:gsub("/neutral$", "/" .. ((UnitFactionGroup and UnitFactionGroup("player")) or "alliance"):lower()))
end

function A.On()
	return ns.db ~= nil and ns.db.settings.crafters ~= false
end

-- The book on or off; off forgets every name.
function A.SetOn(on)
	if not ns.db then return false end
	if on then
		ns.db.settings.crafters = nil
		-- (The network left on with the book off: it starts now.)
		if ns.Network and ns.Network.On() then ns.Network.Start() end
	else
		-- (The orders open are called off while the network can still say it;
		-- its names live in the book.)
		if ns.Orders then ns.Orders.Drop() end
		if ns.Network then ns.Network.SetOn(false) end
		ns.db.settings.crafters = false
		ns.db.crafters, ns.db.craftersHidden = nil, nil
		A.asks = {}
		A.back, marks = nil, nil
		if ns.News and ns.News.Forget then
			ns.News.Forget("crafterback")
			ns.News.Forget("craftask")
			ns.News.Forget("craftanswer")
		end
	end
	A.Changed()
	return A.On()
end

local NONE = {}
function A.Book(create)
	local db = ns.db
	if not db then return NONE end
	if type(db.crafters) ~= "table" then
		if not create then return NONE end
		db.crafters = {}
	end
	local key = A.Key()
	if type(db.crafters[key]) ~= "table" then
		if not create then return NONE end
		db.crafters[key] = {}
	end
	return db.crafters[key]
end

function A.Count()
	local n = 0
	for _ in pairs(A.Book()) do n = n + 1 end
	return n
end

-- Drops who was not seen for 30 days, then the longest unseen past MAX; the
-- names hidden, 30 days after they were last seen. Returns how many are
-- kept in every book.
function A.Trim(now)
	local db = ns.db
	if not db then return 0 end
	now = now or ns.Now()
	marks = nil
	local total = 0
	local books = type(db.crafters) == "table" and db.crafters or nil
	for key, book in pairs(books or NONE) do
		local n = 0
		for name, r in pairs(type(book) == "table" and book or NONE) do
			local t = type(r) == "table" and tonumber(r.t)
			if type(name) ~= "string" or not t or now - t > A.KEEP then
				book[name] = nil
			else
				-- (What a damaged file has in place of numbers.)
				n = n + 1
				r.t, r.n, r.d = t, tonumber(r.n), tonumber(r.d)
				if type(r.b) ~= "table" then r.b = nil end
				if type(r.p) ~= "table" then r.p = {} end
				for slug, skill in pairs(r.p) do r.p[slug] = tonumber(skill) or 0 end
			end
		end
		if n > A.MAX then
			local list = {}
			-- (Who is waited for stays, however long unseen.)
			for name, r in pairs(book) do list[#list + 1] = { name, r.b and now + 1 or r.t } end
			table.sort(list, function(a, b)
				if a[2] ~= b[2] then return a[2] > b[2] end
				return a[1] < b[1]
			end)
			for i = A.MAX + 1, #list do book[list[i][1]] = nil end
			n = A.MAX
		end
		if n == 0 then books[key] = nil end
		total = total + n
	end
	if books and next(books) == nil then db.crafters = nil end
	local hidden = type(db.craftersHidden) == "table" and db.craftersHidden or nil
	for name, at in pairs(hidden or NONE) do
		if type(name) ~= "string" or now - (tonumber(at) or 0) > A.KEEP then hidden[name] = nil end
	end
	if hidden and next(hidden) == nil then db.craftersHidden = nil end
	return total
end

-- A crafter the player does not want to see again.
function A.Hide(name)
	local db = ns.db
	if not (db and type(name) == "string") then return end
	if type(db.craftersHidden) ~= "table" then db.craftersHidden = {} end
	db.craftersHidden[name] = ns.Now()
	A.Book()[name], marks = nil, nil
	if A.back and A.back.name == name then
		A.back = nil
		if ns.News and ns.News.Forget then ns.News.Forget("crafterback") end
	end
	for i = #A.asks, 1, -1 do
		if A.asks[i].name == name then table.remove(A.asks, i) end
	end
	if ns.Orders then ns.Orders.Drop(name) end
	A.Changed()
end

function A.Hidden(name)
	local h = ns.db and ns.db.craftersHidden
	return type(h) == "table" and h[name] ~= nil or false
end

-- A list of numbers kept as one text (" 2330 2332 "): the saved file stays
-- small, and looking for one is one search.
local function hasNumber(s, id)
	return type(s) == "string" and id ~= nil and s:find(" " .. id .. " ", 1, true) ~= nil
end
A.HasNumber = hasNumber
local function countOf(s)
	if type(s) ~= "string" then return 0 end
	return (select(2, s:gsub("%d+", "")))
end
local function addNumbers(s, ids, max)
	local n
	for _, id in ipairs(ids) do
		id = valid(id)
		if id and not hasNumber(s, id) then
			n = n or countOf(s)
			if n >= max then break end
			s, n = (s or " ") .. string.format("%d ", id), n + 1
		end
	end
	return s
end

local function without(s, gone)
	if type(s) ~= "string" then return s end
	local keep = {}
	for id in s:gmatch("%d+") do
		if not gone(tonumber(id)) then keep[#keep + 1] = id end
	end
	return keep[1] and " " .. table.concat(keep, " ") .. " " or nil
end

-- The profession of a recipe: the index's, the game's own table
-- (SkillData.lua) or the account's catalogue; nil when none says.
local function craftOf(spell)
	local e = A.index and A.index.bySpell[spell]
	if e and e.slug then return e.slug end
	local P = ns.Planner
	for _, slug in ipairs(P and P.Thresholds and A.CRAFTS or NONE) do
		if P.Thresholds(slug)[spell] then return slug end
	end
	e = A.Entry(spell)
	return e and e.slug or nil
end

-- How many recipes and items a crafter showed.
function A.Recipes(r) return countOf(r.r) + countOf(r.i) end

-- Who is no other crafter: the account's own characters («Name» or «Name
-- Surname», as the chat writes them).
local function mine(name)
	for _, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or NONE) do
		if type(c) == "table" and type(c.name) == "string" and (name == c.name or type(c.surname) == "string" and name == c.name .. " " .. c.surname) then return true end
	end
	return ns.Rivals ~= nil and ns.Rivals.Mine ~= nil and (ns.Rivals.Mine(name)) or false
end
A.IsMine = mine

-- Keeps what is known of a crafter: `o` = { profs = { [slug] = skill },
-- spells, items, lang, window = slug (the whole list of a profession, read
-- from its window: it takes the old one's place), all (`profs` are all
-- their professions, as the network says them: one it does not name was
-- left, and its recipes with it) }. Returns the record, nil when it is not
-- one to keep.
function A.Note(name, o, now)
	name = ns.Rivals and ns.Rivals.Clean and ns.Rivals.Clean(name) or nil
	if not (name and A.On()) or mine(name) then return nil end
	now = now or ns.Now()
	local db = ns.db
	if A.Hidden(name) then
		db.craftersHidden[name] = now
		return nil
	end
	local book = A.Book(true)
	local r = book[name]
	local fresh = type(r) ~= "table"
	if fresh then
		r = { t = now, p = {} }
		book[name] = r
	end
	local changed = fresh
	if now - (tonumber(r.t) or 0) >= A.FRESH then r.t, changed = now, true end
	if type(r.p) ~= "table" then r.p = {} end
	-- What they no longer have goes before what they have is written.
	local left = {}
	if o.all and o.profs and next(o.profs) then
		for slug in pairs(r.p) do if o.profs[slug] == nil then left[slug] = true end end
		for slug in pairs(left) do
			r.p[slug], changed = nil, true
			if type(r.w) == "table" then r.w[slug] = nil end
		end
	end
	if o.window then left[o.window] = true end
	if next(left) then
		r.r = without(r.r, function(spell) return left[craftOf(spell) or ""] == true end)
		r.i = without(r.i, function(item)
			local makers = A.MakersOf(item)
			for _, e in ipairs(makers) do if not left[e.slug or ""] then return false end end
			return #makers > 0
		end)
	end
	-- (A skill the game says is the skill, higher or lower than the one
	-- written in the chat; one written in the chat only ever raises it.)
	for slug, n in pairs(o.profs or NONE) do
		n = tonumber(n) or 0
		local told = n > 0 and (o.all or o.window == slug)
		if IS_CRAFT[slug] and (not r.p[slug] or n > r.p[slug] or told and n ~= r.p[slug]) then r.p[slug], changed = n, true end
	end
	local spells, items = addNumbers(r.r, o.spells or NONE, A.MAX_R), addNumbers(r.i, o.items or NONE, A.MAX_I)
	if spells ~= r.r or items ~= r.i then r.r, r.i, changed = spells, items, true end
	if o.lang and o.lang ~= r.l then r.l = o.lang end
	-- (`n`: when the network heard them, Network.lua.)
	if o.net then r.n = now end
	if o.window then
		r.w = type(r.w) == "table" and r.w or {}
		r.w[o.window] = now
	end
	if fresh and A.Count() > A.MAX then A.Trim(now) end
	if changed then A.Changed() end
	return r
end

-- ------------------------------------------- what makes what: the recipes

-- The recipes of the account's catalogue (learned by a character or listed
-- by a profession's window): what each makes.
local function catalogued(spell)
	local db = ns.db
	if not db then return nil end
	for _, set in ipairs({ db.schematics or NONE, db.unlearned or NONE, db.effects or NONE }) do
		local s = set[spell]
		if type(s) == "table" and type(s.r) == "table" then return s end
	end
	return nil
end

local function spellName(spell)
	local get = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
	if type(get) ~= "function" then return nil end
	local ok, name = pcall(get, spell)
	return ok and type(name) == "string" and name ~= "" and not ns.Secret(name) and ns.Plain(name) or nil
end

-- Every recipe of the game that makes something for others, by the spells
-- the game's own table lists (SkillData.lua) and what the client says of
-- each: { spell, name, low (folded for the search), out (the item, nil for
-- an enchantment), slug }. Read once a session, on demand (the page opened,
-- the network), a few a frame; meanwhile the account's catalogue.
A.index = nil
local waiting = {}
function A.Index(done)
	local ix = A.index
	if ix then
		if done then
			if ix.reading then waiting[#waiting + 1] = done else done(ix) end
		end
		return ix
	end
	ix = { list = {}, bySpell = {}, byItem = {}, reading = true }
	A.index = ix
	if done then waiting[#waiting + 1] = done end
	local S = ns.Services
	local function add(spell, name, out, slug)
		if ix.bySpell[spell] or not name then return end
		local e = { spell = spell, name = name, low = S.Fold(name), out = out, slug = slug }
		ix.bySpell[spell] = e
		ix.list[#ix.list + 1] = e
		if out then
			ix.byItem[out] = ix.byItem[out] or {}
			table.insert(ix.byItem[out], e)
		end
	end
	for _, set in ipairs({ ns.db and ns.db.schematics or NONE, ns.db and ns.db.unlearned or NONE, ns.db and ns.db.effects or NONE }) do
		for spell, s in pairs(set) do
			local slug = type(s) == "table" and ns.ProfessionSlug(s.prof) or nil
			if slug and IS_CRAFT[slug] and tonumber(spell) then
				local name = type(s.name) == "string" and s.name ~= "" and ns.Plain(s.name) or spellName(spell)
				add(tonumber(spell), name, tonumber(s.out), slug)
			end
		end
	end
	local P, C = ns.Planner, C_TradeSkillUI
	local function read(pause)
		for _, slug in ipairs(A.CRAFTS) do
			local n, found = 0, 0
			local ids = {}
			for spell in pairs(P and P.Thresholds and P.Thresholds(slug) or NONE) do ids[#ids + 1] = spell end
			table.sort(ids)
			for _, spell in ipairs(ids) do
				if not (C and C.GetRecipeSchematic and ns.SchematicOf) then break end
				n = n + 1
				if not ix.bySpell[spell] then
					local ok, made, effect = pcall(ns.SchematicOf, C, spell)
					if ok and (made or effect) then
						found = found + 1
						add(spell, spellName(spell), made and tonumber(made.out) or nil, slug)
					end
				end
				if n == 60 and found == 0 and #ix.list == 0 then break end -- this client answers for none
				if n % 15 == 0 then pause() end
			end
			pause()
		end
		ix.reading = false
		local list = waiting
		waiting = {}
		for _, f in ipairs(list) do ns.Safe(f, ix) end
		A.Changed()
	end
	if ns.Later then ns.Later("later", read) else read(function() end) end
	return ix
end

-- A recipe by its spell: the index's, else the catalogue's; nil when
-- nothing says what it is.
function A.Entry(spell)
	spell = valid(spell)
	if not spell then return nil end
	local e = A.index and A.index.bySpell[spell]
	if e then return e end
	local s = catalogued(spell)
	local name = s and type(s.name) == "string" and s.name ~= "" and ns.Plain(s.name) or spellName(spell)
	if not name then return nil end
	return { spell = spell, name = name, out = s and tonumber(s.out) or nil, slug = s and ns.ProfessionSlug(s.prof) or nil }
end

-- The recipes that make an item, from the index when it was read, else from
-- the account's catalogue: { entry… }.
local outs
function A.MakersOf(item)
	item = valid(item)
	if not item then return NONE end
	local ix = A.index
	if ix and ix.byItem[item] then return ix.byItem[item] end
	-- (The catalogue is gone through at most once a minute.)
	local now = ns.Now()
	if not outs or now < outs.at or now - outs.at > 60 or outs.db ~= ns.db then
		outs = { at = now, by = {}, db = ns.db }
		for _, set in ipairs({ ns.db and ns.db.schematics or NONE, ns.db and ns.db.unlearned or NONE }) do
			for spell, s in pairs(set) do
				local out = type(s) == "table" and tonumber(s.out)
				local slug = out and ns.ProfessionSlug(s.prof)
				if slug and IS_CRAFT[slug] then
					outs.by[out] = outs.by[out] or {}
					table.insert(outs.by[out], { spell = spell, name = type(s.name) == "string" and ns.Plain(s.name) or spellName(spell), out = out, slug = slug })
				end
			end
		end
		for _, l in pairs(outs.by) do table.sort(l, function(a, b) return a.spell < b.spell end) end
	end
	return outs.by[item] or NONE
end

-- The recipes whose name has `text` (or the one of an item's link or
-- number): the whole name first, then those that begin with it, the
-- shortest first; `limit` at most.
function A.Find(text, limit)
	text = tostring(text or "")
	local ix = A.Index()
	local id = tonumber(text:match("item:(%d+)")) or tonumber(text:match("^%s*(%d+)%s*$"))
	local out = {}
	if id then
		for _, e in ipairs(A.MakersOf(id)) do out[#out + 1] = e end
		return out
	end
	local spell = tonumber(text:match("enchant:(%d+)") or text:match("spell:(%d+)"))
	if spell then
		out[1] = A.Entry(spell)
		return out
	end
	local want = ns.Services.Fold(ns.Plain(text)):gsub("^ ", ""):gsub(" $", "")
	if #want < 2 then return out end
	for _, e in ipairs(ix.list) do
		local at = e.low:find(want, 1, true)
		if at then out[#out + 1] = { e = e, rank = (#e.low == #want + 2 and 0) or (at == 2 and 1) or (e.low:sub(at - 1, at - 1) == " " and 2) or 3 } end
	end
	table.sort(out, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if #a.e.low ~= #b.e.low then return #a.e.low < #b.e.low end
		if a.e.low ~= b.e.low then return a.e.low < b.e.low end
		return a.e.spell < b.e.spell
	end)
	for i = 1, #out do out[i] = i <= (limit or 40) and out[i].e or nil end
	return out
end

-- ----------------------------------------------------------- the crafters

-- A crafter as the lists show them: { name, r (the record), sure (they
-- showed that recipe or item), heard (seconds since the network heard
-- them; nil when it did not, or they left), online (a moment ago: they are
-- there), answered (seconds since they answered the player's question for
-- that recipe) }.
local function shown(name, r, sure, spell)
	local N = ns.Network
	local heard = N and N.Seen and N.Seen(name) or nil
	return { name = name, r = r, sure = sure, heard = heard, online = heard ~= nil and heard <= N.SURE, answered = spell and N and N.Answered and N.Answered(name, spell) or nil }
end

local lots = {} -- name → a number drawn once a session
local function lot(name)
	lots[name] = lots[name] or math.random()
	return lots[name]
end

-- Whether one comes before the other: who answered, who is there now, the
-- last seen. Among those who answered, or are there, by lot: whoever says
-- hello every minute is no better a crafter.
local function sooner(a, b)
	if (a.answered ~= nil) ~= (b.answered ~= nil) then return a.answered ~= nil end
	if a.online ~= b.online then return a.online end
	if (a.answered or a.online) and lot(a.name) ~= lot(b.name) then return lot(a.name) < lot(b.name) end
	if a.r.t ~= b.r.t then return a.r.t > b.r.t end
	return a.name < b.name
end

-- The crafters in the book for a recipe (`e`: { spell, out, slug }), for a
-- profession ({ slug }) or by their name ({ who }), as `shown` gives them:
-- those sure first, then who answered, who is online, the last seen first.
-- For a recipe, one of the same profession who never showed it comes after
-- («chiedi»); not one whose whole list was read and does not have it.
function A.For(e)
	local out = {}
	if not e then return out end
	local now = ns.Now()
	if e.who then
		local r = A.Book()[e.who]
		if type(r) == "table" then out[1] = shown(e.who, r, false) end
		return out
	end
	for name, r in pairs(A.Book()) do
		if type(r) == "table" and now - (tonumber(r.t) or 0) <= A.KEEP then
			local sure = e.spell and hasNumber(r.r, e.spell) or e.out and hasNumber(r.i, e.out) or false
			local has = e.slug and type(r.p) == "table" and r.p[e.slug] ~= nil
			local read = e.spell and e.slug and type(r.w) == "table" and r.w[e.slug] ~= nil
			if sure or has and not read then out[#out + 1] = shown(name, r, sure, e.spell) end
		end
	end
	table.sort(out, function(a, b)
		if a.sure ~= b.sure then return a.sure end
		return sooner(a, b)
	end)
	return out
end

-- Every crafter of the book, the last seen first, as A.For gives them.
function A.Latest()
	local out, now = {}, ns.Now()
	for name, r in pairs(A.Book()) do
		if type(r) == "table" and now - (tonumber(r.t) or 0) <= A.KEEP then out[#out + 1] = shown(name, r, false) end
	end
	table.sort(out, sooner)
	return out
end

-- The crafters whose name has `text` (three letters at least): { { who,
-- name } … }, a name that begins with it first; `limit` at most.
function A.FindNames(text, limit)
	local out, want = {}, ns.Services.Fold(ns.Plain(tostring(text or ""))):gsub("^ ", ""):gsub(" $", "")
	if #want < 3 then return out end
	for name, r in pairs(A.Book()) do
		local at = type(name) == "string" and type(r) == "table" and ns.Services.Fold(name):find(want, 1, true)
		if at then out[#out + 1] = { who = name, name = name, at = at } end
	end
	table.sort(out, function(a, b)
		if a.at ~= b.at then return a.at < b.at end
		return a.name < b.name
	end)
	for i = #out, (limit or 10) + 1, -1 do out[i] = nil end
	return out
end

-- How many crafters of each profession the book has: { [slug] = n }, and
-- how many in all.
function A.Professions()
	local by, total = {}, 0
	for _, r in pairs(A.Book()) do
		if type(r) == "table" then
			total = total + 1
			for slug in pairs(type(r.p) == "table" and r.p or NONE) do by[slug] = (by[slug] or 0) + 1 end
		end
	end
	return by, total
end

-- The account's characters of this realm and side that know a recipe, the
-- one logged in first: { name… }; second value: whether that one does.
function A.Own(spell)
	local out, me = {}, false
	local db = ns.db
	local guid = UnitGUID and UnitGUID("player")
	local here = db and type(db.characters) == "table" and db.characters[guid] or nil
	for id, c in pairs(db and type(db.characters) == "table" and db.characters or NONE) do
		if type(c) == "table" and type(c.recipes) == "table" and c.recipes[spell] and type(c.name) == "string" then
			if id == guid then
				me = true
			elseif here and (c.faction or here.faction) == here.faction and (c.region or here.region) == here.region and (c.ruleset or here.ruleset) == here.ruleset then
				out[#out + 1] = c.name
			end
		end
	end
	table.sort(out)
	if me then table.insert(out, 1, here.name) end
	return out, me
end

-- ------------------------------------------------------------- the price

-- What a recipe asks for and makes: the account's catalogue, else the
-- game's own schematic: { r, out, min, max }; nil when neither says.
function A.Record(spell)
	local s = catalogued(spell)
	if s then return s end
	local C = C_TradeSkillUI
	if not (C and C.GetRecipeSchematic and ns.SchematicOf) then return nil end
	local ok, made, effect = pcall(ns.SchematicOf, C, spell)
	return ok and (made or effect) or nil
end

-- What `units` of an item cost at this auction house, already made: the
-- cheapest levels of the last scan (or of a search made after it, Guard.lua
-- G.Newest) one after the other, the player's own auctions left out (past
-- the levels it kept, at the dearest of them); without a scan, so many at
-- the lowest price.
local function bought(item, units, low)
	local Scan = ns.Scan
	local scan = ns.PriceSource and ns.PriceSource(item) == "scan" and Scan and Scan.Current and Scan.Current() or nil
	local flat = scan and Scan.ToBuy and Scan.ToBuy(scan, item) or NONE
	local G, now, seen = ns.Guard, nil, nil
	if scan and G and G.Newest and Scan.Market and scan.market == Scan.Market() then now, seen = G.Newest(item, math.huge) end
	if now and seen ~= "scan" then
		flat = {}
		for _, l in ipairs(now.levels) do flat[#flat + 1], flat[#flat + 2] = l[1], l[2] end
	end
	local cost, need, last = 0, units, nil
	for k = 1, #flat - 1, 2 do
		local unit, n = tonumber(flat[k]), tonumber(flat[k + 1])
		if need > 0 and unit and unit > 0 and n and n > 0 then
			local take = math.min(need, n)
			cost, need, last = cost + take * unit, need - take, unit
		end
	end
	if not last then return math.floor(low * units + 0.5) end
	return math.floor(cost + need * last + 0.5)
end
A.Bought = bought

-- What having it made is worth, at this auction house: { m (one craft's
-- materials: Services.lua S.Materials), cost, out, units, auction (that many
-- bought already made, nil when nobody sells it), nobody, room (what is left
-- for a fee before buying it made is better), bound (it binds when picked
-- up: only who wears it can make it), way = "bound" | "buy" | "make" |
-- "only" (nobody sells it made) | "unknown" }; nil when the recipe's
-- materials are not known.
function A.Price(e, memo)
	local S = ns.Services
	local rec = e and e.spell and A.Record(e.spell) or nil
	if not (rec and S and S.Materials) then return nil end
	local m = S.Materials(e.spell, memo, rec.r)
	if not m then return nil end
	local out = { m = m, cost = m.cost, out = tonumber(rec.out) }
	if not out.out then
		out.way = "only"
		return out
	end
	out.units = math.max(1, ((tonumber(rec.min) or 1) + (tonumber(rec.max) or tonumber(rec.min) or 1)) / 2)
	if ns.Bound and ns.Bound(out.out) then
		out.bound, out.way = true, "bound"
		return out
	end
	if ns.NobodySells and ns.NobodySells(out.out) then
		out.nobody, out.way = true, "only"
		return out
	end
	local low = ns.GetPrice and tonumber((ns.GetPrice(out.out))) or nil
	if low and low > 0 then out.auction = bought(out.out, out.units, low) end
	if out.auction and out.cost then
		out.room = out.auction - out.cost
		out.way = out.room > 0 and "make" or "buy"
	else
		out.way = "unknown"
	end
	return out
end

-- The price in words: the materials with what the player holds, then what
-- to do. Two lines, the second nil when there is nothing to compare.
function A.PriceLines(p)
	local S = ns.Services
	if not p then return T("Materiali non noti: il gioco non li dice ancora per questa ricetta.", "Materials not known: the game does not say them yet for this recipe."), nil end
	local parts = {}
	for _, x in ipairs(p.m.parts) do parts[#parts + 1] = string.format("%d %s", x.n, x.name) end
	local first = T("Materiali: ", "Materials: ") .. table.concat(parts, ", ")
	if p.cost then first = first .. string.format(T(" · valore %s", " · worth %s"), ns.Coins(p.cost)) end
	if p.m.all then first = first .. T(" · li hai tutti", " · you have them all") end
	if p.way == "bound" then
		return first, T("Si lega a chi lo crea: nessuno può farlo per te.", "It binds to whoever makes it: nobody can make it for you.")
	elseif p.way == "buy" then
		return first, string.format(T("All'asta costa meno già fatto: %s. Compralo lì.", "It costs less already made at the auction house: %s. Buy it there."), ns.Coins(p.auction))
	elseif p.way == "make" then
		return first, string.format(T("Già fatto all'asta: %s. Fartelo fare conviene fino a %s di tariffa.", "Already made at the auction house: %s. Having it made pays up to a %s fee."),
			ns.Coins(p.auction), ns.Coins(p.room))
	elseif p.nobody then
		return first, T("Nessuno lo vende già fatto a quest'asta: fallo fare.", "Nobody sells it already made at this auction house: have it made.")
	elseif p.out then
		return first, #p.m.noPrice > 0 and string.format(T("Prezzo non noto di %s: scansiona la casa d'aste.", "No price for %s: scan the auction house."), table.concat(p.m.noPrice, ", "))
			or T("Il suo prezzo all'asta non è noto: scansiona la casa d'aste.", "Its auction price is not known: scan the auction house.")
	end
	local tip = S.TipMedian and S.TipMedian() or nil
	return first, tip and tip > 0 and string.format(T("Con i tuoi materiali: una mancia (la tua mediana: %s).", "With your materials: a tip (your median: %s)."), ns.Coins(tip))
		or T("Con i tuoi materiali: una mancia.", "With your materials: a tip.")
end

-- ----------------------------------------------- what is written to others

local function nameOf(e)
	local S = ns.Services
	return S.Cut((tostring(e and e.name or "")):gsub("[|%c]", ""), 120)
end

-- Who has a profession, as the channels' English says it («LF tailor»).
local PERSON = { alchemy = "alchemist", blacksmithing = "blacksmith", cooking = "cook", enchanting = "enchanter", engineering = "engineer",
	leatherworking = "leatherworker", tailoring = "tailor" }

-- The request for the Trade channel, in English: «LF tailor to make <thing>,
-- I have the mats, tip»; for a profession alone, «LF tailor, tip».
function A.RequestText(e, m)
	local who = PERSON[e.slug or ""] or "crafter"
	if not e.spell then return "LF " .. who .. ", tip" end
	return string.format("LF %s to make %s, %s", who, nameOf(e), m and m.all and "I have the mats, tip" or m and "can pay mats + tip" or "tip")
end

-- The whisper to a crafter of the book, in the language they write in when
-- the addon speaks it.
function A.WhisperText(e, m, lang)
	lang = OUT(lang)
	if not e.spell then return TL(lang, "Ciao! Sei disponibile per una creazione? Porto i materiali, mancia.", "Hi! Are you available for a craft? I bring the mats, tip.") end
	local fmt
	if m and m.all then
		fmt = TL(lang, "Ciao! Mi faresti %s? Ho i materiali, mancia.", "Hi! Could you make %s for me? I have the mats, tip.")
	elseif m then
		fmt = TL(lang, "Ciao! Mi faresti %s? Pago materiali + mancia.", "Hi! Could you make %s for me? I can pay mats + tip.")
	else
		fmt = TL(lang, "Ciao! Mi faresti %s? Mancia.", "Hi! Could you make %s for me? Tip.")
	end
	return string.format(fmt, nameOf(e))
end

function A.PrepareRequest(e, m)
	local S = ns.Services
	return S.OpenChat("/" .. S.TradeChannel() .. " " .. A.RequestText(e, m))
end

local sought -- the crafter written to last: { name, spell, at }
function A.Whisper(name, e, m)
	local r = A.Book()[name]
	sought = { name = name, spell = e.spell, at = ns.Now() }
	return ns.Services.OpenWhisper(name, A.WhisperText(e, m, type(r) == "table" and r.l or nil))
end

-- ----------------------------------------- «tell me when they are back»

-- A crafter the player wants to know back in the game: a mark on their
-- entry of the book (`b`: since when, and the recipe it is for), gone with
-- the entry. They are back when the network hears them (Network.lua), when
-- they write in a channel the book reads, or when the game says that a
-- friend or a guildmate came online. Said once, and the mark goes. Nothing
-- is asked of them and nothing is sent.
local function waited()
	if marks == nil then
		marks = false
		for _, book in pairs(ns.db and type(ns.db.crafters) == "table" and ns.db.crafters or NONE) do
			for _, r in pairs(type(book) == "table" and book or NONE) do if type(r) == "table" and r.b then marks = true end end
		end
	end
	return marks
end

-- Whether a crafter is waited for.
function A.Waits(name)
	local r = A.Book()[name]
	return type(r) == "table" and type(r.b) == "table"
end

-- Waits for a crafter, or no longer. Returns whether they are waited for.
function A.Wait(name, spell, on)
	local r = A.Book()[name]
	if type(r) ~= "table" then return false end
	if on == nil then on = not A.Waits(name) end
	r.b, marks = on and { t = ns.Now(), s = valid(spell) } or nil, nil
	A.Changed()
	return on
end

-- A crafter is there. The name goes in the middle of the screen, never in
-- the news, which are saved (a click on them opens the page on who it is,
-- A.back). Returns whether they were waited for.
function A.Here(name)
	if not (waited() and A.On() and A.Waits(name)) then return false end
	local spell = valid(A.Book()[name].b.s)
	A.Wait(name, nil, false)
	local e = spell and A.Entry(spell)
	local thing = e and nameOf(e) or nil
	A.back = { name = name, spell = e and spell or nil }
	A.back.news = ns.Notify and ns.Notify("crafters", thing and string.format(T("L'artigiano che aspettavi è in linea: %s.", "The crafter you were waiting for is online: %s."), thing)
		or T("L'artigiano che aspettavi è in linea.", "The crafter you were waiting for is online."), { key = "crafterback", action = "back", urgent = true,
		sound = ns.db.settings.alertSound ~= false, short = string.format(T("%s è in linea", "%s is online"), name) .. (thing and ": " .. thing or "") })
	return true
end

-- A crafter left: the news that they were back are no longer true; not read
-- yet, they are waited for again.
function A.Left(name)
	local b = A.back
	if not b or b.name ~= name then return end
	A.back = nil
	if b.news and not b.news.seen then A.Wait(name, b.spell, true) end
	if ns.News and ns.News.Forget then ns.News.Forget("crafterback") end
end

-- What the game says by itself: a friend or a guildmate is online; the
-- crafter just written to is not in the game (then they are waited for).
function A.OnSystem(_, text)
	if not A.On() or ns.Secret(text) or type(text) ~= "string" then return end
	local s = sought
	if s and type(ERR_CHAT_PLAYER_NOT_FOUND_S) == "string" and text == string.format(ERR_CHAT_PLAYER_NOT_FOUND_S, s.name) then
		sought = nil
		if ns.Now() - s.at <= 600 and type(A.Book()[s.name]) == "table" and not A.Waits(s.name) then
			A.Wait(s.name, s.spell, true)
			if ns.Flash then ns.Flash(string.format(T("%s non è in gioco: ti avviso quando torna", "%s is not in the game: I will tell you when they are back"), s.name)) end
		end
	elseif waited() and type(ERR_FRIEND_ONLINE_SS) == "string" then
		for name, r in pairs(A.Book()) do
			if type(r) == "table" and r.b and text == string.format(ERR_FRIEND_ONLINE_SS, name, name) then
				A.Here(name)
				return
			end
		end
	end
end
ns.On("CHAT_MSG_SYSTEM", function(...) A.OnSystem(...) end)

-- ---------------------------------------------------- the requests for you

-- The recipes of the account's characters by their name, for a request that
-- writes the thing without a link: { " folded name " → spell }, names of two
-- words or eight letters at least. Gone through at most once a minute.
local known
function A.KnownNames()
	local now = ns.Now()
	if known and known.db == ns.db and now >= known.at and now - known.at <= 60 then return known.names end
	known = { at = now, db = ns.db, names = {} }
	local db, S = ns.db, ns.Services
	for _, c in pairs(db and type(db.characters) == "table" and db.characters or NONE) do
		for spell in pairs(type(c) == "table" and type(c.recipes) == "table" and c.recipes or NONE) do
			local s = catalogued(spell)
			local name = s and type(s.name) == "string" and S.Fold(ns.Plain(s.name)) or nil
			if name and (name:find("%S %S") or #name >= 10) then known.names[name] = spell end
		end
	end
	return known.names
end
function A.ForgetKnown() known, outs = nil, nil end

-- A request read (`ask`) as a line of the list, when a character of the
-- account can fulfil it: { who, name, kind, spell, item, slug, label, can =
-- { names }, me, text, lang, key }; nil otherwise. An enchant this character
-- can do is the Services view's (Services.lua reads it better), unless it
-- was asked on the network, where that view does not listen.
local function fulfil(ask)
	local S = ns.Services
	if ask.kind == "prof" then
		if ask.slug == "enchanting" then return nil end
		local guid = UnitGUID and UnitGUID("player")
		local c = ns.db and ns.db.characters and ns.db.characters[guid]
		for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or NONE) do
			if ns.ProfessionSlug(p.name) == ask.slug then
				return { kind = "prof", slug = ask.slug, label = ns.ProfessionLabel(ask.slug) .. " " .. (tonumber(p.rank) or 0), can = { c.name }, me = true, key = ask.slug }
			end
		end
		return nil
	end
	local list = ask.spell and { { spell = ask.spell } } or A.MakersOf(ask.item)
	for _, e in ipairs(list) do
		local can, me = A.Own(e.spell)
		if #can > 0 then
			e = A.Entry(e.spell) or e
			if e.slug == "enchanting" and me and not ask.net and S.Enchanter and S.Enchanter() then return nil end
			return { kind = ask.kind, spell = e.spell, item = e.out or ask.item, slug = e.slug, label = e.name or ask.name or tostring(e.spell), can = can, me = me, key = tostring(e.spell) }
		end
	end
	return nil
end

function A.Expire(now)
	now = now or ns.Now()
	local gone = false
	for i = #A.asks, 1, -1 do
		if now - A.asks[i].last > A.EXPIRE or now < A.asks[i].at then
			table.remove(A.asks, i)
			gone = true
		end
	end
	if gone and #A.asks == 0 and ns.News and ns.News.Forget then ns.News.Forget("craftask") end
	return gone
end

-- The requests the account can fulfil, those the character logged in can
-- first, the newest first.
function A.Asks()
	A.Expire()
	local out = {}
	for _, a in ipairs(A.asks) do out[#out + 1] = a end
	table.sort(out, function(a, b)
		if (a.kind == "buy") ~= (b.kind == "buy") then return b.kind == "buy" end
		if a.me ~= b.me then return a.me end
		if a.last ~= b.last then return a.last > b.last end
		return a.n > b.n
	end)
	return out
end

function A.Dismiss(a)
	for i, x in ipairs(A.asks) do
		if x == a then table.remove(A.asks, i) break end
	end
	A.Changed()
end

-- «Varek cerca chi faccia Truefaith Vestments», «Varek vuole comprare …».
function A.AskText(a)
	if a.kind == "prof" then return string.format(T("%s cerca chi ha %s", "%s is looking for %s"), a.name, a.label) end
	if a.kind == "buy" then return string.format(T("%s compra %s", "%s is buying %s"), a.name, a.label) end
	return string.format(T("%s cerca chi faccia %s", "%s wants %s made"), a.name, a.label)
end

local made, alertAt = 0, nil
local function addAsk(row, now)
	A.Expire(now)
	for _, x in ipairs(A.asks) do
		if x.name == row.name and x.key == row.key then
			local again = now - x.last > A.DEDUPE
			x.last, x.text, x.answered = now, row.text, not again and x.answered or nil
			return x, false
		end
	end
	local theirs, first = 0, nil
	for i, x in ipairs(A.asks) do
		if x.name == row.name then theirs, first = theirs + 1, first or i end
	end
	if theirs >= A.ASKS_EACH then table.remove(A.asks, first) end
	made = made + 1
	row.n, row.at, row.last = made, now, now
	A.asks[#A.asks + 1] = row
	while #A.asks > A.ASKS do table.remove(A.asks, 1) end
	return row, true
end

-- A new request to make something: one item of the news feed, replaced by
-- the next (never a sound, never in the middle of the screen); a purchase
-- only stays in the list. Without the name, which the page has and the
-- saved news must not, and once in a quarter of an hour for each player.
local toldOf = {}
local function tell(row, now)
	if row.kind == "buy" or not row.me or not ns.Notify then return end
	for name, at in pairs(toldOf) do if now - at > A.EXPIRE or now < at then toldOf[name] = nil end end
	if toldOf[row.name] or alertAt and now >= alertAt and now - alertAt < A.ALERT then return end
	alertAt, toldOf[row.name] = now, now
	ns.Notify("crafters", string.format(row.kind == "prof" and T("Qualcuno cerca chi ha %s.", "Somebody is looking for %s.") or T("Qualcuno cerca chi faccia %s.", "Somebody wants %s made."), row.label),
		{ key = "craftask", action = "crafters" })
end

-- The answer to a request, written in the chat box: with their materials a
-- tip, with yours what they are worth today.
function A.ReplyText(a)
	local lang = OUT(a.lang)
	if a.kind == "prof" then
		local what = lang == "en" and (PERSON[a.slug] or "crafter") .. " " .. (a.label:match("%d+$") or "") or a.label
		return string.format(TL(lang, "Ciao! Posso aiutarti io: %s. Cosa ti serve?", "Hi! I can help: %s. What do you need?"), what)
	end
	local e = A.Entry(a.spell) or { name = a.label }
	local p = a.spell and A.Price({ spell = a.spell }) or nil
	local cost = p and p.cost
	if a.kind == "buy" then
		-- What it sells for, never under what its materials are worth.
		local ask = p and p.out and ns.Guard and tonumber((ns.Guard.Ask(p.out)))
		if ask and (not cost or ask * (p.units or 1) >= cost) then
			return string.format(TL(lang, "Ciao! Te lo faccio io: %s a %s l'uno.", "Hi! I can make it for you: %s, %s each."), nameOf(e), ns.Coins(ask))
		end
	end
	if cost then
		return string.format(TL(lang, "Ciao! Posso farti %s: coi tuoi materiali una mancia, coi miei %s + mancia.", "Hi! I can make %s for you: with your mats just a tip, with mine %s + tip."),
			nameOf(e), ns.Coins(cost))
	end
	return string.format(TL(lang, "Ciao! Posso farti %s: coi tuoi materiali, mancia.", "Hi! I can make %s for you: your mats, tip."), nameOf(e))
end

function A.Reply(a)
	local ok = ns.Services.OpenWhisper(a.name, A.ReplyText(a))
	if ok then a.answered = true end
	A.Changed()
	return ok
end

-- -------------------------------------------------------------- the chat

A.CHAT_EVENTS = { "CHAT_MSG_CHANNEL", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_GUILD" }

-- A line of chat: an offer goes in the book, a request the account can
-- fulfil in the list. Returns what it was: "offer", "ask", nil.
function A.OnChat(_, msg, sender, _, _, _, _, _, _, channelBase, _, _, guid)
	if not A.On() or ns.Network and ns.Network.OwnChannel(channelBase) then return nil end
	local S = ns.Services
	if ns.Secret(msg) or ns.Secret(sender) or type(msg) ~= "string" or type(sender) ~= "string" then return nil end
	-- (Whatever they write, who is waited for is there.)
	if waited() and not S.Blocked() then A.Here(ns.Rivals.Clean(Ambiguate and Ambiguate(sender, "none") or sender) or "") end
	if not mayMatter(msg) or S.Blocked() then return nil end
	if ns.Secret(guid) then guid = nil end
	-- (Written as the network writes it: one player, one entry.)
	local name = ns.Rivals.Clean(Ambiguate and Ambiguate(sender, "none") or sender)
	if not name or mine(name) or type(guid) == "string" and guid ~= "" and guid == (UnitGUID and UnitGUID("player")) then return nil end
	A.stats.read = A.stats.read + 1
	local read = A.Read(msg, guid, A.KnownNames())
	if not read then return nil end
	local now = ns.Now()
	if read.offer then
		A.stats.offers = A.stats.offers + 1
		A.Note(name, read, now)
		return "offer"
	end
	if A.Hidden(name) then return nil end
	local listed = false
	for _, ask in ipairs(read.asks) do
		local row = fulfil(ask)
		if row then
			row.name, row.lang, row.text = name, read.lang, S.Readable(msg)
			local kept, new = addAsk(row, now)
			listed = true
			if new then
				A.stats.asks = A.stats.asks + 1
				tell(kept, now)
			end
		end
	end
	if listed then A.Changed() end
	return listed and "ask" or nil
end
-- «Who can make this recipe?», asked on the addon's network (Network.lua)
-- by a player: in the list like a request read in chat, when the account
-- can. Returns whether it is there.
function A.Asked(name, spell)
	if not A.On() or A.Hidden(name) then return false end
	local row = fulfil({ kind = "make", spell = spell, net = true })
	if not row then return false end
	local now = ns.Now()
	row.name, row.net = name, true
	row.text = T("Lo ha chiesto sulla rete degli artigiani.", "Asked on the crafters' network.")
	local kept, new = addAsk(row, now)
	if new then
		A.stats.asks = A.stats.asks + 1
		tell(kept, now)
	end
	A.Changed()
	return true
end
for _, event in ipairs(A.CHAT_EVENTS) do ns.On(event, function(...) A.OnChat(...) end) end

-- ----------------------------------------- another player's own window

-- The profession another player linked, opened from the chat: every recipe
-- the game lists as learned there is that crafter's. Returns how many.
function A.CaptureLinked()
	local C = C_TradeSkillUI
	if not (A.On() and C and C.IsTradeSkillLinked and C.GetAllRecipeIDs and C.GetRecipeInfo) then return 0 end
	local ok, linked, who = pcall(C.IsTradeSkillLinked)
	if not ok or not linked or ns.Secret(who) then return 0 end
	who = ns.Rivals.Clean(who)
	if not who then return 0 end
	local info = C.GetBaseProfessionInfo and C.GetBaseProfessionInfo()
	local slug = type(info) == "table" and ns.ProfessionSlug(info.professionName) or nil
	if not (slug and IS_CRAFT[slug]) then return 0 end
	local spells = {}
	for _, id in ipairs(C.GetAllRecipeIDs() or NONE) do
		local r = C.GetRecipeInfo(id)
		if type(r) == "table" and r.learned then spells[#spells + 1] = id end
	end
	if #spells == 0 then return 0 end
	A.Note(who, { profs = { [slug] = math.max(0, math.floor(tonumber(info.skillLevel) or 0)) }, spells = spells, window = slug })
	return #spells
end
ns.On("TRADE_SKILL_LIST_UPDATE", function()
	if ns.OthersProfession and ns.OthersProfession() then ns.Debounce("crafterwindow", 0.5, function() ns.Safe(A.CaptureLinked) end) end
end)

-- --------------------------------------------------------- the listeners

A.listeners = {}
function A.OnChange(fn) A.listeners[#A.listeners + 1] = fn end
-- (Several lines of chat come together: what shows the book is drawn once.)
function A.Changed()
	ns.Debounce("crafters", 0.3, function()
		for _, fn in ipairs(A.listeners) do ns.Safe(fn) end
	end)
end

-- What the item's page and its tooltip say of the crafters known for it:
-- «3 artigiani lo sanno fare»; nil when none is known.
function A.ItemLine(item)
	if not A.On() or next(A.Book()) == nil then return nil end
	local seen, n = {}, 0
	local list = A.MakersOf(item)
	if #list == 0 then list = { { out = item } } end
	for _, e in ipairs(list) do
		for _, c in ipairs(A.For({ spell = e.spell, out = item })) do
			if c.sure and not seen[c.name] then seen[c.name], n = true, n + 1 end
		end
	end
	if n == 0 then return nil end
	return n == 1 and T("1 artigiano della rubrica lo sa fare", "1 crafter of your book can make it")
		or string.format(T("%d artigiani della rubrica lo sanno fare", "%d crafters of your book can make it"), n), n
end

-- The self-test's row.
function A.SelftestRow()
	local label = T("Rubrica degli artigiani: la chat", "Crafter book: the chat")
	if not A.On() then return { n = label, ok = true, x = T("spenta nelle opzioni", "off in the options") } end
	return { n = label, ok = true, x = string.format(T("%d artigiani negli ultimi 30 giorni; questa sessione %d offerte e %d richieste per te",
		"%d crafters in the last 30 days; this session %d offers and %d requests for you"), A.Count(), A.stats.offers, A.stats.asks) }
end

ns.On("PLAYER_LOGIN", function()
	A.Trim()
	-- The requests and the answers of the last session are gone with it; and
	-- 0.22 saved these news with the player's name.
	if ns.News and ns.News.Forget then
		ns.News.Forget("craftask")
		ns.News.Forget("craftanswer")
		ns.News.Forget("crafterback")
	end
	if C_Timer and C_Timer.NewTicker then
		C_Timer.NewTicker(60, function() ns.Safe(function() if A.Expire() then A.Changed() end end) end)
	end
end)
