-- Tests of how the addon's panels move and close (Windows.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_windows.lua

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
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

-- The game's own windows, closed.
for _, name in ipairs({ "MailFrame", "MerchantFrame", "BankFrame", "AuctionHouseFrame", "ProfessionsFrame" }) do
	_G[name] = mock.widget()
	_G[name]:Hide()
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
-- This file tests how the optional panels move and close: the panels are turned on (they are off by default).
AzerothCapitalDB.settings.panels = true
mock.fire("PLAYER_LOGIN")
local W = ns.Windows
AzerothCapitalDB.settings.autoScan = false
-- The mail panel shows when there is auction mail and nothing collects it
-- by itself: the letters stay for these tests.
AzerothCapitalDB.settings.autoMail = false

-- Where a panel is put: every SetPoint is remembered.
local function watch(f)
	f.points = {}
	f.SetPoint = function(self, ...) self.points[#self.points + 1] = { ... } end
	f.ClearAllPoints = function(self) self.points = {} end
end

-- ------------------------------------------------------------------ mail
MailFrame:Show()
mock.fire("MAIL_SHOW")
local mail = AzerothCapitalMailPanel
check(mail ~= nil and mail:IsShown(), "the mail panel opens with the mailbox")
check(W.all.mail and W.all.mail.placed == "beside MailFrame", "beside the game's mail window: " .. tostring(W.all.mail and W.all.mail.placed))

-- The game's window closes and no event says so: the panel still goes.
check(W.Check("mail") == false and mail:IsShown(), "while the mailbox is open the panel stays")
MailFrame:Hide()
check(W.Check("mail") == true and not mail:IsShown(), "the mail window closed: the panel closes with it, event or not")
check(W.Check("mail") == false, "and a closed panel is left alone")

-- The event alone is enough too.
MailFrame:Show()
mock.fire("MAIL_SHOW")
check(mail:IsShown(), "open again")
mock.fire("MAIL_CLOSED")
check(not mail:IsShown(), "MAIL_CLOSED closes it")

-- Another addon's mail window (the game's is never seen), and the client
-- can say whether the character is still at the mailbox.
MailFrame:Hide()
Enum = Enum or {}
Enum.PlayerInteractionType = { MailInfo = 17, Merchant = 5, Banker = 8, Auctioneer = 21 }
local at = { [17] = true }
C_PlayerInteractionManager = { IsInteractingWithNpcOfType = function(kind) return at[kind] == true end }
mock.fire("MAIL_SHOW")
check(mail:IsShown() and W.all.mail.placed == "on screen", "no game window on screen: placed on the screen instead of off it")
check(W.Check("mail") == false and mail:IsShown(), "still at the mailbox: it stays")
at[17] = false
check(W.Check("mail") == true and not mail:IsShown(), "walked away from the mailbox: it closes")

-- Nothing to go by (no window seen, the client cannot tell): only the
-- event closes it, never a guess.
C_PlayerInteractionManager = nil
mock.fire("MAIL_SHOW")
check(W.Check("mail") == false and mail:IsShown(), "with no signal it is not closed on a guess")
mock.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
check(not mail:IsShown(), "the interaction manager's event closes it")
mock.fire("MAIL_SHOW")
mock.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 5)
check(mail:IsShown(), "another kind of visit ending is not this one")
mock.fire("MAIL_CLOSED")

-- ------------------------------------------------------- moving a panel
watch(mail)
mail.GetPoint = function() return "TOPLEFT", nil, "BOTTOMLEFT", 412, 733 end
check(type(mail.OnDragStart) == "function" and type(mail.OnDragStop) == "function", "the panel can be dragged")
check(mail.dragHandle ~= nil and type(mail.dragHandle.OnDragStart) == "function", "and has a title bar to grab")
mail.OnDragStart(mail)
mail.OnDragStop(mail)
local saved = AzerothCapitalDB.settings.windows.mail
check(type(saved) == "table" and saved[1] == "TOPLEFT" and saved[2] == "BOTTOMLEFT" and saved[3] == 412 and saved[4] == 733, "where it was dropped is remembered")
MailFrame:Show()
mock.fire("MAIL_SHOW")
local p = mail.points[#mail.points]
check(W.all.mail.placed == "saved" and p[1] == "TOPLEFT" and p[2] == UIParent and p[3] == "BOTTOMLEFT" and p[4] == 412 and p[5] == 733, "and it opens there next time, not beside the window")
MailFrame:Hide()
check(W.Check("mail") == true, "a moved panel still closes with its window")

-- /ac windows puts everything back.
MailFrame:Show()
mock.fire("MAIL_SHOW")
SlashCmdList["AZEROTHCAPITAL"]("windows")
check(next(AzerothCapitalDB.settings.windows) == nil and W.all.mail.placed == "beside MailFrame", "/ac windows forgets the positions and puts the open panels back")
p = mail.points[#mail.points]
check(p[1] == "TOPLEFT" and p[2] == MailFrame and p[3] == "TOPRIGHT", "beside the mail window again")
mock.fire("MAIL_CLOSED")
MailFrame:Hide()

-- ------------------------------------------------- the profession window
ProfessionsFrame:Show()
AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 3, items = {
	[118] = { 300, 2000, 40, 310, { 300, 500 } }, [2447] = { 95, 9000, 90, 100, { 95, 2000 } }, [765] = { 58, 7000, 70, 60, { 58, 3000 } },
} }
mock.fire("TRADE_SKILL_SHOW")
local craft = AzerothCapitalCraftPanel
check(craft ~= nil and craft:IsShown(), "the craft panel opens with the profession window")
check(W.all.craft.placed == "beside ProfessionsFrame", "beside it: " .. tostring(W.all.craft.placed))
check(type(craft.OnDragStart) == "function", "it can be dragged too")
ProfessionsFrame:Hide()
check(W.Check("craft") == true and not craft:IsShown(), "and closes when the profession window does, without waiting for an event")
ProfessionsFrame:Show()
mock.fire("TRADE_SKILL_SHOW")
check(craft:IsShown(), "open again")
mock.fire("TRADE_SKILL_CLOSE")
check(not craft:IsShown(), "TRADE_SKILL_CLOSE closes it")
ProfessionsFrame:Hide()

-- ------------------------------------------------------ the auction house
AzerothCapitalDB.settings.auctionPanel = true
AuctionHouseFrame:Show()
mock.fire("AUCTION_HOUSE_SHOW")
local auction = AzerothCapitalAuctionPanel
check(auction ~= nil and auction:IsShown() and W.all.auction.placed == "beside AuctionHouseFrame", "the auction panel beside the auction window")
AuctionHouseFrame:Hide()
check(W.Check("auction") == true and not auction:IsShown(), "closes with it")
mock.fire("AUCTION_HOUSE_CLOSED")

-- A panel of one station is not closed by another's window.
MailFrame:Show()
mock.fire("MAIL_SHOW")
mock.fire("AUCTION_HOUSE_CLOSED")
mock.fire("TRADE_SKILL_CLOSE")
check(mail:IsShown(), "closing the auction house or a profession leaves the mail panel")
mock.fire("MAIL_CLOSED")

-- ------------------------------------------------------------ self-test
local status = table.concat(W.Status(), " | ")
check(has(status, "mail: closed") and has(status, "craft: closed") and has(status, "auction: closed"), "the self-test says where each panel is: " .. status)

-- ------------------------------------------------------------ options
-- The options page: each switch is its slash command, read and flipped
-- from one place.
do
	local O = ns.Options
	check(O ~= nil and AzerothCapitalOptions ~= nil, "the options page is built at login")
	local s = AzerothCapitalDB.settings
	-- Every switch reads what its command sets, and flips both ways.
	for _, it in ipairs(O.ITEMS) do
		local before = O.State(it.key)
		local after = O.Toggle(it.key)
		check(after == not before and O.State(it.key) == after, it.key .. ": the switch flips")
		check(O.Toggle(it.key) == before, it.key .. ": and flips back")
	end
	check(O.State("tooltip") == (s.tooltip == true) and O.State("sound") == (s.alertSound ~= false) and O.State("autoscan") == (s.autoScan ~= false), "a switch reads the same setting its command writes")
	s.autoScan = true
	ns.Command("autoscan")
	check(O.State("autoscan") == false, "a command typed in chat changes the page too")
	check(O.State("nothing") == false and O.Toggle("nothing") == false, "an unknown switch does nothing")
	-- The path's shopping list: a click moves to the next choice.
	s.levelSure = nil
	check(has(O.SureText(), "95"), "sure 95 times in 100 by default: " .. O.SureText())
	check(O.CycleSure() == 0.99 and has(O.SureText(), "99"), "then 99")
	check(O.CycleSure() == 0 and has(O.SureText(), "medie"), "then the averages: " .. O.SureText())
	check(O.CycleSure() == 0.95, "and round again")
	-- The terminal's size, within 80 % and 130 %.
	check(O.Scale() == 1 and O.SetScale(1.2) == 1.2 and s.terminalScale == 1.2, "the terminal's size is a setting")
	check(O.SetScale(5) == 1.3 and O.SetScale(0.1) == 0.8 and O.SetScale("x") == 1, "kept within reason")
	s.terminalScale = 7
	check(O.Scale() == 1.3, "a setting out of range is read within it")
	s.terminalScale = nil
	-- Without the game's options list the page opens as a window of its own.
	check(O.Open() == "window" and AzerothCapitalOptions:IsShown(), "/ac options opens the page")
	AzerothCapitalOptions:Hide()
	mock.printed = {}
	ns.Command("options")
	check(AzerothCapitalOptions:IsShown(), "by command too")
	-- In the game's options list when the client has one.
	local opened
	Settings = {
		RegisterCanvasLayoutCategory = function(frame, name) return { GetID = function() return 42 end, name = name } end,
		RegisterAddOnCategory = function() end,
		OpenToCategory = function(id) opened = id end,
	}
	O.category = Settings.RegisterCanvasLayoutCategory(AzerothCapitalOptions, "Azeroth Capital")
	check(O.Open() == "settings" and opened == 42, "where the game lists AddOns, the page opens there")
	Settings, O.category = nil, nil
	check(#ns.MissingFiles() == 0, "every file loaded, the options' included")
end

-- One key closes every window of the addon; pressed again, the terminal
-- and the cards it closed come back. Esc closes the panels too.
do
	UISpecialFrames = UISpecialFrames or {}
	local W = ns.Windows
	ns.Terminal.Show()
	local term = _G.AzerothCapitalTerminal
	check(term and term:IsShown(), "the terminal is open")
	ns.Items.Copy("Large Radiant Shard")
	local copy = _G.AzerothCapitalCopyBox
	local esc = {}
	for _, n in ipairs(UISpecialFrames) do esc[n] = true end
	check(esc.AzerothCapitalTerminal and esc.AzerothCapitalCopyBox, "Esc closes the terminal and the copy box")
	check(not esc.AzerothCapitalNextStep, "Esc leaves the Next step card alone")
	local closed = W.CloseAll()
	check(closed >= 2 and not term:IsShown() and not (copy and copy:IsShown()), "one key closes them all: " .. tostring(closed))
	check(W.CloseAll() < 0 and term:IsShown(), "pressed again, the terminal comes back")
	check(not (copy and copy:IsShown()), "the copy box does not")
	check(W.CloseAll() > 0 and not term:IsShown(), "and closes again")
	AzerothCapital_CloseAll()
	check(term:IsShown(), "the key binding's function does the same")
	ns.Command("close")
	check(not term:IsShown(), "/ac close too")
end

io.write(string.format("window tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
