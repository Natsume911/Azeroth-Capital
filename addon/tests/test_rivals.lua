-- Tests of who sells under you (Rivals.lua, the sellers the full scan
-- notes in Scan.lua, the seller's name on the Auctions tab and in the
-- terminal): the player's other characters are never competition (by the
-- search's flag and by name, realms compared with care), the red label
-- names the seller, who undercuts you is remembered (once an hour per
-- item, 30 days, 200 names, the option off forgets it), /ac rivals and
-- the whisper box (the addon never sends a message), the scan's sellers
-- and its table of names, also when the scan is spread over frames, and
-- the line Shift adds to an item's tooltip. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_rivals.lua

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
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end
local function joined(t) return table.concat(t or {}, " / ") end

-- The client says the realm; the options page's frame and what is placed
-- on it are noted, to see the page holds its rows and buttons.
function GetNormalizedRealmName() return "Silvermoon" end
local createFrame = CreateFrame
local options = { lowest = 0 }
CreateFrame = function(kind, name, parent, ...)
	local f = createFrame(kind, name, parent, ...)
	if name == "AzerothCapitalOptions" then
		options.frame = f
		rawset(f, "SetSize", function(_, _, h) options.height = h end)
		rawset(f, "SetHeight", function(_, h) options.height = h end)
	elseif parent ~= nil and parent == options.frame then
		rawset(f, "SetPoint", function(_, _, _, _, _, y) options.lowest = math.min(options.lowest, (tonumber(y) or 0) - 24) end)
	end
	return f
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
local db = AzerothCapitalDB
-- The account's other characters, as their own logins recorded them: one
-- from before realms were noted (this realm, by its GUID's number), one on
-- a connected realm, one of another realm whose name was never noted.
db.characters["Player-1403-0000A001"] = { guid = "Player-1403-0000A001", name = "Brannoc", seen = {} }
db.characters["Player-1500-0000A002"] = { guid = "Player-1500-0000A002", name = "Kessa", realm = "Aerie Peak", seen = {} }
db.characters["Player-1600-0000A003"] = { guid = "Player-1600-0000A003", name = "Dorn", seen = {} }
mock.fire("PLAYER_LOGIN")
CreateFrame = createFrame
AzerothCapitalDB.settings.autoScan = false
local R, A, Q, G, S, T = ns.Rivals, ns.NativeAuction, ns.Queue, ns.Guard, ns.Scan, ns.Terminal
local function printed() local out = mock.printed mock.printed = {} return out end

-- ------------------------------------------------- the account's names
do
	check(ns.Char().realm == "Silvermoon", "the character's realm is noted at login")
	local mine, me = R.Mine("Liraen")
	check(mine and me, "the character logged in is the player's own, and the one logged in")
	check(R.Mine("Liraen-Silvermoon") and R.Mine("liraen"), "with its own realm written out, and whatever the case")
	mine, me = R.Mine("Brannoc")
	check(mine and not me, "an alt of this realm from a record before realms: its GUID's realm number says where it plays")
	check(not R.Mine("Brannoc-Stormrage"), "the same name on another realm is someone else")
	check(R.Mine("Kessa-AeriePeak") and R.Mine("Kessa-Aerie Peak"), "an alt on a connected realm, written as owner names write it")
	check(not R.Mine("Kessa"), "a Kessa of this realm is someone else")
	check(not R.Mine("Dorn") and not R.Mine("Dorn-Stormrage"), "a character whose realm is not known matches no seller")
	check(not R.Mine("Varek") and not R.Mine("") and not R.Mine(nil), "another player, and no name")
end

-- ------------------------------------------- a search's rows: who sells
local VAREK = {
	{ unitPrice = 20, quantity = 5, numOwnerItems = 0, containsAccountItem = true },
	{ unitPrice = 22, quantity = 4, numOwnerItems = 0, owners = { "Brannoc" }, totalNumberOfOwners = 1 },
	{ unitPrice = 24, quantity = 3, numOwnerItems = 0, owners = { "Kessa-AeriePeak", "Varek" }, totalNumberOfOwners = 2 },
	{ unitPrice = 26, quantity = 10, numOwnerItems = 0, owners = { "Varek" }, totalNumberOfOwners = 1 },
	{ unitPrice = 30, quantity = 20, numOwnerItems = 20, owners = { "Liraen" }, totalNumberOfOwners = 1, containsOwnerItem = true, containsAccountItem = true },
}
do
	mock.commodityResults[2447] = VAREK
	local rows = Q.CommodityRows(2447)
	check(#rows == 5 and rows[1].alt and not rows[1].own and rows[1].seller == nil, "the account's flag on a row with no name: the player's other character")
	check(rows[2].alt and rows[2].seller == nil, "an alt named in the row")
	check(not rows[3].alt and rows[3].seller == "Varek", "an alt and another player at one price: competition, named by the other player")
	check(not rows[4].alt and rows[4].seller == "Varek" and rows[5].own and rows[5].qty == 20, "another player; the player's own units apart")
	-- The flag where the game names fewer sellers than it counts: someone
	-- else may be among them. The player's own units beside others'.
	mock.commodityResults[765] = {
		{ unitPrice = 3, quantity = 5, numOwnerItems = 0, owners = {}, totalNumberOfOwners = 2, containsAccountItem = true },
		{ unitPrice = 4, quantity = 25, numOwnerItems = 20, containsOwnerItem = true, containsAccountItem = true },
	}
	rows = Q.CommodityRows(765)
	check(not rows[1].alt and not rows[2].alt and rows[3].own, "an unnamed seller left beside an alt, or units beside the player's own: not counted as the account's")
	-- Gear: one auction a row.
	mock.itemResults[4368] = {
		{ auctionID = 51, buyoutAmount = 4000, quantity = 1, owners = { "Brannoc" }, containsAccountItem = true },
		{ auctionID = 52, buyoutAmount = 4200, quantity = 1, owners = { "Varek" } },
		{ auctionID = 53, buyoutAmount = 5000, quantity = 1, owners = { "Liraen" }, containsOwnerItem = true, containsAccountItem = true },
	}
	rows = Q.ItemRows({ itemID = 4368 })
	check(rows[1].alt and not rows[1].own and rows[2].seller == "Varek" and not rows[2].alt and rows[3].own and not rows[3].alt and rows[3].seller == nil,
		"gear: the alt's auction, another player's, the player's own")
	mock.commodityResults[765] = nil
	mock.itemResults[4368] = nil
end

-- ------------------------------------- the guard: never under your alts
do
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	local live = G.live[2447]
	check(live and #live.levels == 2 and live.levels[1][1] == 24 and live.levels[1][3] == "Varek" and live.total == 13,
		"the guard's book leaves the alts' units out, as the player's own, and knows who sells at each level")
	local s = G.SellPrice(2447, 20)
	check(s and s.price == 23, "the price written goes under the other player (24c), never under the alts (20c, 22c): " .. tostring(s and s.price))
end

-- ------------------------------------- undercut, its label, the record
mock.owned = { { auctionID = 11, itemKey = { itemID = 2447 }, quantity = 20, buyoutAmount = 30, status = 0, timeLeftSeconds = 43200 } }
do
	local price, who = A.Undercut(mock.owned[1])
	check(price == 24 and who == "Varek", "undercut by the other player, the alts under you not counted: " .. tostring(price) .. " " .. tostring(who))
	local r = db.rivals and db.rivals.Varek
	check(r and r.n == 1 and r.items[2447] == 1 and r.last == mock.now, "who undercut you is remembered")
	A.Undercut(mock.owned[1])
	check(A.HasUndercut() and db.rivals.Varek.n == 1, "seen again in the hour: counted once")
	-- The label on the game's Auctions tab.
	local row = mock.widget()
	row.rowData = mock.owned[1]
	check(A.PaintRow(row) and A.Added(row).label:GetText() == "Annulla · sotto: 24c · Varek", "the label names the seller: " .. tostring(A.Added(row).label:GetText()))
	ns.SetLanguage("en")
	A.PaintRow(row)
	check(A.Added(row).label:GetText() == "Cancel · undercut: 24c · Varek", "in English: " .. tostring(A.Added(row).label:GetText()))
	ns.SetLanguage(nil)
	-- A seller of a connected realm: the name alone, the column is narrow.
	mock.commodityResults[2447] = { { unitPrice = 25, quantity = 4, numOwnerItems = 0, owners = { "Thalia-Stormrage" }, totalNumberOfOwners = 1 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	A.PaintRow(row)
	check(A.Added(row).label:GetText() == "Annulla · sotto: 25c · Thalia", "a seller of another realm, without the realm: " .. tostring(A.Added(row).label:GetText()))
	check(db.rivals["Thalia-Stormrage"] and db.rivals["Thalia-Stormrage"].n == 1, "remembered with the realm, so a whisper reaches them")
	-- No name in the search: the label as before.
	mock.commodityResults[2447] = { { unitPrice = 25, quantity = 4, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	A.PaintRow(row)
	check(A.Added(row).label:GetText() == "Annulla · sotto: 25c", "no name: the price alone")
	-- Only the player's own characters under the auction: no undercut.
	mock.commodityResults[2447] = { VAREK[1], VAREK[2], VAREK[5] }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	check(A.Undercut(mock.owned[1]) == nil and not A.HasUndercut(), "only your alts under you, by flag and by name: not undercut")
	check(not A.PaintRow(row) and not A.Added(row).label:IsShown(), "and no label")
	-- The quiet check of your auctions (the Auctions tab) says the same.
	Q.mode, Q.entries, Q.index = "cancel", { { kind = "cancel", i = 2447, auctionID = 11, need = 20, mine = 30, name = "Peacebloom" } }, 1
	Q.OnCommodityResults(2447)
	check(Q.entries[1].undercut == false and Q.entries[1].competitor == nil, "the check of your auctions: your alts do not undercut you")
	mock.commodityResults[2447] = VAREK
	Q.entries[1].results = nil
	Q.OnCommodityResults(2447)
	check(Q.entries[1].undercut and Q.entries[1].competitor == 24 and Q.entries[1].seller == "Varek" and Q.entries[1].ahead == 13,
		"undercut by the other player, the units ahead his alone (not the alts'): " .. tostring(Q.entries[1].ahead))
	Q.mode, Q.entries, Q.index = nil, {}, 1
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
end

-- -------------------------------------------- once an hour, 30 days, 200
do
	check(db.rivals.Varek.n == 1, "the check of your auctions in the same hour: not counted again")
	mock.now = mock.now + 3601
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	A.Undercut(mock.owned[1])
	check(db.rivals.Varek.n == 2 and db.rivals.Varek.items[2447] == 2, "an hour later: counted again")
	check(R.Saw("Varek", 765) and not R.Saw("Varek", 765) and db.rivals.Varek.n == 3 and db.rivals.Varek.items[765] == 1, "another item in the same hour: counted, once")
	check(not R.Saw("Brannoc", 765) and not R.Saw("Kessa-AeriePeak", 765) and db.rivals.Brannoc == nil, "the player's own characters are never remembered")
	check(not R.Saw("Bad|cffff0000Name", 765) and not R.Saw("", 765), "nothing that is not a plain name")
	-- 30 days at login.
	db.rivals.Gone = { n = 4, last = mock.now - 31 * 86400, items = { [2447] = 4 } }
	db.rivals.Kept = { n = 1, last = mock.now - 29 * 86400, items = { [765] = 1 } }
	mock.fire("PLAYER_LOGIN")
	check(db.rivals.Gone == nil and db.rivals.Kept and db.rivals.Varek, "at login, those not seen for 30 days go")
	-- A reload in the hour counts the same sighting once.
	R.seen = {}
	mock.fire("PLAYER_LOGIN")
	check(not R.Saw("Varek", 2447) and db.rivals.Varek.n == 3, "after a reload, the hour still holds")
	-- 200 names at most: the oldest go.
	local n = 0
	for _ in pairs(db.rivals) do n = n + 1 end
	for k = 1, 205 do db.rivals["Seller" .. k] = { n = 1, last = mock.now - 86400 + k, items = { [765] = 1 } } end
	-- The oldest is Kept (29 days), then Seller1, Seller2…
	local drop = n + 205 + 1 - 200
	local before = mock.now
	mock.now = mock.now + 1
	check(R.Saw("Newcomer", 4368), "a new name")
	local kept = 0
	for _ in pairs(db.rivals) do kept = kept + 1 end
	check(kept == 200 and db.rivals.Newcomer and db.rivals.Varek and db.rivals.Seller205 and db.rivals.Kept == nil and db.rivals["Seller" .. (drop - 1)] == nil and db.rivals["Seller" .. drop] ~= nil,
		"200 names kept, the oldest gone: " .. kept .. ", " .. drop .. " dropped")
	mock.now = before
	-- The option off: nothing kept, nothing remembered; on again.
	check(ns.Options.State("rivals"), "the option is on by default")
	check(ns.Options.Toggle("rivals") == false and db.rivals == nil and db.settings.rivals == false, "off: the record is cleared")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	local price, who = A.Undercut(mock.owned[1])
	check(price == 24 and who == "Varek" and db.rivals == nil, "off: the label still names the seller, nothing is remembered")
	mock.printed = {}
	ns.Command("rivals")
	check(has(joined(printed()), "Ricorda chi ti batte è spento"), "/ac rivals says it is off")
	check(ns.Options.Toggle("rivals") == true and db.settings.rivals == nil, "on again")
	check(options.height and options.height >= -options.lowest + 8 and options.height <= 600,
		"the options page holds its rows and the buttons under them, within the game's options canvas: " .. tostring(options.height) .. " for " .. tostring(-options.lowest))
end

-- --------------------------------------------------------- how fast
-- A post that was the cheapest when made is followed: the first time a
-- seller is seen under it, the time since the post says how fast they
-- came (at most); the quickest kept, those within ten minutes counted. A
-- post under someone, or with no recent search, is not followed.
do
	local function search(rows)
		mock.commodityResults[2447] = rows
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	end
	local function post(unit)
		local b = mock.widget()
		b:Enable()
		b:SetScript("OnClick", function() C_AuctionHouse.PostCommodity({ bag = 0, slot = 1 }, 3, 20, unit) end)
		b:Click()
	end
	local function seller(name, unit, qty) return { unitPrice = unit, quantity = qty or 5, numOwnerItems = 0, owners = { name }, totalNumberOfOwners = 1 } end
	local start = mock.now
	R.posts, R.seen = {}, {}
	if db.rivals then db.rivals.Speedy, db.rivals.Slowpoke = nil, nil end
	-- The cheapest when posted: followed.
	search({ seller("Varek", 26, 10) })
	post(25)
	local p = R.posts[2447]
	check(p and p.at == mock.now and p.unit == 25 and p.timed, "a post at 25c with nobody under it, as a search a moment ago says: timed")
	-- 40 s later a search (any: here the game's) shows Speedy under it.
	mock.now = mock.now + 40
	search({ seller("Speedy", 24), seller("Varek", 26, 10) })
	local r = db.rivals.Speedy
	check(r and r.n == 1 and r.fast == 40 and r.q == 1 and r.items[2447] == 1, "seen under it 40 s later: counted, and how fast: " .. tostring(r and r.fast))
	-- Seen again: nothing more.
	mock.now = mock.now + 30
	search({ seller("Speedy", 24), seller("Varek", 26, 10) })
	check(r.n == 1 and r.fast == 40 and r.q == 1, "the same seller under the same post: measured once")
	-- More posts at the same price: the series keeps its start (Speedy is
	-- under it now, so a search of nobody under it first).
	search({ seller("Varek", 26, 10) })
	post(25)
	check(R.posts[2447] and R.posts[2447].at == start, "a second post at the same price keeps the first one's time")
	-- A repost under Speedy: followed again; Speedy back under it in 25 s.
	search({ seller("Speedy", 24), seller("Varek", 26, 10) })
	post(23)
	check(R.posts[2447].at == mock.now and R.posts[2447].unit == 23, "a repost under who came: followed from now")
	mock.now = mock.now + 25
	search({ seller("Speedy", 22), seller("Varek", 26, 10) })
	check(r.fast == 25 and r.q == 2 and r.n == 1, "back under it in 25 s: the quickest kept, twice within ten minutes, counted once in the hour")
	-- Slowpoke, two hours later: its time says nothing of speed.
	search({ seller("Speedy", 22), seller("Varek", 26, 10) })
	post(21)
	mock.now = mock.now + 7200
	search({ seller("Slowpoke", 20), seller("Speedy", 22) })
	local slow = db.rivals.Slowpoke
	check(slow and slow.fast == 7200 and (slow.q or 0) == 0 and R.SpeedText(slow) == nil, "two hours later: kept, never said as speed")
	-- Not the cheapest when posted: not followed, nobody measured.
	search({ seller("Undercutter", 18) })
	post(19)
	check(R.posts[2447] and not R.posts[2447].timed, "a post over someone: followed, not timed")
	mock.now = mock.now + 10
	search({ seller("Late", 17), seller("Undercutter", 18) })
	check(db.rivals.Late and db.rivals.Late.n == 1 and db.rivals.Late.fast == nil, "who comes under it: counted, no speed")
	-- No search of the last two minutes: not timed.
	search({ seller("Varek", 26, 10) })
	mock.now = mock.now + 121
	post(25)
	check(R.posts[2447] and not R.posts[2447].timed, "no search of the last two minutes: not timed")
	-- Past six hours a post is no longer followed.
	search({ seller("Varek", 26, 10) })
	post(25)
	mock.now = mock.now + R.WATCH + 1
	search({ seller("Ghost", 20), seller("Varek", 26, 10) })
	check(db.rivals.Ghost == nil and R.posts[2447] == nil, "after six hours a post is no longer followed")
	-- The list says it.
	mock.printed = {}
	ns.Command("rivals")
	local out = joined(printed())
	check(has(out, "Speedy — 1 volta su Peacebloom · l'ultima ") and has(out, "· sotto la tua asta entro 25 s (2 volte entro 10 min)"), "/ac rivals says how fast: " .. out)
	check(not has(out, "programma"), "no word of a program for twice")
	r.q = 3
	mock.printed = {}
	ns.Command("rivals")
	out = joined(printed())
	check(has(out, "può usare un programma") and has(out, "sito di assistenza"), "back under you within a minute three times: the line on programs")
	check(R.SpeedText({ fast = 125, q = 1 }) == "sotto la tua asta entro 2 min" and R.SpeedText({ fast = 4000 }) == nil, "minutes; past an hour nothing")
	ns.SetLanguage("en")
	check(R.SpeedText(r) == "under your post within 25 s (3 times within 10 min)", "in English: " .. tostring(R.SpeedText(r)))
	ns.SetLanguage(nil)
	-- PostItem: the unit price as the owned auctions say it.
	search({ seller("Varek", 26, 10) })
	local b = mock.widget()
	b:Enable()
	b:SetScript("OnClick", function() C_AuctionHouse.PostItem({ bag = 0, slot = 1 }, 3, 1, nil, 24) end)
	b:Click()
	check(R.posts[2447] and R.posts[2447].unit == 24, "an item posted: followed at its price")
	-- The option off: nothing followed.
	ns.Options.Toggle("rivals")
	R.posts = {}
	search({ seller("Varek", 26, 10) })
	post(25)
	check(R.posts[2447] == nil, "the record off: no post followed")
	ns.Options.Toggle("rivals")
	-- Clean up for what follows.
	for _, k in ipairs({ "Speedy", "Slowpoke", "Undercutter", "Late", "Ghost" }) do if db.rivals then db.rivals[k] = nil end end
	R.posts = {}
	mock.commodityResults[2447] = VAREK
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
end

-- ---------------------------------------- /ac rivals and the whisper box
do
	mock.printed = {}
	ns.Command("rivals")
	check(has(joined(printed()), "Nessuno ha venduto sotto le tue aste negli ultimi 30 giorni"), "nobody yet: said")
	R.seen = {}
	R.Saw("Varek", 2447)
	R.Saw("Varek", 765)
	R.Saw("Thalia-Stormrage", 4368)
	mock.now = mock.now + 3601
	R.Saw("Varek", 2447)
	mock.now = mock.now + 2 * 3600
	ns.Command("rivals")
	local lines = printed()
	check(#lines == 4 and has(lines[1], "chi ha venduto sotto le tue aste negli ultimi 30 giorni:"), "a title: " .. joined(lines))
	check(lines[2] == "  Varek — 3 volte su Peacebloom, Silverleaf · l'ultima 2 h fa", "the one who undercut most first, on which items, when last: " .. tostring(lines[2]))
	check(lines[3] == "  Thalia-Stormrage — 1 volta su Flying Tiger Goggles · l'ultima 3 h fa", "then the next: " .. tostring(lines[3]))
	check(has(lines[4], "/ac rivals <nome>"), "and how to whisper them")
	ns.Command("rivali")
	check(#printed() == 4, "/ac rivali too")
	ns.SetLanguage("en")
	ns.Command("rivals")
	lines = printed()
	check(lines[2] == "  Varek — 3 times on Peacebloom, Silverleaf · last 2 h ago", "in English: " .. tostring(lines[2]))
	ns.SetLanguage(nil)
	mock.chatOpened = {}
	ns.Command("rivals varek")
	check(#mock.chatOpened == 1 and mock.chatOpened[1].to == "Varek" and mock.chatOpened[1].text == "", "/ac rivals <name>: the chat box opens on a whisper to them, the name as recorded, nothing written")
	ns.Command("rivals Someone")
	check(#mock.chatOpened == 2 and mock.chatOpened[2].to == "Someone", "a name never recorded: a whisper all the same")
	check(#printed() == 0, "nothing said in chat")
	-- Without the client's whisper call: the chat box with /w, still unsent.
	local tell = ChatFrameUtil.SendTellWithMessage
	ChatFrameUtil.SendTellWithMessage = nil
	ns.Command("rivals Varek")
	check(#mock.chatOpened == 3 and mock.chatOpened[3].to == nil and has(mock.chatOpened[3].text, "/w Varek"), "an older client: /w in the chat box")
	ChatFrameUtil.SendTellWithMessage = tell
	check(#mock.chatSent == 0, "the addon never sends a message")
	-- /ac help all lists it; the short help stays at its seven lines.
	ns.Command("help all")
	check(has(joined(printed()), "/ac rivals [nome]"), "/ac help all: one line for it")
	ns.Command("help")
	check(#printed() == 7, "/ac help: still seven lines")
end

-- ------------------------------------------------- the terminal's line
do
	AzerothCapitalAppData = { version = 2, generated = mock.now - 600, market = "eu/normal/alliance", prices = {}, shopping = {}, crafts = {}, posts = {}, deals = {}, routes = {},
		notices = {
			{ kind = "undercut", i = 2447, text = "Peacebloom: superata da 24c" },
			{ kind = "undercut_hold", i = 765, text = "Silverleaf: non conviene inseguirla" },
			{ kind = "undercut", i = 12360, text = "Arcanite Bar: superata da 9g" },
			{ kind = "undercut", i = 3371, text = "Empty Vial: superata da 5c" },
		} }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	-- An auction the app counts as undercut, with only your alt under it now.
	mock.owned[2] = { auctionID = 13, itemKey = { itemID = 3371 }, quantity = 5, buyoutAmount = 25, status = 0, timeLeftSeconds = 43200 }
	mock.commodityResults[3371] = { { unitPrice = 5, quantity = 5, numOwnerItems = 0, owners = { "Brannoc" }, totalNumberOfOwners = 1 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 3371)
	T.Show()
	T.Select("sell")
	local col = T.panes.sell.notices
	-- The undercuts in order, then the one not worth chasing.
	local first, third, second = col.rows[1], col.rows[2], col.rows[3]
	check(has(first.left:GetText(), "superata da 24c") and has(first.right:GetText(), "Varek") and first.item == 2447, "the undercut line names who sells under you: " .. tostring(first.right:GetText()))
	check(type(first.tip) == "table" and has(joined(first.tip), "Sotto di te: Varek.") and has(joined(first.tip), "Clic: un sussurro a Varek"), "its tooltip says so, and what a click does: " .. joined(first.tip))
	mock.chatOpened = {}
	first:Click()
	check(#mock.chatOpened == 1 and mock.chatOpened[1].to == "Varek" and mock.chatOpened[1].text == "", "a click opens a whisper to them, nothing written")
	check(has(third.left:GetText(), "superata da 9g") and third.right:GetText() == "" and not third.click, "nobody known for an item: the line as before")
	check(has(second.left:GetText(), "non conviene") and has(second.right:GetText(), "Varek"), "a line not worth chasing names who did it lately: " .. tostring(second.right:GetText()))
	local all = {}
	for _, row in ipairs(col.rows) do if row:IsShown() then all[#all + 1] = tostring(row.left:GetText()) end end
	check(#all == 3 and not has(joined(all), "Empty Vial"), "an auction only your alt is under is not called undercut: " .. joined(all))
	-- At another house than the app's, what is seen here says nothing of it.
	AzerothCapitalAppData.market = "eu/normal/neutral"
	T.Refresh()
	check(col.rows[4]:IsShown() and has(col.rows[3].left:GetText(), "Empty Vial") and col.rows[3].right:GetText() == "" and col.rows[1].right:GetText() == "",
		"the app's notices of another house stay as it wrote them, nobody named from this one")
	check(#mock.chatSent == 0, "still no message sent")
	T.frame:Hide()
	AzerothCapitalAppData = nil
	mock.owned[2], mock.commodityResults[3371] = nil, nil
end

-- ------------------------------------------------ the full scan's sellers
local function listing(itemID, count, unit, owner) return { itemID = itemID, count = count, buyout = unit * count, owner = owner } end
local function runScan(list)
	mock.replicate = list
	S.requested, S.atAuctionHouse = nil, true
	mock.now = mock.now + 16 * 60
	assert(S.Start(), "the scan starts: " .. tostring(S.status))
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
end
do
	runScan({
		listing(2447, 30, 20, "Varek"), listing(2447, 5, 22, "Varek"), listing(2447, 5, 18, "Brannoc"), listing(2447, 10, 30, "Liraen"),
		listing(2447, 2, 22, "Thalia-Stormrage"), listing(2447, 3, 25, nil),
		listing(4368, 1, 5000, "Thalia-Stormrage"),
		listing(765, 4, 3, nil), listing(765, 2, 3, ""),
		listing(3371, 7, 21, "Liraen"),
		listing(12360, 10, 900, "Ama"), listing(12360, 10, 910, "Bo"), listing(12360, 10, 920, "Cy"),
	})
	local scan = S.Last()
	check(scan and not S.running and scan.items[2447] and scan.items[765], "the scan is in")
	local names = {}
	for k, name in ipairs(scan.names or {}) do names[name] = k end
	check(scan.names and #scan.names == 6 and names.Varek and names["Thalia-Stormrage"] and names.Liraen and names.Ama and names.Bo and names.Cy and names.Brannoc == nil,
		"each name once, only those the items point to: " .. joined(scan.names))
	check(scan.items[2447][6] == string.format("4 %d 64 0 %d %d ? 0", names.Varek, names.Varek, names.Varek),
		"sellers, the top one and his share, then who sells at each level (the alt's, another's, unnamed, the player's own): " .. tostring(scan.items[2447][6]))
	check(scan.items[4368][6] == string.format("1 %d 100 %d", names["Thalia-Stormrage"], names["Thalia-Stormrage"]), "one auction, one seller: " .. tostring(scan.items[4368][6]))
	check(scan.items[765][6] == nil and #scan.items[765] == 5, "no name on its listings: nothing more saved")
	check(scan.items[3371][6] == string.format("1 %d 100 0", names.Liraen), "only the player sells it: " .. tostring(scan.items[3371][6]))
	check(scan.items[12360][6] == string.format("3 %d 33 %d %d %d", names.Ama, names.Ama, names.Bo, names.Cy), "three even sellers, one a level: " .. tostring(scan.items[12360][6]))
	local who = S.Sellers(scan, 2447)
	check(who.n == 4 and who.top == "Varek" and who.share == 64 and who.levels[1] == false and who.levels[2] == "Varek" and who.levels[4] == true and who.levels[5] == false, "read back")
	-- The undercut from the scan: the alt under the player's price is not.
	G.live[2447] = nil
	local price, by = A.Undercut(mock.owned[1])
	check(price == 20 and by == "Varek", "from the scan: the first level under you that is not the alt's, and its seller: " .. tostring(price) .. " " .. tostring(by))
	local cheap = { auctionID = 12, itemKey = { itemID = 2447 }, quantity = 5, buyoutAmount = 19, status = 0 }
	check(A.Undercut(cheap) == nil, "under the other player, over your alt only: not undercut")
	check(S.Under(scan, 4368, 6000) == 5000 and select(2, S.Under(scan, 4368, 6000)) == "Thalia-Stormrage", "an auction under yours, named")
	-- The guard's book from the scan: the levels only the player's
	-- characters sell at are left out, their units too.
	local book = G.BookFor(2447)
	check(book and book.lowest == 20 and book.total == 40 and #book.levels == 3, "the guard's book from the scan leaves your characters' levels out: " .. tostring(book and book.lowest) .. " " .. tostring(book and book.total))
	S.atAuctionHouse = false

	-- The line Shift adds to the tooltip: kept with the block, and drawn
	-- again when a new scan comes.
	local tip = mock.newTooltip()
	mock.tooltipHooks[1](tip, { id = 2447 })
	check(not has(joined(tip.lines), "venditori"), "without Shift: no sellers' line: " .. joined(tip.lines))
	IsShiftKeyDown = function() return true end
	tip.lines = {}
	mock.tooltipHooks[1](tip, { id = 2447 })
	check(has(joined(tip.lines), "4 venditori · Varek ha il 64%"), "with Shift: how many sell it and who holds most: " .. joined(tip.lines))
	tip.lines = {}
	mock.tooltipHooks[1](tip, { id = 12360 })
	check(has(joined(tip.lines), "3 venditori") and not has(joined(tip.lines), "ha il"), "nobody holds half: the count alone: " .. joined(tip.lines))
	tip.lines = {}
	mock.tooltipHooks[1](tip, { id = 4368 })
	check(has(joined(tip.lines), "1 venditore · Thalia-Stormrage ha il 100%"), "one seller: " .. joined(tip.lines))
	tip.lines = {}
	mock.tooltipHooks[1](tip, { id = 765 })
	check(not has(joined(tip.lines), "vendito"), "no names in the scan: no line: " .. joined(tip.lines))
	tip.lines = {}
	mock.tooltipHooks[1](tip, { id = 2447 })
	check(has(joined(tip.lines), "4 venditori · Varek ha il 64%"), "drawn again from what was kept")
	runScan({ listing(2447, 30, 20, "Varek"), listing(2447, 40, 21, "Ama") })
	tip.lines = {}
	mock.tooltipHooks[1](tip, { id = 2447 })
	check(has(joined(tip.lines), "2 venditori · Ama ha il 57%") and not has(joined(tip.lines), "4 venditori"), "a new scan: the line follows it: " .. joined(tip.lines))
	IsShiftKeyDown = function() return false end
	tip.lines = {}
	mock.tooltipHooks[1](tip, { id = 2447 })
	check(not has(joined(tip.lines), "venditori"), "Shift let go: gone again")
	ns.SetLanguage("en")
	check(S.SellersText(2447) == "2 sellers · Ama holds 57%", "in English: " .. tostring(S.SellersText(2447)))
	ns.SetLanguage(nil)
	S.atAuctionHouse = false
end

-- ------------------------------------- the scan's sellers, frame by frame
-- The game's profiling clock and frames, as test_frames.lua has them: a
-- listing costs time, each frame has its share, the end is spread too.
do
	local clock = { ms = 0, perListing = 0.004, perLook = 0.2 }
	function debugprofilestop()
		clock.ms = clock.ms + clock.perLook
		return clock.ms
	end
	local replicateInfo = C_AuctionHouse.GetReplicateItemInfo
	C_AuctionHouse.GetReplicateItemInfo = function(i)
		clock.ms = clock.ms + clock.perListing
		return replicateInfo(i)
	end
	local timers, frameTime = {}, 0
	local timer = C_Timer
	C_Timer = { After = function(delay, f) timers[#timers + 1] = { at = frameTime + math.max(0, delay or 0), f = f } end }
	local function frame()
		frameTime = frameTime + 1 / 60
		clock.ms = clock.ms + 1000 / 60
		local due, keep = {}, {}
		for _, t in ipairs(timers) do
			if t.at <= frameTime + 1e-9 then due[#due + 1] = t else keep[#keep + 1] = t end
		end
		timers = keep
		for _, t in ipairs(due) do t.f() end
	end
	-- 400 items, each with a few listings from a pool of sellers: other
	-- players, the player's characters, and listings with no name.
	-- (The generator's high bits: its low ones repeat in short cycles.)
	local seed = 99
	local function rand(n)
		seed = (seed * 1103515245 + 12345) % 2147483648
		return math.floor(seed / 65536) % n + 1
	end
	local POOL = { "Varek", "Ama", "Bo", "Cy", "Thalia-Stormrage", "Brannoc", "Liraen", "Kessa-AeriePeak", false, "" }
	local list = {}
	for k = 1, 400 do
		local id = 50000 + k
		for _ = 1, rand(14) do
			local owner = POOL[rand(#POOL)]
			list[#list + 1] = listing(id, rand(20), 100 + rand(12) * 5, owner or nil)
		end
	end
	mock.replicate = list
	S.requested, S.atAuctionHouse = nil, true
	mock.now = mock.now + 16 * 60
	assert(S.Start())
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	local reading, ending = 0, 0
	while S.running and reading + ending < 10000 do
		if S.index < S.total then reading = reading + 1 else ending = ending + 1 end
		frame()
	end
	C_Timer, debugprofilestop, C_AuctionHouse.GetReplicateItemInfo = timer, nil, replicateInfo
	S.atAuctionHouse = false
	check(reading > 3 and ending > 3, "read and summed up over several frames: " .. reading .. " + " .. ending)
	local scan = S.Last()
	-- The same sellers as worked out here in one go: per item the units of
	-- each name, the cheapest listings of others (8, cheapest first, the
	-- earlier first at one price), who sells at each of the 5 cheapest levels.
	local ACCOUNT = { Brannoc = true, Liraen = true, ["Kessa-AeriePeak"] = true }
	local byItem, order = {}, {}
	for _, l in ipairs(list) do
		local e = byItem[l.itemID]
		if not e then e = { units = {}, prices = {}, low = {} } byItem[l.itemID] = e order[#order + 1] = l.itemID end
		local unit = l.buyout / l.count
		e.prices[unit] = true
		if l.owner and l.owner ~= "" then e.units[l.owner] = (e.units[l.owner] or 0) + l.count end
		e.total = (e.total or 0) + l.count
		if not (l.owner and ACCOUNT[l.owner]) then e.low[#e.low + 1] = { unit = unit, name = l.owner or "", k = #e.low } end
	end
	local same, named, seen, atLevel = true, 0, {}, {}
	for _, id in ipairs(order) do
		local e = byItem[id]
		local n, top, most = 0, nil, 0
		for name, units in pairs(e.units) do
			n = n + 1
			if units > most or (units == most and name < top) then top, most = name, units end
		end
		table.sort(e.low, function(a, b) if a.unit ~= b.unit then return a.unit < b.unit end return a.k < b.k end)
		while #e.low > 8 do table.remove(e.low) end
		local prices = {}
		for p in pairs(e.prices) do prices[#prices + 1] = p end
		table.sort(prices)
		local levels = {}
		for i = 1, math.min(5, #prices) do
			local mark, unnamed
			for _, l in ipairs(e.low) do
				if l.unit == prices[i] then
					if l.name ~= "" then mark = l.name break end
					unnamed = true
				end
			end
			if not mark and unnamed then mark = true end
			if not mark then
				if #e.low < 8 or prices[i] < e.low[#e.low].unit then mark = false else break end
			end
			levels[#levels + 1] = mark
		end
		local who = S.Sellers(scan, id)
		if n == 0 then
			if who ~= nil then same = false io.stderr:write("  item " .. id .. ": sellers without a name\n") end
		else
			named = named + 1
			local ok = who and who.n == n and who.top == top and who.share == math.floor(most * 100 / e.total + 0.5) and #who.levels == #levels
			for i = 1, #levels do ok = ok and who.levels[i] == levels[i] end
			if not ok then same = false io.stderr:write("  item " .. id .. ": " .. tostring(scan.items[id][6]) .. "\n") end
			if who then
				seen[who.top] = true
				for _, l in ipairs(who.levels) do
					if type(l) == "string" then seen[l], atLevel[l] = true, true end
				end
			end
		end
	end
	check(same and named > 300, "the sellers of every item as worked out in one go: " .. named .. " items named")
	local distinct, count = {}, 0
	for _, name in ipairs(scan.names) do
		if not distinct[name] then count = count + 1 end
		distinct[name] = true
	end
	local used = 0
	for _ in pairs(seen) do used = used + 1 end
	check(count == #scan.names and count == used, "the names table: each name once, every one used: " .. joined(scan.names))
	check(not (atLevel.Brannoc or atLevel.Liraen or atLevel["Kessa-AeriePeak"]) and (distinct.Brannoc or distinct.Liraen),
		"the player's characters are named as the seller with the most units, never as who sells at a level")
end

check(#mock.chatSent == 0 and #mock.violations == 0, "no message sent, no restricted call")
check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. (function() local t = {} for _, e in ipairs(AzerothCapitalDB.errors or {}) do t[#t + 1] = tostring(e.m) end return joined(t) end)())

io.write(string.format("rivals tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
