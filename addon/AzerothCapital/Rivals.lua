-- Azeroth Capital — who sells under your auctions. The auction house shows
-- every seller's name (the game's own window lists them), so the addon may
-- say who undercuts you and remember it: when an undercut of one of your
-- auctions is seen with its seller's name (the Auctions tab's red label,
-- the Auction panel's check of your auctions), that seller is counted,
-- once per item and hour.
--
-- Your own other characters are never competition: a search's rows say
-- when the account has an item among them (`containsAccountItem`), and the
-- names of the characters this account logged in with are known
-- (`characters`, with their realm). Their listings are left out of the
-- undercut, the guard's price and this record.
--
--   rivals = { [name] = { n = times, last = <unix>, items = { [itemID] = times } } }
--
-- Kept 30 days (older ones go at login), 200 names at most (the oldest
-- go). /ac rivals lists them; /ac rivals <name> opens the chat box with a
-- whisper to that player, which you write and send yourself: the addon
-- never sends a message. The options' switch turns the record off and
-- clears it.

local _, ns = ...
local R = { seen = {} }
ns.Rivals = R

R.DAYS, R.MAX, R.EVERY, R.TOP = 30, 200, 3600, 10

local function T(it, en) return ns.T(it, en) end

-- A seller's name as the game gave it, fit to show and keep: a plain
-- string, no colour codes or control characters (nil otherwise).
function R.Clean(name)
	if type(name) ~= "string" or ns.Secret(name) or name == "" or #name > 64 or name:find("[%c|]") then return nil end
	return name
end

-- The name without its realm ("Name-Realm" → "Name"), for a label too
-- narrow for both.
function R.Short(name)
	return type(name) == "string" and (name:match("^([^%-]+)") or name) or nil
end

-- --------------------------------------------------------- the account

-- Realms as owner names write them ("Name-AeriePeak": the realm without
-- spaces) and as the client gives them ("Aerie Peak") compare the same:
-- without spaces, dashes, apostrophes, dots or case.
local function realmKey(r)
	if type(r) ~= "string" then return nil end
	r = r:gsub("[%s%-'%.]", ""):lower()
	return r ~= "" and r or nil
end
R.RealmKey = realmKey

-- The realm's number in a character's GUID ("Player-1403-0A1B2C3D"): the
-- same for every character of a realm.
local function serverOf(guid)
	return type(guid) == "string" and guid:match("^Player%-(%d+)%-") or nil
end

-- The logged-in character's realm (nil when the client does not say).
function R.Realm()
	local r = (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName and GetRealmName())
	if type(r) ~= "string" or r == "" then return nil end
	return r
end

local HERE = {} -- the player's own realm, whether or not its name is known

-- Where a character of the account plays: its realm's key, HERE for the
-- logged-in character's, nil when not known (a record from before realms
-- were noted, on another realm than this one).
local function charRealm(guid, c, here, server)
	local r = realmKey(c.realm)
	if r then return (here and r == here) and HERE or r end
	if server and serverOf(c.guid or guid) == server then return HERE end
	return nil
end

-- Whether `owner`, a seller's name as the auction house writes it ("Name"
-- on the player's own realm, "Name-Realm" on a connected one), is one of
-- the characters this account logged in with. Second value: the one
-- logged in now. A name alone never matches a character of another realm,
-- nor one whose realm is not known.
function R.Mine(owner)
	if type(owner) ~= "string" or ns.Secret(owner) or owner == "" then return false, false end
	local db = ns.db
	local chars = db and type(db.characters) == "table" and db.characters or nil
	if not chars then return false, false end
	local name, realm = owner:match("^([^%-]+)%-(.+)$")
	name = (name or owner):lower()
	local here = realmKey(R.Realm())
	local me = UnitGUID and UnitGUID("player")
	local server = serverOf(me)
	local want = HERE
	if realm then
		want = realmKey(realm)
		if want and here and want == here then want = HERE end
	end
	if not want then return false, false end
	for guid, c in pairs(chars) do
		if type(c) == "table" and type(c.name) == "string" and c.name:lower() == name and charRealm(guid, c, here, server) == want then
			return true, (c.guid or guid) == me
		end
	end
	return false, false
end

-- A search result's sellers (a row of GetCommoditySearchResultInfo or
-- GetItemSearchResultInfo): the first name it lists that is not one of
-- the player's characters, and whether the units that are not this
-- character's all belong to the player's other characters (`alt`). The
-- game lists some names and counts them all (`totalNumberOfOwners`): a
-- name it does not list may be anyone's, so units are the account's only
-- when nobody unlisted is left to be someone else.
function R.Sellers(r)
	if type(r) ~= "table" then return nil, false end
	local listed, other, alt = 0, nil, false
	for _, o in ipairs(type(r.owners) == "table" and r.owners or {}) do
		local name = R.Clean(o)
		if name then
			listed = listed + 1
			local mine, me = R.Mine(name)
			if not mine then
				other = other or name
			elseif not me then
				alt = true
			end
		end
	end
	if other then return other, false end
	local unlisted = math.max(0, (tonumber(r.totalNumberOfOwners) or listed) - listed)
	if alt then return nil, unlisted == 0 end
	-- The account's item is here and this character's is not: an
	-- unlisted other character, the only one not named.
	if r.containsAccountItem == true and r.containsOwnerItem ~= true then return nil, unlisted <= 1 end
	return nil, false
end

-- ---------------------------------------------------------- the record

function R.On()
	return ns.db ~= nil and ns.db.settings.rivals ~= false
end

-- The record on or off; off forgets it all.
function R.SetOn(on)
	if not ns.db then return false end
	if on then
		ns.db.settings.rivals = nil
	else
		ns.db.settings.rivals = false
		ns.db.rivals = nil
		R.seen = {}
	end
	return R.On()
end

-- Drops the sellers not seen for 30 days, then the oldest past 200.
-- Returns how many are kept.
function R.Trim()
	local db = ns.db
	local list = db and db.rivals
	if list == nil then return 0 end
	if type(list) ~= "table" then
		db.rivals = nil
		return 0
	end
	local oldest = ns.Now() - R.DAYS * 86400
	local n = 0
	for name, r in pairs(list) do
		if type(name) ~= "string" or type(r) ~= "table" or (tonumber(r.last) or 0) < oldest then list[name] = nil else n = n + 1 end
	end
	while n > R.MAX do
		local drop, at
		for name, r in pairs(list) do
			local last = tonumber(r.last) or 0
			if not at or last < at or (last == at and name < drop) then drop, at = name, last end
		end
		list[drop] = nil
		n = n - 1
	end
	if n == 0 then db.rivals = nil end
	return n
end

-- `name` sells `itemID` under one of your auctions: counted once per item
-- and hour (the Auctions tab is painted again and again). Returns true
-- when counted.
function R.Saw(name, itemID)
	name, itemID = R.Clean(name), tonumber(itemID)
	if not (name and itemID and R.On()) then return false end
	local now = ns.Now()
	local key = name .. "\n" .. itemID
	local at = R.seen[key]
	if (at and now - at < R.EVERY) or R.Mine(name) then return false end
	R.seen[key] = now
	local db = ns.db
	if type(db.rivals) ~= "table" then db.rivals = {} end
	local r = db.rivals[name]
	if type(r) ~= "table" then
		r = { n = 0 }
		db.rivals[name] = r
	end
	if type(r.items) ~= "table" then r.items = {} end
	r.n = (tonumber(r.n) or 0) + 1
	r.last = now
	r.items[itemID] = (tonumber(r.items[itemID]) or 0) + 1
	R.Trim()
	return true
end

-- The sellers of the last 30 days, the most times first (then the latest).
function R.Top(limit)
	local list = ns.db and type(ns.db.rivals) == "table" and ns.db.rivals or {}
	local oldest = ns.Now() - R.DAYS * 86400
	local out = {}
	for name, r in pairs(list) do
		if type(r) == "table" and (tonumber(r.last) or 0) >= oldest then
			out[#out + 1] = { name = name, n = tonumber(r.n) or 0, last = tonumber(r.last) or 0, items = type(r.items) == "table" and r.items or {} }
		end
	end
	table.sort(out, function(a, b)
		if a.n ~= b.n then return a.n > b.n end
		if a.last ~= b.last then return a.last > b.last end
		return a.name < b.name
	end)
	while limit and #out > limit do table.remove(out) end
	return out
end

-- Who sold under your auctions of `itemID` most lately, within `within`
-- seconds (nil when nobody).
function R.LastOn(itemID, within)
	local best
	for _, r in ipairs(R.Top()) do
		if r.items[itemID] and ns.Now() - r.last <= (within or R.DAYS * 86400) and (not best or r.last > best.last) then best = r end
	end
	return best and best.name or nil
end

-- ------------------------------------------------------- what is said

local function ago(at)
	local m = math.floor((ns.Now() - at) / 60)
	if m < 1 then return T("adesso", "just now") end
	if m < 60 then return string.format(T("%d min fa", "%d min ago"), m) end
	if m < 48 * 60 then return string.format(T("%d h fa", "%d h ago"), math.floor(m / 60)) end
	return string.format(T("%d g fa", "%d d ago"), math.floor(m / 1440))
end

-- "Peacebloom, Silverleaf e altri 2": the items a seller undercut most.
local function itemsText(items)
	local list = {}
	for id, n in pairs(items) do
		if tonumber(id) then list[#list + 1] = { id = tonumber(id), n = tonumber(n) or 0 } end
	end
	table.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.id < b.id end)
	local names = {}
	for i = 1, math.min(3, #list) do
		names[i] = (ns.Items and ns.Items.Name(list[i].id)) or ("#" .. list[i].id)
	end
	local text = table.concat(names, ", ")
	if #list > 3 then text = text .. string.format(T(" e altri %d", " and %d more"), #list - 3) end
	return text
end

-- The lines /ac rivals prints: a title, one line a seller, how to whisper.
function R.Lines()
	if not R.On() then
		return { T("Ricorda chi ti batte è spento: nessun nome ricordato (lo riaccendi in Opzioni › Avanzate).", "Remember who undercuts you is off: no name kept (turn it back on in Options › Advanced).") }
	end
	local top = R.Top(R.TOP)
	if #top == 0 then
		return { T("Nessuno ha venduto sotto le tue aste negli ultimi 30 giorni (lo dice l'etichetta rossa della scheda Aste, alla casa d'aste).",
			"Nobody sold under your auctions in the last 30 days (the Auctions tab's red label says so, at the auction house).") }
	end
	local lines = { T("chi ha venduto sotto le tue aste negli ultimi 30 giorni:", "who sold under your auctions in the last 30 days:") }
	for _, r in ipairs(top) do
		local times = r.n == 1 and T("1 volta", "1 time") or string.format(T("%d volte", "%d times"), r.n)
		lines[#lines + 1] = string.format(T("  %s — %s su %s · l'ultima %s", "  %s — %s on %s · last %s"), ns.Plain(r.name), times, itemsText(r.items), ago(r.last))
	end
	lines[#lines + 1] = "  " .. T("/ac rivals <nome>: un sussurro a quel giocatore nella chat, lo scrivi e lo mandi tu.", "/ac rivals <name>: a whisper to that player in the chat box, for you to write and send.")
	return lines
end

-- Opens the chat box with a whisper to `name`, nothing written in it: the
-- player types and presses Enter (Services.lua prepares its replies the
-- same way). Returns true when the box opened.
function R.Whisper(name)
	name = R.Clean(name)
	if not name then return false end
	local S = ns.Services
	if S and S.OpenWhisper then return S.OpenWhisper(name, "") end
	local U = ChatFrameUtil
	if type(U) == "table" and type(U.SendTellWithMessage) == "function" then return (pcall(U.SendTellWithMessage, name, "")) end
	return false
end

-- A name typed after /ac rivals: the one recorded with that spelling
-- whatever its case, else as typed.
function R.Find(typed)
	typed = R.Clean(typed)
	if not typed then return nil end
	local want = typed:lower()
	for name in pairs(ns.db and type(ns.db.rivals) == "table" and ns.db.rivals or {}) do
		if type(name) == "string" and name:lower() == want then return name end
	end
	return typed
end

-- /ac rivals [name].
function R.Command(arg)
	arg = tostring(arg or ""):match("^%s*(.-)%s*$")
	if arg ~= "" then
		local name = R.Find(arg)
		if not name then
			ns.Print(T("Uso: /ac rivals <nome del giocatore>", "Usage: /ac rivals <player's name>"))
			return false
		end
		if R.Whisper(name) then return true end
		ns.Print(string.format(T("Questo client non apre la chat da un addon: scrivi /w %s", "This client does not open the chat box for an addon: type /w %s"), name))
		return false
	end
	local lines = R.Lines()
	ns.Print(lines[1])
	for i = 2, #lines do print(lines[i]) end
	return true
end

-- At login: the sellers not seen for 30 days go, and those of the last
-- hour are not counted again for the same items after a reload.
ns.On("PLAYER_LOGIN", function()
	if R.Trim() == 0 then return end
	local now = ns.Now()
	for name, r in pairs(ns.db.rivals) do
		if now - r.last < R.EVERY and type(r.items) == "table" then
			for id in pairs(r.items) do R.seen[name .. "\n" .. tostring(id)] = r.last end
		end
	end
end)
