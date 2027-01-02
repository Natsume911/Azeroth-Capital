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
-- (An account past its first login: Today does not open by itself.)
AzerothCapitalDB.guide = { done = 1 }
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

-- ---------------------------- the profession window, the auction house
-- The game's own windows carry the work there: no panel of the addon's
-- opens beside them (the Auction and Profession panels were retired).
ProfessionsFrame:Show()
mock.fire("TRADE_SKILL_SHOW")
AuctionHouseFrame:Show()
mock.fire("AUCTION_HOUSE_SHOW")
check(W.all.craft == nil and W.all.auction == nil and AzerothCapitalCraftPanel == nil and AzerothCapitalAuctionPanel == nil, "no panel of the addon's beside the profession window or the auction house")
AuctionHouseFrame:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")
mock.fire("TRADE_SKILL_CLOSE")
ProfessionsFrame:Hide()

-- A panel of one station is not closed by another's window.
MailFrame:Show()
mock.fire("MAIL_SHOW")
mock.fire("AUCTION_HOUSE_CLOSED")
mock.fire("TRADE_SKILL_CLOSE")
check(mail:IsShown(), "closing the auction house or a profession leaves the mail panel")
mock.fire("MAIL_CLOSED")

-- ------------------------------------------- clear of the other windows
-- On a screen 1,920 wide and 1,080 high in the interface's units, a frame
-- stands where its rectangle says; what was anchored to what is read back.
do
	local was = mock.screen
	mock.setScreen(1920, 1080, 768 / 1080)
	local function at(f, left, top, width, height, strata)
		f.GetRect = function() return left, top - height, width, height end
		f.GetEffectiveScale = function() return UIParent:GetEffectiveScale() end
		f.GetWidth, f.GetHeight = function() return width end, function() return height end
		f.IsVisible = function(self) return self:IsShown() end
		f.IsMouseEnabled = function() return true end
		f.GetFrameStrata = function() return strata or "MEDIUM" end
		f.IsForbidden = function() return false end
		return f
	end
	local kids = {}
	local hadKids = rawget(UIParent, "mockKids")
	UIParent.mockKids = kids
	local house = at(mock.widget(), 16, 964, 800, 538)
	local hung = {}
	house.mockKids = hung
	AuctionHouseFrame = house
	kids[1] = house
	local moved
	local panel = at(mock.widget(), 0, 964, 320, 300, "HIGH")
	W.Attach(panel, "aside", "auction", function(f, host) return W.Beside(f, host, 4) end)
	watch(panel)
	local function where()
		W.Place("aside")
		local q = panel.points[#panel.points]
		return W.all.aside.how, q
	end
	local how, q = where()
	check(how == "beside" and q[2] == house and q[3] == "TOPRIGHT" and q[4] == 4, "alone: at the auction house's right, as ever")
	-- The game's profession window, beside the auction house.
	local craft = at(mock.widget(), 903, 964, 782, 538)
	kids[2] = craft
	how, q = where()
	check(how == "under" and q[2] == UIParent and q[4] == 16 and q[5] == 964 - 538 - 34, "the profession window there and no room past it: under the auction house (" .. tostring(how) .. ")")
	-- Another addon's narrow panel: past it.
	craft:Hide()
	kids[3] = at(mock.widget(), 818, 964, 260, 400, "HIGH")
	how, q = where()
	check(how == "past" and q[4] == 818 + 260 + 4 and q[5] == 964, "another addon's panel there: past it (" .. tostring(how) .. " " .. tostring(q[4]) .. ")")
	kids[3]:Hide()
	-- One that hangs on the game's window, outside of it.
	hung[1] = at(mock.widget(), 818, 964, 200, 300)
	hung[2] = at(mock.widget(), 40, 900, 300, 400)
	how, q = where()
	check(how == "past" and q[4] == 818 + 200 + 4, "the same for a panel hung on the auction house, not for what is inside it")
	hung[1]:Hide()
	-- What is no window leaves it where it is: without the mouse, under the
	-- windows, over the whole screen, small, and the addon's own.
	local quiet = at(mock.widget(), 818, 964, 300, 400)
	quiet.IsMouseEnabled = function() return false end
	local own = at(mock.widget(), 818, 964, 300, 400)
	own.GetName = function() return "AzerothCapitalStepBar" end
	kids[4], kids[5], kids[6], kids[7], kids[8] = quiet, at(mock.widget(), 818, 964, 300, 400, "LOW"), at(mock.widget(), 0, 1080, 1920, 1080, "DIALOG"), at(mock.widget(), 830, 900, 40, 40), own
	how = where()
	check(how == "beside", "frames that are no window do not move it")
	-- Something opens there later: it steps aside within a second, not from
	-- under the mouse, and the player's own place stays.
	panel:Show()
	local now = ns.Clock
	local clock = now()
	ns.Clock = function() return clock end
	W.all.aside.looked = clock
	panel.GetRect = function(self)
		local a = self.points[#self.points]
		if a and a[2] == UIParent then return a[4], a[5] - 300, 320, 300 end
		return 820, 664, 320, 300
	end
	W.Place("aside")
	craft:Show()
	W.all.aside.looked = clock
	check(W.Aside("aside") == false, "not before a second")
	clock = clock + 1
	panel.IsMouseOver = function() return true end
	check(W.Aside("aside") == false, "not from under the mouse")
	clock = clock + 1
	panel.IsMouseOver = function() return false end
	check(W.Aside("aside") == true and W.all.aside.how == "under", "the profession window opened there: it steps aside")
	moved = AzerothCapitalDB.settings.windows
	AzerothCapitalDB.settings.windows = { aside = { "CENTER", "CENTER", 5, 6 } }
	W.Place("aside")
	clock = clock + 1
	check(W.all.aside.placed == "saved" and W.Aside("aside") == false, "where the player put it, it stays")
	AzerothCapitalDB.settings.windows = moved
	ns.Clock = now
	panel:Hide()
	W.all.aside = nil
	rawset(UIParent, "mockKids", hadKids)
	AuctionHouseFrame = mock.widget()
	AuctionHouseFrame:Hide()
	mock.screen = was
end

-- The same with the windows of the game's own sizes and places (from its
-- source: 16 from the left and 116 from the top; the auction house 800 by
-- 538 with 20 more at its left, the professions' 673 by 594 with 35 more
-- and three tabs at its right, the bank 480 wide with a tab for each page).
do
	local S = dofile("screen_world.lua")
	local was, hadKids, now = mock.screen, rawget(UIParent, "mockKids"), ns.Clock
	local had = { AuctionHouseFrame, MerchantFrame, BankFrame, ProfessionsFrame }
	local clock = now()
	ns.Clock = function() return clock end
	local function tabs(window, n)
		window.mockKids = {}
		for k = 1, n do window.mockKids[k] = S.At(mock.widget(), window.L + window.w, window.T - 60 - (k - 1) * 57, 50, 55) end
		return window
	end
	local function panel(station, width, height, gap)
		local f = S.Panel(mock.widget(), width, height)
		W.Attach(f, "sized", station, function(p, host) return W.Beside(p, host, gap) end)
		f:Show()
		W.Place("sized")
		return f
	end
	local function aside()
		clock = clock + 2
		return W.Aside("sized")
	end
	local function how() return W.all.sized.how end

	-- The auction house and a profession side by side, five bags open at the
	-- right edge (in a box as large as the screen that lets the mouse
	-- through): there is room under the auction house.
	local kids = S.Start(mock, 1920, 1080)
	local house = S.At(mock.widget(), 36, 964, 800, 538)
	local craft = tabs(S.At(mock.widget(), 903, 964, 673, 594), 3)
	local box = S.At(mock.widget(), 0, 1080, 1920, 1080, "MEDIUM", false)
	box.mockKids = {}
	for k = 1, 5 do
		local column = k > 4 and 1 or 0
		box.mockKids[k] = S.At(mock.widget(), 1732 - column * 189, 305 + (column == 1 and 0 or (k - 1) * 228), 178, 220)
	end
	AuctionHouseFrame, ProfessionsFrame = house, craft
	kids[1], kids[2], kids[3] = house, craft, box
	local f = panel("auction", 320, 320, 4)
	local over = S.Over(f, house) + S.Over(f, craft)
	for _, w in ipairs({ craft, box }) do for _, c in ipairs(w.mockKids) do over = over + S.Over(f, c) end end
	check(how() == "under" and over == 0, "the professions' tabs and the open bags are left clear: " .. how() .. ", " .. over .. " covered")
	-- A wider screen, no bag open: past the tabs, not over them.
	kids = S.Start(mock, 2133, 1200)
	house.T, craft.T = 1084, 1084
	tabs(craft, 3)
	kids[1], kids[2] = house, craft
	f = panel("auction", 320, 320, 4)
	over = S.Over(f, craft)
	for _, c in ipairs(craft.mockKids) do over = over + S.Over(f, c) end
	check(how() == "past" and over == 0, "past the tabs of the professions: " .. how() .. ", " .. over .. " covered")
	-- The game's window at the right edge: at its left, never over it.
	kids = S.Start(mock, 1920, 1080)
	house = S.At(mock.widget(), 1100, 964, 800, 538)
	AuctionHouseFrame, kids[1] = house, house
	f = panel("auction", 320, 320, 4)
	check(how() == "left" and S.Over(f, house) == 0, "the auction house moved to the right edge: " .. how() .. ", " .. S.Over(f, house) .. " covered")
	AuctionHouseFrame = nil
	MerchantFrame = S.At(mock.widget(), 1560, 964, 336, 444)
	kids[1] = MerchantFrame
	f = panel("merchant", 260, 190, 2)
	check(how() == "left" and S.Over(f, MerchantFrame) == 0, "a merchant there: " .. how() .. ", " .. S.Over(f, MerchantFrame) .. " covered")
	MerchantFrame = had[2]

	-- The bank: past the tabs of its pages. Then a profession opens and the
	-- game pushes the bank to the right: the panel does not stay over it.
	kids = S.Start(mock, 1500, 844)
	local bank = tabs(S.At(mock.widget(), 16, 728, 480, 460), 2)
	BankFrame, ProfessionsFrame = bank, nil
	kids[1] = bank
	f = panel("bank", 260, 190, 2)
	check(how() == "past" and S.Over(f, bank.mockKids[1]) + S.Over(f, bank.mockKids[2]) == 0, "past the tabs of the bank's pages: " .. how())
	craft = tabs(S.At(mock.widget(), 51, 728, 673, 594), 3)
	ProfessionsFrame, kids[2] = craft, craft
	bank.L = 833
	tabs(bank, 2)
	check(aside() and S.Over(f, bank) + S.Over(f, bank.mockKids[1]) + S.Over(f, bank.mockKids[2]) == 0, "the bank moved by the game: not over it: " .. how() .. ", " .. S.Over(f, bank))
	BankFrame, ProfessionsFrame = had[3], had[4]

	-- No room for a tall list beside two windows: where it covers least, and
	-- it stays there.
	kids = S.Start(mock, 1707, 960)
	house = S.At(mock.widget(), 36, 844, 800, 538)
	craft = tabs(S.At(mock.widget(), 903, 844, 673, 594), 3)
	AuctionHouseFrame, kids[1], kids[2] = house, house, craft
	f = panel("auction", 356, 472, 4)
	local hid = S.Over(f, house) + S.Over(f, craft)
	check(hid < 0.4 * 356 * 472 and S.Over(f, craft) == 0, string.format("no free place: %s, %d%% of it over the others", tostring(how()), math.floor(100 * hid / (356 * 472))))
	local moved = false
	for _ = 1, 5 do moved = aside() or moved end
	check(not moved and S.Over(f, house) + S.Over(f, craft) == hid, "and there it stays")

	W.all.sized = nil
	ns.Clock = now
	AuctionHouseFrame, MerchantFrame, BankFrame, ProfessionsFrame = had[1], had[2], had[3], had[4]
	rawset(UIParent, "mockKids", hadKids)
	mock.screen = was
end

-- ------------------------------------------------ a switch for a window
do
	local told = {}
	W.OnSwitch(function(station, on) told[#told + 1] = station .. (on and "+" or "-") end)
	check(W.On("mail") and W.On("auction") and W.On("trainer") and AzerothCapitalDB.settings.off == nil, "every window on, nothing saved")
	MailFrame:Show()
	mock.fire("MAIL_SHOW")
	check(mail:IsShown(), "the mail panel is open")
	W.SetOn("mail", false)
	check(not W.On("mail") and W.On("auction") and not mail:IsShown(), "the mail's off: its panel closes, the others stay on")
	W.SetOn("craft", false)
	check(not W.On("craft") and not W.On("trainer"), "the trainer's goes with the professions'")
	W.SetOn("trainer", true)
	W.SetOn("mail", true)
	check(W.On("craft") and W.On("mail") and AzerothCapitalDB.settings.off == nil, "on again, and nothing is left saved")
	check(table.concat(told, " ") == "mail- craft- craft+ mail+", "whoever draws there is told: " .. table.concat(told, " "))
	mock.fire("MAIL_CLOSED")
	MailFrame:Hide()
end

-- ------------------------------------------------------------ self-test
local status = table.concat(W.Status(), " | ")
check(has(status, "mail: closed") and not has(status, "craft:") and not has(status, "auction:"), "the self-test says where each panel is: " .. status)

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
-- and the welcome it closed come back. Esc closes them too.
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
	check(not esc.AzerothCapitalNextStep and not esc.AzerothCapitalAuctionPanel and not esc.AzerothCapitalCraftPanel, "no retired panel in Esc's list")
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
