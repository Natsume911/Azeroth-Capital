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

-- ------------------------------------------------- a switch for a window
-- The game's windows the addon works in, a switch each (Options › In the
-- game's windows). Off, nothing of the addon's shows in that window or
-- beside it and nothing is written in it; the rest goes on. The trainer's
-- goes with the professions'. Saved as `settings.off`, { [window] = true }:
-- a window nobody turned off is on.
W.SWITCHES = { "auction", "craft", "merchant", "mail", "bank", "bags" }
local WITH = { trainer = "craft" }
function W.On(station)
	local off = ns.db and ns.db.settings and ns.db.settings.off
	return not (type(off) == "table" and off[WITH[station] or station] == true)
end

-- Who draws in the game's windows asks to be told of a switch (`fn(window,
-- on)`), and draws itself again or goes.
local switched = {}
function W.OnSwitch(fn) switched[#switched + 1] = fn end

-- A window's switch. Off, its panels close at once.
function W.SetOn(station, on)
	local s = ns.db and ns.db.settings
	if not s then return end
	station = WITH[station] or station
	local off = type(s.off) == "table" and s.off or {}
	off[station] = not on or nil
	s.off = next(off) ~= nil and off or nil
	if not on then
		W.Closed(station)
		for with, of in pairs(WITH) do if of == station then W.Closed(with) end end
	end
	for _, fn in ipairs(switched) do ns.Safe(fn, station, on and true or false) end
end

-- --------------------------------------------------- clear of the others
-- A panel the player has not put anywhere goes beside its game window,
-- where nothing else stands: on a wide screen the game's own profession
-- window opens beside the auction house, and other addons keep panels there
-- too. Everything is in the units of the whole interface.

-- A frame's { left, bottom, right, top }, nil when the game does not say.
local function rect(f)
	if type(f) ~= "table" or type(f.GetRect) ~= "function" then return nil end
	local ok, x, y, w, h = pcall(f.GetRect, f)
	if not ok or ns.Secret(x) or type(x) ~= "number" or type(y) ~= "number" or type(w) ~= "number" or type(h) ~= "number" then return nil end
	local own = type(f.GetEffectiveScale) == "function" and tonumber((f:GetEffectiveScale())) or 1
	local all = tonumber((UIParent:GetEffectiveScale())) or 1
	local s = all > 0 and own / all or 1
	return { x * s, y * s, (x + w) * s, (y + h) * s }
end

-- Whether a window of the game can be seen: shown, not see-through, and on
-- the screen (an addon that takes its place hides it in one of these ways).
function W.Seen(f)
	if type(f) ~= "table" or type(f.IsShown) ~= "function" or not f:IsShown() then return false end
	if type(f.IsVisible) == "function" and f:IsVisible() == false then return false end
	local alpha = type(f.GetEffectiveAlpha) == "function" and (f:GetEffectiveAlpha())
	if type(alpha) == "number" and not ns.Secret(alpha) and alpha < 0.05 then return false end
	local r = rect(f)
	local sw, sh = tonumber((UIParent:GetWidth())) or 0, tonumber((UIParent:GetHeight())) or 0
	if not r or sw <= 0 then return true end
	return r[3] > 0 and r[1] < sw and r[4] > 0 and r[2] < sh
end

-- How much of `a` lies under `b` (0 to 1).
local function under(a, b)
	local w, h = math.min(a[3], b[3]) - math.max(a[1], b[1]), math.min(a[4], b[4]) - math.max(a[2], b[2])
	local area = (a[3] - a[1]) * (a[4] - a[2])
	return w > 0 and h > 0 and area > 0 and w * h / area or 0
end

-- The windows on screen now besides the addon's own, as rectangles: shown,
-- taking the mouse, of a window's size, above the bars and the unit frames
-- and under what covers everything; with each, what hangs outside of it (its
-- tabs, a panel another addon puts there), and `host`, the window itself.
W.LAYERS = { MEDIUM = true, HIGH = true, DIALOG = true }
W.SMALL, W.TAB, W.WHOLE = 60, 20, 0.6
local function others(host)
	local out = {}
	local whole = W.WHOLE * (tonumber((UIParent:GetWidth())) or 0) * (tonumber((UIParent:GetHeight())) or 0)
	local function barred(f) return type(f) ~= "table" or (type(f.IsForbidden) == "function" and f:IsForbidden()) end
	local function large(r) return (r[3] - r[1]) * (r[4] - r[2]) > whole end
	local function children(f) return type(f.GetChildren) == "function" and { f:GetChildren() } or {} end
	-- (`of`: the window it hangs on.)
	local function add(f, of)
		if barred(f) or f == host then return nil end
		if not (f.IsVisible and f:IsVisible() and type(f.GetFrameStrata) == "function" and W.LAYERS[f:GetFrameStrata()]) then return nil end
		local name = type(f.GetName) == "function" and f:GetName()
		if type(name) == "string" and name:find("^AzerothCapital") then return nil end
		for _, e in pairs(W.all) do if e.frame == f then return nil end end
		if type(f.IsMouseEnabled) == "function" and not f:IsMouseEnabled() then return nil end
		local r, small = rect(f), of and W.TAB or W.SMALL
		if not r or r[3] - r[1] < small or r[4] - r[2] < small or large(r) or of and under(r, of) >= 0.5 then return nil end
		out[#out + 1] = r
		return r
	end
	local function window(f)
		local r = add(f)
		for _, c in ipairs(r and children(f) or {}) do add(c, r) end
	end
	for _, f in ipairs({ UIParent:GetChildren() }) do
		window(f)
		-- (The game's separate bags stand in a box as large as the screen,
		-- which does not take the mouse.)
		if not barred(f) and f ~= host and f.IsVisible and f:IsVisible() and type(f.IsMouseEnabled) == "function" and not f:IsMouseEnabled() then
			local r = rect(f)
			for _, c in ipairs(r and large(r) and children(f) or {}) do window(c) end
		end
	end
	local hr = host and rect(host)
	for _, f in ipairs(hr and children(host) or {}) do add(f, hr) end
	out[#out + 1] = hr
	return out
end

-- How much of the one the other covers, of whichever loses more: a tab is
-- small beside a panel, and gone under it all the same.
local function hit(a, b) return math.max(under(a, b), under(b, a)) end

-- Puts `f` beside `host`: at its right, else past what stands there, at its
-- left, under it; with no free place, where it covers least, the screen's
-- edge holding it. Returns "beside" at the host's right, as ever, else where
-- it went.
W.COVERED = 0.05
function W.Beside(f, host, gap)
	gap = gap or 4
	local hr = rect(host)
	local w, h = tonumber((f:GetWidth())), tonumber((f:GetHeight()))
	local sw, sh = tonumber((UIParent:GetWidth())) or 0, tonumber((UIParent:GetHeight())) or 0
	local all = hr and w and h and sw > 0 and sh > 0 and others(host) or {}
	-- The largest share of one thing, and the room taken from all of them.
	local function covered(x, top)
		local most, room, me = 0, 0, { x, top - h, x + w, top }
		for _, r in ipairs(all) do most, room = math.max(most, hit(me, r)), room + under(me, r) end
		return most, room
	end
	if #all == 0 or hr[3] + gap + w <= sw and covered(hr[3] + gap, hr[4]) <= W.COVERED then
		f:SetPoint("TOPLEFT", host, "TOPRIGHT", gap, 0)
		return "beside"
	end
	local places = { { "beside", hr[3] + gap, hr[4] } }
	local x = hr[3] + gap
	for _ = 1, #all do
		local past
		for _, r in ipairs(all) do
			if hit({ x, hr[4] - h, x + w, hr[4] }, r) > W.COVERED then past = math.max(past or 0, r[3]) end
		end
		if not past then break end
		x = past + gap
	end
	places[#places + 1] = { "past", x, hr[4] }
	places[#places + 1] = { "left", hr[1] - gap - w, hr[4] }
	-- (Under it, and under the tabs most of them have there.)
	places[#places + 1] = { "under", hr[1], hr[2] - 34 }
	local best, least
	for _, p in ipairs(places) do
		local left, top = math.max(0, math.min(p[2], sw - w)), math.min(sh, math.max(p[3], h))
		local most, room = covered(left, top)
		if most <= W.COVERED and left == p[2] and top == p[3] then
			best = p
			break
		end
		if not least or room < least - 1e-6 then best, least = { p[1], left, top }, room end
	end
	if not best or best[1] == "beside" then
		f:SetPoint("TOPLEFT", host, "TOPRIGHT", gap, 0)
		return "beside"
	end
	f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", best[2], best[3])
	return best[1]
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
		local how = e.default(f, host)
		e.placed = host and ("beside " .. tostring(name)) or "on screen"
		e.how = how
	end
	e.looked = ns.Clock()
	-- A new showing: what is seen of the game's window and of the visit
	-- starts from this moment.
	e.host = e.station and W.Host(e.station) and true or nil
	e.talking = e.station and W.Interacting(e.station) or nil
	if e.station then W.Wake() end
end

-- Registers a panel: `key` names it (and its saved position), `station`
-- the game window it belongs to (nil: none, it only moves), `default`
-- places it when the player has not (it gets the panel and the game's
-- window, or nil when that is not on screen; what it returns, W.Beside's
-- answer, has the panel step aside from what opens there later); `at`: the
-- key of the panel whose place it shares.
function W.Attach(f, key, station, default, at)
	W.all[key] = { frame = f, station = station, at = at, default = default or function(frame) frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0) end }
	f:SetMovable(true)
	f:EnableMouse(true)
	if f.SetClampedToScreen then f:SetClampedToScreen(true) end
	f:RegisterForDrag("LeftButton")
	local start = function()
		W.all[key].dragged = true
		f:StartMoving()
	end
	local stop = function()
		W.all[key].dragged = nil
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
	W.Aside(key)
	return false
end

-- Once a second, an open panel that stands where the addon put it looks
-- again at what stands there: a window opened after it (the profession's
-- beside the auction house, another addon's) would cover it or lie under
-- it, and it steps aside. Never from under the mouse. True when it moved.
W.LOOK = 1
function W.Aside(key)
	local e = W.all[key]
	if not (e and e.how and e.placed ~= "saved" and ns.Clock() - (e.looked or 0) >= W.LOOK) then return false end
	e.looked = ns.Clock()
	local f, host = e.frame, W.Host(e.station)
	if not host or e.dragged or (f.IsMouseOver and f:IsMouseOver()) then return false end
	local me = rect(f)
	if not me then return false end
	local covered = 0
	for _, r in ipairs(others(host)) do covered = math.max(covered, hit(me, r)) end
	if covered <= W.COVERED then return false end
	W.Place(key)
	-- (With no free place it is the same one again.)
	local now = rect(f)
	return not now or math.abs(now[1] - me[1]) > 1 or math.abs(now[4] - me[4]) > 1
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

