-- Azeroth Capital — the farming's meter: what the player set off to farm
-- stays on screen until it is over, in a fight too.
--
--   [icon]  Farming: Westfall                          [ To a merchant ]
--           +1g 20s · ~12 min · 6g/h · more than your best elsewhere (5g/h)
--           Bags almost full: 2 slots · 14s of greys                    ×
--
-- It takes the next-step bar's place (Hud.lua: the same look, the same
-- spot on screen) while the player farms, and is a frame of its own: the
-- bar holds a secure button, which the game keeps an addon from showing,
-- hiding or moving in a fight, so the bar hides there; this one holds
-- none, and stays.
--
-- It shows:
--   * once the player sets off to a farm spot («Portami lì» on a farm row,
--     /ac farm 1, a gathering route: M.Start): first where to go, then,
--     from the first minute of farming, the meter; until the session is
--     over (Sessions.lua: ten minutes without a kill, a loot or a
--     gathering), its × is pressed, or the player asks the way to
--     something else before getting there;
--   * for whoever has the bar on, or follows something (Follow.lua), with
--     every farming session.
-- Never inside an instance, nor while a window of the auction house, the
-- mailbox, a merchant, the bank or a profession is open.
--
-- What it says is the one action's (Home.lua H.Hero asks M.Hero first), so
-- Today and the minimap say the same. It moves with what is looted, a few seconds after
-- at most, never every frame. In memory only: a login starts without.

local _, ns = ...
local M = {}
ns.Meter = M
local function T(it, en) return ns.T(it, en) end
local function num(v) return tonumber(v) or 0 end

-- Seconds a trip waits for the farming to begin; its draw after a loot.
M.WAIT, M.DRAW = 1800, 3

-- Minutes of farming in another zone after which that is what the player
-- does, not the way there.
M.ELSEWHERE = 3

-- The farm the player set off to: { place, what, farm (the spot's key), at,
-- from (seconds farmed so far where they were), seen (when it was last
-- farmed there) }.
M.trip = nil

local soon

-- The player sets off to a farm spot (`place`: for ns.Places; `what`: the
-- row's words, «Farma Mosshide Gnoll»; `key`: the spot's).
function M.Start(place, what, key)
	if type(place) ~= "table" or num(place.map) <= 0 then return nil end
	local cur = ns.Farming and ns.Farming.cur
	M.trip = { place = place, what = what and tostring(what) or nil, farm = key, at = ns.Now(), from = cur and num(cur.s) or 0 }
	ns.Hud.away = nil
	ns.Touch()
	soon()
	return true
end

function M.Stop()
	if not M.trip then return false end
	M.trip = nil
	ns.Touch()
	M.Update()
	return true
end

local function same(a, b)
	return a == b or type(a) == "table" and type(b) == "table" and num(a.map) == num(b.map) and num(a.x) == num(b.x) and num(a.y) == num(b.y)
end

-- The player asked the way to something else (`place`), follows something
-- or put it off (nil): a trip not begun yet is not what they do now.
function M.Went(place)
	local t = M.trip
	if t and not t.seen and not (place and same(place, t.place)) then M.Stop() end
end

-- The trip while it goes on: over once the farming there has been over for
-- as long as a session waits, or once it waited too long to begin.
local function trip()
	local t, F = M.trip, ns.Farming
	if not t then return nil end
	local now, cur = ns.Now(), F and F.cur
	if cur and num(cur.m) == num(t.place.map) and num(cur.e) >= t.at then t.seen = math.max(num(t.seen), num(cur.e)) end
	if t.seen and now - t.seen > F.END or not t.seen and now - t.at > M.WAIT then
		M.trip = nil
		return nil
	end
	return t, cur
end

-- On the way there, as what to do now: the goal's own step when it is that
-- farm. nil without a trip, at a place with a window of its own, or once it
-- was farmed.
local function way(t, cur, n)
	local S, H = ns.Session, ns.Home
	if not t or S and S.at then return nil end
	if t.seen and not (cur and num(cur.m) == num(t.place.map)) then return nil end
	local goal = H.GoalHero(n)
	if goal and type(goal.o) == "table" and same(goal.o.spot, t.place) then return goal end
	local p = t.place
	local where = p.z and p.x and p.y and string.format("%s %.1f, %.1f", ns.Plain(p.z), num(p.x), num(p.y)) or ns.Places.Describe(p)
	local hero = { source = "trip", kind = "farm", farm = t.farm, next = n, title = t.what or string.format(T("Farma %s", "Farm %s"), ns.Plain(p.n or p.z or "?")), detail = where,
		button = { kind = "action", label = T("Portami lì", "Take me there"), short = T("Vai", "Go"), run = function() return ns.Places.Go(p) end } }
	hero.tip = { hero.title, where, T("Dal primo minuto di farm qui vedi l'oro fatto e l'oro all'ora, anche in combattimento.", "From the first minute of farming, the gold made and the gold an hour are here, in a fight too.") }
	return hero
end

-- The farming as what to do now (Home.lua H.Hero, first of all): what goes
-- on, else the way to the one the player has just set off to. A creature or
-- two killed on the road is not yet the farming. `kept`: the way as it was
-- drawn last, not worked out again.
function M.Hero(n, kept)
	local t, cur = trip()
	local road = t and not t.seen and cur and num(cur.s) - (num(cur.at) <= t.at and t.from or 0) < M.ELSEWHERE * 60
	return not road and ns.Home.FarmHero(n) or kept or way(t, cur, n)
end

-- Whether it is wanted: a trip, or whoever has the bar.
function M.Wanted()
	local U = ns.Hud
	return not U.away and (trip() ~= nil or U.Wanted())
end

-- What it shows now; nil when it does not show.
function M.View()
	if not M.Wanted() or ns.Hud.Inside() then return nil end
	-- (In a fight the way there stays as it was drawn: only the farming's
	-- own figures are worked out then.)
	return M.Hero(nil, M.trip and M.waits and ns.InCombat() and M.Shown() and M.hero or nil)
end

function M.Shown() return M.frame ~= nil and M.frame:IsShown() and true or false end

-- Its ×: the trip, else what is followed (`say`: its words, for the hover).
local function stop(say)
	if not M.closes then return ns.Hud.StopFollowing(say) end
	if not say then return M.Stop() end
	if M.waits then return T("Non ci vado più", "I'm not going any more") end
	return T("Chiudi il contatore", "Close the meter"), T("Il farm continua a essere misurato: il riepilogo arriva alla fine.", "Your farming is still measured: its summary comes at the end.")
end

local function press()
	local b = M.hero and M.hero.button
	if type(b) ~= "table" or type(b.run) ~= "function" then return end
	ns.Safe(b.run)
	soon()
end

local function build()
	local Th, U = ns.Theme, ns.Hud
	local f = U.Shell("AzerothCapitalFarmMeter", "farmMeter", stop, function() return M.hero end)
	-- (No secure frame on it, ever: it could not move in a fight.)
	f.button = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"), "primary")
	f.button:SetSize(U.BUTTON_W, 24)
	f.button:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -10)
	f.button:SetScript("OnClick", press)
	f.button:Hide()
	-- Hidden by anything but the addon itself: it stays away with the bar,
	-- until the next trip or the key that brings the windows back.
	f:SetScript("OnHide", function(self) if not M.quiet and not self:IsShown() then ns.Hud.away = true end end)
	f:SetScript("OnShow", function() ns.Hud.away = nil end)
	f:Hide()
	M.frame = f
	U.ApplyScale()
	return f
end

local function draw(f, hero)
	local U = ns.Hud
	M.hero = hero
	-- On the way there: said what comes next, where no goal has the line.
	M.waits = hero.source ~= "farming"
	local note = hero.note
	if M.waits and not note then
		local text, _, followed = U.GoalLine()
		if followed or not text then note = T("La misura parte da sola, anche in combattimento", "The meter starts by itself, in a fight too") end
	end
	-- Its own ×, where the player's click alone keeps it on screen.
	M.closes = M.trip ~= nil and (M.waits or not U.Wanted())
	local b = type(hero.button) == "table" and hero.button.kind == "action" and hero.button or nil
	U.Paint(f, hero, U.W - 44 - 14 - (b and U.BUTTON_W or 0), note, M.closes)
	if b then
		f.button:SetText(U.Label(b))
		f.button:Show()
	else
		f.button:Hide()
	end
end

-- Shown, hidden or drawn again as things are; the bar gives it its place
-- and takes it back.
M.Update = ns.Steadily(function()
	local was = M.Shown()
	local hero = M.View()
	local f = M.frame
	if hero then
		f = f or build()
		if not was then
			if ns.Windows then ns.Windows.Place("farmMeter") end
			f:Show()
		end
		draw(f, hero)
	elseif was then
		M.quiet = true
		f:Hide()
		M.quiet = nil
	end
	if was ~= (hero ~= nil) and ns.Hud.Wanted() then ns.Hud.Update(true) end
end)

-- In the next moment, once for a burst.
soon = function() ns.Debounce("meter", 0.2, M.Update) end
M.Soon = soon

-- ---------------------------------------------------------------- wiring

-- What is looted moves it: drawn again once, M.DRAW seconds after the
-- first of a burst.
local function metered() if M.Shown() or M.Wanted() then ns.Debounce("meter.loot", M.DRAW, M.Update) end end
for _, event in ipairs({ "CHAT_MSG_LOOT", "CHAT_MSG_MONEY", "LOOT_CLOSED", "BAG_UPDATE_DELAYED" }) do ns.On(event, metered) end
-- A window opened or closed, a zone crossed, a fight over.
for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MERCHANT_SHOW", "MERCHANT_CLOSED", "MAIL_SHOW", "MAIL_CLOSED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
	"TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED" }) do
	ns.On(event, function() if M.Shown() or M.Wanted() then soon() end end)
end
ns.Theme.OnChange(function() if M.Shown() then M.Update() end end)
