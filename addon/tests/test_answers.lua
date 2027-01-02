-- Tests of what the real game answers (Answers.lua): what worked and what
-- did not is counted for this version alone, a letter of one's own says how
-- it is signed and never by whom, the two windows together, the game's
-- button for the junk, and the full check tells it all. With Lua 5.1:
--
--   cd addon/tests && lua5.1 test_answers.lua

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

-- The game's own button for the junk: what it sells goes a moment after.
local BAG = { { 92001, 5 }, { 92002, 3 }, { 92001, 5 } }
local sells, selling = true, false
mock.itemInfo[92001] = { "Torn Pelt", 0, 1, 0, 20, 7, 15, 0, 0 }
mock.itemInfo[92002] = { "Plain Herb", 1, 1, 0, 20, 7, 7, 0, 0 }
mock.cachedItems[92001], mock.cachedItems[92002] = true, true
C_MerchantFrame.IsSellAllJunkEnabled = function() return true end
C_MerchantFrame.SellAllJunkItems = function() selling = sells end
local function arrives()
	if selling then for i = #BAG, 1, -1 do if BAG[i][1] == 92001 then table.remove(BAG, i) end end end
	selling = false
end
local bank = false
ReagentsFromBankAllowed = function() return bank end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local db = AzerothCapitalDB
db.settings.autoScan = false
local A, K = ns.Answers, ns.Checkup
C_Container.GetContainerNumSlots = function(b) return b == 0 and #BAG or 0 end
C_Container.GetContainerItemInfo = function(b, s)
	local x = b == 0 and BAG[s]
	return x and { itemID = x[1], stackCount = x[2], hyperlink = "|Hitem:" .. x[1] .. "|h[x]|h", isBound = false } or nil
end

local function said()
	local out = {}
	for i, l in ipairs(A.Say()) do out[i] = (l.bad and "!! " or "") .. l.text end
	return "\n" .. table.concat(out, "\n") .. "\n"
end
local function has(text) return said():find(text, 1, true) ~= nil end

-- -------------------------------------------------- nothing seen yet
do
	check(has("not seen yet with this version: a purchase confirmed by itself; several recipes learned with one press;"), "what was not seen yet: " .. said())
	check(not has("!!"), "nothing to look at")
	check(has("crafting takes what lies in the bank: no"), "what the client says of the bank")
	bank = true
	check(has("crafting takes what lies in the bank: yes"), "or that it does")
	check(has("the game's button for the junk: there"), "the button for the junk")
	local real = ReagentsFromBankAllowed
	ReagentsFromBankAllowed = nil
	check(has("crafting takes what lies in the bank: this client does not say"), "a client that does not say")
	ReagentsFromBankAllowed = function() error("no") end
	check(has("crafting takes what lies in the bank: not told"), "or that errs")
	ReagentsFromBankAllowed = real
end

-- ------------------------------------------------ worked, or did not
do
	check(A.Note("confirm", true) and A.Note("confirm", true), "noted")
	A.Note("learn", false, "one at a time")
	check(has("\na purchase confirmed by itself: 2 times, 0 not\n"), "what worked: " .. said())
	check(has("\n!! several recipes learned with one press: 0 times, 1 not (one at a time)\n"), "what never did is to look at")
	A.Note("learn", true)
	check(has("\nseveral recipes learned with one press: 1 times, 1 not (one at a time)\n"), "no more once it did")
	check(not A.Note("gold", true) and db.answers.gold == nil, "only what this file names")
	check(not has("not seen yet with this version: a purchase"), "it is seen")
	-- Another version, or another build of the game: asked again.
	db.answers.v = "0.1 x"
	check(has("not seen yet with this version: a purchase confirmed by itself;"), "another version starts afresh")
	db.answers = "broken"
	check(has("not seen yet with this version: a purchase confirmed by itself;"), "and so does what is not ours")
end

-- ------------------------------------------- how a letter is signed
do
	db.characters["Player-1403-0B000001"] = { name = "Altra", surname = "Dusk", guid = "Player-1403-0B000001" }
	db.characters["Player-1403-0B000002"] = { name = "Bo", guid = "Player-1403-0B000002" }
	for _, x in ipairs({ { "Altra Dusk", "name and surname" }, { "altra dusk", "name and surname" }, { "Altra Dusk-Northwind", "name, surname and realm" }, { "Altra", "the first name alone" },
		{ "Altra-Northwind", "the name and the realm" }, { "Bo", "the name" } }) do
		check(A.Signed(x[1]) == x[2], x[1] .. ": " .. tostring(A.Signed(x[1])))
	end
	for _, x in ipairs({ "Varek Stone", "Altrabo", "Alliance Auction House", "", 7 }) do check(A.Signed(x) == nil, "none of theirs: " .. tostring(x)) end
	check(A.Signed(nil) == nil, "a letter with no sender")
	mock.mail = { { sender = "Varek Stone", subject = "hello", money = 0, daysLeft = 20, items = {}, player = true }, { sender = "Altra Dusk", subject = "herbs", money = 0, daysLeft = 20, items = { { 92002, 3 } }, player = true } }
	mock.fire("MAIL_INBOX_UPDATE")
	mock.fire("MAIL_INBOX_UPDATE")
	check(has("\na letter of an own character is signed with: name and surname\n"), "told in words: " .. said())
	check(not has("Altra") and not has("Dusk") and not has("Varek"), "never by whom")
	mock.mail = {}
end

-- ---------------------------------------------- the two windows together
do
	local later = {}
	local after = C_Timer.After
	C_Timer.After = function(s, fn) later[#later + 1] = { s, fn } end
	local open = true
	local real = ns.Items.AuctionOpen
	ns.Items.AuctionOpen = function() return open end
	local function opens(stays)
		open = true
		mock.fire("TRADE_SKILL_SHOW")
		open = stays
		for _, x in ipairs(later) do if x[1] == 1 then x[2]() end end
		later = {}
	end
	opens(false)
	check(has("the profession window opened at the auction house: the auction house closes, at "), "one closes the other: " .. said())
	-- In the game's own order the auction house is closed by the time an
	-- addon hears of the profession; a minute later the two are unrelated.
	local function gone(seconds)
		db.answers.windows, open = nil, false
		mock.fire("AUCTION_HOUSE_CLOSED")
		mock.now = mock.now + seconds
		mock.fire("TRADE_SKILL_SHOW")
		for _, x in ipairs(later) do if x[1] == 1 then x[2]() end end
		later = {}
		return has("the auction house closes, at ")
	end
	check(gone(0), "closed by the game as the profession opens: " .. said())
	check(not gone(60), "a profession opened a minute after leaving: nothing to say")
	db.answers.windows = nil
	opens(true)
	check(has("both stay, at ") and has("units"), "or both stay, with how wide the interface is")
	db.answers.windows = nil
	open = false
	mock.fire("TRADE_SKILL_SHOW")
	for _, x in ipairs(later) do if x[1] == 1 then x[2]() end end
	check(db.answers.windows == nil, "away from the auction house: nothing to say")
	ns.Items.AuctionOpen, C_Timer.After = real, after
end

-- -------------------------------------------- the button for the junk
do
	local after = C_Timer.After
	C_Timer.After = function(_, fn)
		arrives()
		fn()
	end
	C_MerchantFrame.SellAllJunkItems()
	check(has("\nthe game's own button for the junk: 1 times, 0 not\n"), "pressed, and it sold: " .. said())
	C_MerchantFrame.SellAllJunkItems()
	check(has("\nthe game's own button for the junk: 1 times, 0 not\n"), "with no junk it says nothing")
	sells = false
	BAG[#BAG + 1] = { 92001, 2 }
	C_MerchantFrame.SellAllJunkItems()
	check(has("\nthe game's own button for the junk: 1 times, 1 not (still in the bags)\n"), "pressed, and nothing went")
	C_Timer.After = after
end

-- ------------------------------------- the ranks, the recipes of one name
do
	db.trainers = { alchemy = { at = 1, lines = { ["Journeyman Alchemist"] = { s = 50, c = 500, lv = 10, rk = 75, t = 1 }, ["Plain Potion"] = { s = 40, c = 20, i = 92002, t = 1 } } } }
	check(has("\nrank at a trainer: alchemy over 75 from skill 50, level 10\n"), "from when a rank is taught: " .. said())
	check(not has("Plain Potion") and not has("skill 40"), "the ranks alone")
	db.trainers = nil
	ns.Char().professions = { { name = "Tailoring", rank = 200, max = 225 } }
	db.schematics = { [12048] = { out = 9998, name = "Black Mageweave Vest", prof = "Tailoring", min = 1, max = 1, r = { { 92002, 2 } } }, [439086] = { out = 217246, name = "Black Mageweave Vest", prof = "Tailoring", min = 1, max = 1, r = { { 92002, 2 } } } }
	ns.Char().recipes = { [12048] = true, [439086] = true }
	ns.Touch()
	check(has("\ntailoring: 2 recipes listed by the game, 1 with the name of another\n"), "two of one name: " .. said())
end

-- ------------------------------------------------------- the full check
do
	db.answers = nil
	A.Note("recipe", true)
	A.Note("pin", false, "the map did not take it")
	if AuctionHouseFrame then AuctionHouseFrame:Hide() end
	K.Start()
	local text = table.concat(K.Report(), "\n")
	check(text:find("== what the game answered", 1, true), "a part of its own")
	check(text:find("\na recipe opened from the addon: 1 times, 0 not\n", 1, true), "what worked")
	check(text:find("\n!! a pin put on the map by itself: 0 times, 1 not (the map did not take it)\n", 1, true), "what never did, at the top too: " .. table.concat(db.check.look, " | "))
	check(not text:find("Altra", 1, true) and not text:find("Dusk", 1, true), "no name of a character")
end

check(#mock.recorded == 0, "no error of the addon: " .. tostring(mock.recorded[1]))
io.write(string.format("test_answers: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
