-- The addon's panels behave like windows of the game: each can be dragged
-- (by its title bar or any empty part), stays where it was put, and closes
-- with the game window it belongs to.
--
-- "Closes with it" does not rest on one signal. A panel is hidden when the
-- game says the visit is over (the window's close event), when the game's
-- interaction manager says so, when the game's own window, once seen open,
-- is no longer on screen, and when the character is no longer talking to
-- that kind of NPC. Any one of them is enough, so a client that drops or
-- renames one still leaves no panel behind.

local _, ns = ...
local W = { all = {} }
ns.Windows = W

-- The game's windows a panel can belong to, by station (the first that is
-- on screen counts), and the name of the interaction with its NPC.
W.HOSTS = {
	auction = { "AuctionHouseFrame", "AuctionFrame" },
	craft = { "ProfessionsFrame", "TradeSkillFrame" },
	mail = { "MailFrame" },
	merchant = { "MerchantFrame" },
	bank = { "BankFrame", "BankPanel" },
	trainer = { "ClassTrainerFrame" },
}
local INTERACTION = { auction = "Auctioneer", mail = "MailInfo", merchant = "Merchant", bank = "Banker", trainer = "Trainer" }
local CLOSED = {
	auction = "AUCTION_HOUSE_CLOSED", craft = "TRADE_SKILL_CLOSE", mail = "MAIL_CLOSED",
	merchant = "MERCHANT_CLOSED", bank = "BANKFRAME_CLOSED", trainer = "TRAINER_CLOSED",
}

-- The station's game window when it is on screen; second value: its name.
function W.Host(station)
	for _, name in ipairs(W.HOSTS[station] or {}) do
		local f = _G[name]
		if type(f) == "table" and f.IsShown and f:IsShown() and (not f.IsVisible or f:IsVisible() ~= false) then return f, name end
	end
	return nil
end

-- Whether the character is at that kind of NPC now (nil: the client cannot tell).
function W.Interacting(station)
	local kind = INTERACTION[station]
	local types = Enum and Enum.PlayerInteractionType
	local M = C_PlayerInteractionManager
	if not (kind and types and types[kind] ~= nil and M and M.IsInteractingWithNpcOfType) then return nil end
	local ok, at = pcall(M.IsInteractingWithNpcOfType, types[kind])
	if not ok then return nil end
	return at and true or false
end

local function positions()
	if not (ns.db and ns.db.settings) then return nil end
	ns.db.settings.windows = ns.db.settings.windows or {}
	return ns.db.settings.windows
end

local function save(f, key)
	local all = positions()
	if not all then return end
	local e = W.all[key]
	key = e and e.at or key
	local point, _, relative, x, y = f:GetPoint(1)
	if type(point) == "string" then all[key] = { point, relative or point, tonumber(x) or 0, tonumber(y) or 0 } end
end

-- Puts a panel where the player left it, else where it belongs by default
-- (beside its game window, or on the screen when that is not there).
function W.Place(key)
	local e = W.all[key]
	if not e then return end
	local f = e.frame
	local all = positions()
	local pos = all and all[e.at or key]
	f:ClearAllPoints()
	if type(pos) == "table" and type(pos[1]) == "string" then
		f:SetPoint(pos[1], UIParent, type(pos[2]) == "string" and pos[2] or pos[1], tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
		e.placed = "saved"
	else
		local host, name = W.Host(e.station)
		e.default(f, host)
		e.placed = host and ("beside " .. tostring(name)) or "on screen"
	end
	-- A new showing: what is seen of the game's window and of the visit
	-- starts from this moment.
	e.host = e.station and W.Host(e.station) and true or nil
	e.talking = e.station and W.Interacting(e.station) or nil
	if e.station then W.Wake() end
end

-- Registers a panel: `key` names it (and its saved position), `station`
-- the game window it belongs to (nil: none, it only moves), `default`
-- places it when the player has not (it gets the panel and the game's
-- window, or nil when that is not on screen); `at`: the key of the panel
-- whose place it shares.
function W.Attach(f, key, station, default, at)
	W.all[key] = { frame = f, station = station, at = at, default = default or function(frame) frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0) end }
	f:SetMovable(true)
	f:EnableMouse(true)
	if f.SetClampedToScreen then f:SetClampedToScreen(true) end
	f:RegisterForDrag("LeftButton")
	local start = function() f:StartMoving() end
	local stop = function()
		f:StopMovingOrSizing()
		ns.Safe(save, f, key)
	end
	f:SetScript("OnDragStart", start)
	f:SetScript("OnDragStop", stop)
	-- The title bar is always free to grab (rows and buttons take the
	-- mouse elsewhere); the close button keeps its corner.
	local handle = CreateFrame("Frame", nil, f)
	handle:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
	handle:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, 0)
	handle:SetHeight(24)
	handle:EnableMouse(true)
	handle:RegisterForDrag("LeftButton")
	handle:SetScript("OnDragStart", start)
	handle:SetScript("OnDragStop", stop)
	f.dragHandle = handle
	-- Shown by any way at all: its checks start (see the ticker below).
	if station and f.HookScript then f:HookScript("OnShow", function() W.Wake() end) end
	return f
end

-- Looks at one panel: hides it when its game window, once seen on screen,
-- is gone, or the visit to its NPC, once seen, is over. True when it hid it.
function W.Check(key)
	local e = W.all[key]
	if not (e and e.station) then return false end
	local f = e.frame
	if not f:IsShown() then
		e.host, e.talking = nil, nil
		return false
	end
	if W.Host(e.station) then
		e.host = true
	elseif e.host then
		f:Hide()
		e.host, e.talking = nil, nil
		return true
	end
	local talking = W.Interacting(e.station)
	if talking then
		e.talking = true
	elseif talking == false and e.talking then
		f:Hide()
		e.host, e.talking = nil, nil
		return true
	end
	return false
end

-- The visit to a station is over: its panels close.
function W.Closed(station)
	for _, e in pairs(W.all) do
		if e.station == station and e.frame:IsShown() then
			e.frame:Hide()
			e.host, e.talking = nil, nil
		end
	end
end

-- Forgets every saved position (also the terminal's and its size, and the
-- seller's guard's) and puts the open panels back.
function W.Reset()
	local s = ns.db and ns.db.settings
	if not s then return end
	s.windows, s.guardPos, s.terminalPos, s.terminalSize = {}, nil, nil, nil
	for key, e in pairs(W.all) do
		if e.frame:IsShown() then W.Place(key) end
	end
	if ns.Terminal and ns.Terminal.ResetPlace then ns.Safe(ns.Terminal.ResetPlace) end
end

-- For the self-test: where each panel is and what it follows.
function W.Status()
	local out = {}
	for key, e in pairs(W.all) do
		local _, name = W.Host(e.station or "")
		out[#out + 1] = string.format("%s: %s, %s, game window %s", key, e.frame:IsShown() and "open" or "closed", e.placed or "not placed yet", name or "not on screen")
	end
	table.sort(out)
	return out
end

for station, event in pairs(CLOSED) do
	ns.On(event, function() W.Closed(station) end)
end
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
	local types = Enum and Enum.PlayerInteractionType
	if not types then return end
	for station, name in pairs(INTERACTION) do
		if types[name] ~= nil and types[name] == kind then W.Closed(station) end
	end
end)

-- A few times a second, each open panel is checked against its game window.
-- Only while a panel that belongs to a game window is open: with none open
-- the frame has no OnUpdate script at all (the game calls a frame's script
-- every frame drawn). A panel waking it: shown (its OnShow), or placed
-- (W.Place, called before every Show of the addon's own).
local ticker = CreateFrame("Frame")
W.ticker = ticker
local since, ticking = 0, false

-- Whether a panel that follows a game window is open.
local function watching()
	for _, e in pairs(W.all) do
		if e.station and e.frame:IsShown() then return true end
	end
	return false
end

local function tick(_, elapsed)
	since = since + (tonumber(elapsed) or 0)
	if since < 0.2 then return end
	since = 0
	for key in pairs(W.all) do ns.SafeLoop("windows:" .. tostring(key), W.Check, key) end
	-- Every panel closed (W.Check has forgotten what each saw): the checks
	-- stop until one opens again.
	if not watching() then
		ticker:SetScript("OnUpdate", nil)
		ticking = false
	end
end

-- Starts the checks (nothing when they run already).
function W.Wake()
	if ticking then return end
	ticking = true
	ticker:SetScript("OnUpdate", tick)
end

-- ------------------------------------------------------------- one key
-- Like the game's bag key: one key closes every window of the addon, and
-- pressed again opens those it closed. Esc closes them too (they are in
-- the game's list of windows Esc closes).
W.NAMED = {
	"AzerothCapitalTerminal", "AzerothCapitalEnchanting", "AzerothCapitalEnchantingMenu", "AzerothCapitalEnchantingFee",
	"AzerothCapitalSelftestWindow", "AzerothCapitalCopyBox", "AzerothCapitalEnchantingAlert",
	"AzerothCapitalResults", "AzerothCapitalStepBar", "AzerothCapitalFarmMeter", "AzerothCapitalNetwork",
}
-- Opened again by the key: the windows that do not belong to a game window
-- (and the next-step bar, or the farming's meter in its place).
local AGAIN = { AzerothCapitalTerminal = true, AzerothCapitalEnchanting = true, AzerothCapitalStepBar = true, AzerothCapitalFarmMeter = true, AzerothCapitalNetwork = true }
local closedLast

local function shownFrames()
	local out, seen = {}, {}
	local function add(f, name)
		if type(f) == "table" and not seen[f] and f.IsShown and f:IsShown() and f.Hide then
			seen[f] = true
			out[#out + 1] = { frame = f, name = name }
		end
	end
	for _, name in ipairs(W.NAMED) do add(_G[name], name) end
	for key, e in pairs(W.all) do add(e.frame, key) end
	-- The options page as a window of its own (not inside the game's options).
	local o = _G.AzerothCapitalOptions
	if type(o) == "table" and o.GetParent and o:GetParent() == UIParent then add(o, "AzerothCapitalOptions") end
	return out
end

-- Closes every window of the addon; with none open, opens again those the
-- last press closed. Returns how many it closed (negative: opened).
function W.CloseAll()
	local open = shownFrames()
	if #open > 0 then
		closedLast = {}
		for _, e in ipairs(open) do
			e.frame:Hide()
			if AGAIN[e.name] then closedLast[#closedLast + 1] = e.name end
		end
		return #open
	end
	-- (In a fight none of them may show: the next press after it.)
	if ns.InCombat() then return 0 end
	local again = closedLast or {}
	closedLast = nil
	for _, name in ipairs(again) do
		if name == "AzerothCapitalTerminal" and ns.Terminal and ns.Terminal.Show then
			ns.Terminal.Show()
		elseif (name == "AzerothCapitalStepBar" or name == "AzerothCapitalFarmMeter") and ns.Hud and ns.Hud.Both then
			-- By their own rules (never inside an instance), whichever of the
			-- two is due now.
			ns.Hud.away = nil
			ns.Hud.Both()
		else
			local f = _G[name]
			if type(f) == "table" and f.Show then f:Show() end
		end
	end
	return -#again
end

BINDING_NAME_AZEROTHCAPITAL_CLOSE = ns.T("Chiudi (o riapri) tutte le finestre di Azeroth Capital", "Close (or reopen) every Azeroth Capital window")
function AzerothCapital_CloseAll() ns.Safe(W.CloseAll) end

-- Windows Esc closes: added to the game's list as each is made.
function W.Escape(name)
	if type(UISpecialFrames) ~= "table" or type(name) ~= "string" then return end
	for _, n in ipairs(UISpecialFrames) do
		if n == name then return end
	end
	table.insert(UISpecialFrames, name)
end

