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
mock.fire("PLAYER_LOGIN")
local W = ns.Windows
AzerothCapitalDB.settings.autoScan = false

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

io.write(string.format("window tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
