-- Azeroth Capital — the next-step bar («Prossimo passo sullo schermo» /
-- «Next step on screen»): opt-in (off until the player turns it on: the
-- options page, /ac hud, or its offer in the news when the player sets off
-- to a farm spot), and shown all the same while something is followed
-- (Follow.lua: a profession to 300, a recipe to its sale), started by the
-- player's click and stopped by the bar's own ×. A small bar that keeps on screen the one action of Today
-- (Home.lua H.Hero) in one line, with its one button, and the gold the
-- session has made:
--
--   [icon]  Craft 5 Minor Healing Potion            [ Open Alchemy ]
--           +1g 20s · ~4 min · 18g/h · this session +4g 20s
--
-- While the player farms (Home.lua H.FarmHero) it is the farming's meter:
-- where, the gold made, the minutes, the gold an hour and whether it beats
-- the best the player measured elsewhere. It moves with what is looted, a
-- few seconds after at most, never every frame:
--
--   [icon]  Farming: Westfall
--           +1g 20s · ~12 min · 6g/h · more than your best elsewhere (5g/h)
--
-- With a goal (Goal.lua) the one action is the goal's first step, and a
-- thin line under it says how far the goal is: a bar from nothing to the
-- target along the bottom edge, the gold now of the target and the odds by
-- the deadline («Obiettivo: 12g di 100g · 35% entro domenica»). What it
-- shows is what is kept: the bar never works the odds out (G.Shown).
--
-- With something followed that line is its own: what it is and how far
-- («Alchimia 62/300 · fino a 75: 13 creazioni»), the × beside it.
--
-- Its button does what Today's does: the guide's own step where the
-- player stands (Session.lua S.Press, the Next step key's action at the
-- auction house), or the opportunity's first step (the way there, the
-- item searched or put in the sell window, the recipe picked); a
-- profession opens only by the secure button beside it, the player's own
-- click. Every purchase, post and craft stays the player's click on the
-- game's own button. A click on its line opens Today.
--
-- It is dragged anywhere (the place is remembered; /ac windows puts it
-- back), its size follows the terminal's (the options' 80–130 %). It hides
-- in combat and inside instances and comes back after; the key that closes
-- every window of the addon closes it too (and brings it back), Escape
-- leaves it, as the game's own bars. It covers only itself, and is drawn
-- again on the events the terminal listens to, never every frame.

local _, ns = ...
local U = {}
ns.Hud = U
local Th = ns.Theme

U.W, U.H, U.BUTTON_W = 440, 44, 160
-- Its height with the goal's line; what a title's second line adds (a
-- title is as long as the names in it, and as its language).
U.GOAL_H, U.LINE = 60, 13

-- Whether the player turned it on.
function U.On()
	return (ns.db and ns.db.settings and ns.db.settings.stepBar == true) or false
end

-- Whether there is something to show it for: turned on, or something is
-- followed.
function U.Wanted()
	return U.On() or (ns.Follow ~= nil and ns.Follow.Get() ~= nil)
end

-- Whether it may show now: wanted, not closed by the key, out of combat,
-- outside instances.
function U.Allowed()
	if not U.Wanted() or U.away then return false end
	if ns.InCombat() then return false end
	if IsInInstance then
		local ok, inside = pcall(IsInInstance)
		if ok and inside then return false end
	end
	return true
end

-- On or off (the options' switch, /ac hud). Returns whether it is on.
function U.SetOn(on)
	if not ns.db then return false end
	ns.db.settings.stepBar = on and true or nil
	U.away = nil
	U.Update()
	if ns.Options and ns.Options.Refresh then ns.Safe(ns.Options.Refresh) end
	return U.On()
end

function U.Toggle() return U.SetOn(not U.On()) end

-- The bar's lines for the one action: its title (in the bar's fewer words
-- where it has some: the hover and Today keep the whole sentence); then,
-- for one with a figure (an opportunity, the app's plan's step), what it
-- brings, how long and the gold an hour, and the gold this session made,
-- if any. Third value: the second without the session, for a bar with no
-- room for both.
function U.Lines(hero)
	local X = Th.X
	local H = ns.Home
	local title = hero and (hero.short or hero.title) or "Azeroth Capital"
	local parts = {}
	if hero and tonumber(hero.gold) and tonumber(hero.rate) then
		parts[#parts + 1] = X.gain .. ns.Signed(hero.gold) .. "|r"
		parts[#parts + 1] = H.MinutesText(hero.minutes)
		parts[#parts + 1] = X.accent .. H.RateWords(hero) .. "|r"
	end
	-- The farming's own gold, and what it is worth beside the other spots.
	if hero and hero.source == "farming" then
		parts[#parts + 1] = hero.compare
		return title, table.concat(parts, "  ·  ")
	end
	-- (Where a followed step is done: who, and in which zone.)
	if hero and hero.source == "follow" and hero.where then parts[1] = hero.where end
	local S = ns.Session
	local brief = #parts > 0 and table.concat(parts, "  ·  ") or nil
	local gold = S and S.SessionGold and S.SessionGold()
	-- (Nothing yet is said only where it has room: with no figures before it.)
	if gold then
		parts[#parts + 1] = string.format(ns.T("in questa sessione %s", "this session %s"), ((gold:sub(1, 1) == "-") and X.loss or X.gain) .. gold .. "|r")
	elseif #parts == 0 then
		parts[1] = ns.T("in questa sessione: ancora niente", "this session: nothing yet")
	end
	return title, table.concat(parts, "  ·  "), brief
end

-- The goal's line: its words and how far it is (0 to 1); nil without a
-- goal. What is followed has it first (third value: true).
function U.GoalLine()
	if ns.Follow then
		local text, share = ns.Follow.BarText()
		if text then return text, share, true end
	end
	local G = ns.Goal
	if not (G and G.BarText) then return nil end
	return G.BarText()
end

local function showTip(owner)
	if not GameTooltip then return end
	local hero = U.hero
	local lines = (hero and hero.tip) or { hero and hero.title or "Azeroth Capital", hero and hero.detail or nil }
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	local c = Th.C.accent
	for i, line in ipairs(lines) do
		if line then
			if i == 1 then GameTooltip:AddLine(tostring(line), c[1], c[2], c[3]) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
		end
	end
	local hint = ns.NotNow and ns.NotNow.Hint(hero)
	if hint then GameTooltip:AddLine(hint, 0.6, 0.6, 0.6, true) end
	GameTooltip:AddLine(ns.T("Clic: Oggi, con tutte le opportunità. Trascina: sposta la barra.", "Click: Today, with every opportunity. Drag: move the bar."), 0.6, 0.6, 0.6, true)
	GameTooltip:Show()
end

local function build()
	local f = CreateFrame("Frame", "AzerothCapitalStepBar", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(U.W, U.H)
	f:SetFrameStrata("MEDIUM")
	f:SetClampedToScreen(true)
	Th.Surface(f, "bar")
	if ns.Windows then
		ns.Windows.Attach(f, "stepBar", nil, function(frame) frame:SetPoint("TOP", UIParent, "TOP", 0, -120) end)
		-- Dragged by any part of it: no title bar to keep free.
		if f.dragHandle then f.dragHandle:Hide() end
	end
	f.icon = Th.Icon(f:CreateTexture(nil, "ARTWORK"))
	f.icon:SetSize(28, 28)
	f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -8)
	f.title = Th.Text(f, "strong")
	f.title:SetJustifyH("LEFT")
	if f.title.SetWordWrap then f.title:SetWordWrap(true) end
	if f.title.SetMaxLines then f.title:SetMaxLines(2) end
	f.title:SetWidth(U.W - 44 - U.BUTTON_W - 14)
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 42, -8)
	f.sub = Th.Text(f, "muted")
	f.sub:SetJustifyH("LEFT")
	if f.sub.SetWordWrap then f.sub:SetWordWrap(false) end
	f.sub:SetWidth(U.W - 44 - U.BUTTON_W - 14)
	f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 42, -25)
	-- The goal's line: its words, and a thin bar along the bottom edge.
	f.goal = Th.Text(f, "muted")
	f.goal:SetJustifyH("LEFT")
	if f.goal.SetWordWrap then f.goal:SetWordWrap(false) end
	f.goal:SetWidth(U.W - 44 - 14)
	f.goal:SetPoint("TOPLEFT", f, "TOPLEFT", 42, -40)
	f.goal:Hide()
	-- The × that stops what is followed, at the end of its line.
	f.stop = CreateFrame("Button", nil, f)
	f.stop:SetSize(16, 14)
	f.stop:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -7, 7)
	f.stop.text = Th.Text(f.stop, "muted")
	f.stop.text:SetPoint("CENTER", f.stop, "CENTER", 0, 0)
	f.stop.text:SetText("×")
	f.stop:SetScript("OnClick", function() if ns.Follow then ns.Safe(ns.Follow.Stop) end end)
	f.stop:SetScript("OnEnter", function(self)
		if not (GameTooltip and ns.Follow) then return end
		local c = Th.C.accent
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine(ns.T("Smetti di seguire", "Stop following"), c[1], c[2], c[3])
		GameTooltip:AddLine((ns.Follow.BarText()) or "", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	f.stop:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	f.stop:Hide()
	f.goalBack = f:CreateTexture(nil, "BORDER")
	Th.Tint(f.goalBack, "barBack")
	f.goalBack:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 3)
	f.goalBack:SetSize(U.W - 8, 2)
	f.goalBack:Hide()
	f.goalBar = CreateFrame("StatusBar", nil, f)
	f.goalBar:SetMinMaxValues(0, 1)
	Th.Bar(f.goalBar, "bar")
	f.goalBar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 3)
	f.goalBar:SetSize(U.W - 8, 2)
	f.goalBar:Hide()
	-- The button: the guide's step or the opportunity's first step.
	f.button = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"), "primary")
	f.button:SetSize(U.BUTTON_W, 24)
	f.button:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -10)
	f.button:SetScript("OnClick", function() ns.Safe(U.Press) end)
	f.button:Hide()
	-- Its secure twin: a profession opened by the player's own click, the
	-- recipe picked once its window opens (Home.lua H.PickOnOpen).
	f.open = Th.Button(CreateFrame("Button", "AzerothCapitalStepBarOpen", f, "SecureActionButtonTemplate,UIPanelButtonTemplate"), "primary", true)
	f.open:SetSize(U.BUTTON_W, 24)
	f.open:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -10)
	f.open:RegisterForClicks("AnyUp", "AnyDown")
	f.open:SetAttribute("type", "spell")
	f.open:SetScript("PostClick", function(self)
		if self.spell and ns.Home then ns.Safe(ns.Home.PickOnOpen, self.spell) end
		-- A step taken on the addon's advice (the session's summary).
		if ns.Recap then ns.Safe(ns.Recap.Acted, U.hero and (U.hero.o or U.hero)) end
	end)
	f.open:Hide()
	-- A click on the line (not a drag): Today; a right click: not now, and
	-- its item's menu.
	f:SetScript("OnMouseDown", function(self) self.dragged = false end)
	if f.HookScript then f:HookScript("OnDragStart", function(self) self.dragged = true end) end
	f:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" and not self.dragged and ns.Never and ns.NotNow and ns.NotNow.Offers(U.hero) then
			ns.Safe(ns.Never.Menu, U.hero and U.hero.o and U.hero.o.item, self, U.hero)
		end
		if button == "LeftButton" and not self.dragged and ns.Terminal and ns.Terminal.ShowTab then ns.Safe(ns.Terminal.ShowTab, "today") end
	end)
	f:SetScript("OnEnter", function(self) ns.Safe(showTip, self) end)
	f:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	-- Hidden by anything but the addon itself (the key that closes every
	-- window): it stays away until shown again (the key again, the switch).
	-- (The whole interface hidden, Alt+Z, runs this too: the bar itself is
	-- still shown then, and comes back with it.)
	f:SetScript("OnHide", function(self) if not U.quiet and not self:IsShown() then U.away = true end end)
	f:SetScript("OnShow", function() U.away = nil end)
	f:Hide()
	U.frame = f
	U.ApplyScale()
	return f
end

-- The terminal's size (the options' 80–130 %) for the bar too.
function U.ApplyScale()
	local f = U.frame
	if not (f and f.SetScale) or ns.InCombat() then return end
	local scale = ns.Options and ns.Options.Scale and ns.Options.Scale() or 1
	f:SetScale(scale)
end

-- Hidden by the addon (combat, an instance, the switch): not "closed".
local function quietHide(f)
	U.quiet = true
	f:Hide()
	U.quiet = nil
end

-- Shown or hidden as things are: on, allowed (U.Allowed); drawn when
-- shown. Nothing in combat (it holds a secure button).
-- `soon`: with what it said last, drawn again in the next frames.
function U.Update(soon)
	if ns.InCombat() then return end
	if not U.Allowed() then
		if U.frame and U.frame:IsShown() then quietHide(U.frame) end
		return
	end
	local f = U.frame or build()
	if not f:IsShown() then
		if ns.Windows then ns.Windows.Place("stepBar") end
		f:Show()
	end
	if soon and U.hero then U.Redraw() else U.Refresh() end
end

-- The bar's lines in the room there is: a title too long for one line
-- takes a second, and what is under it moves down; the session's gold goes
-- when the figures leave it no room (`brief`: U.Lines).
local function fit(f, wide, goal, sub, brief)
	f.title:SetWidth(wide)
	f.sub:SetWidth(wide)
	f.sub:SetText(sub or "")
	local measure = f.sub.GetUnboundedStringWidth or f.sub.GetStringWidth
	if brief and brief ~= "" and measure and (tonumber((measure(f.sub))) or 0) > wide then f.sub:SetText(brief) end
	local more = (tonumber((f.title.GetNumLines and f.title:GetNumLines())) or 1) > 1 and U.LINE or 0
	f.sub:ClearAllPoints()
	f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 42, -25 - more)
	f.goal:ClearAllPoints()
	f.goal:SetPoint("TOPLEFT", f, "TOPLEFT", 42, -40 - more)
	f:SetHeight((goal and U.GOAL_H or U.H) + more)
end

-- The one action, drawn: its icon, its line, its button (the secure one
-- changes out of combat only).
U.Refresh = ns.Steadily(function()
	local f = U.frame
	if not (f and f:IsShown()) then return end
	local P = ns.Perf
	local t0 = P and P.Clock()
	local H = ns.Home
	local hero = H and H.Hero and H.Hero()
	U.hero = hero
	local title, sub, brief = U.Lines(hero)
	f.title:SetText(title or "")
	f.sub:SetText(sub or "")
	local T = ns.Terminal
	local icon = T and T.KindIcon and T.KindIcon((hero and hero.o) or { item = hero and hero.item })
	if icon then f.icon:SetTexture(icon) f.icon:Show() else f.icon:Hide() end
	local goal, progress, followed = U.GoalLine()
	if followed then f.stop:Show() else f.stop:Hide() end
	f.goal:SetWidth(U.W - 44 - 14 - (followed and 18 or 0))
	if goal then
		f.goal:SetText(goal)
		f.goalBar:SetValue(progress or 0)
		f.goal:Show() f.goalBack:Show() f.goalBar:Show()
	else
		f.goal:Hide() f.goalBack:Hide() f.goalBar:Hide()
	end
	if not ns.InCombat() then
		-- (It holds a secure button: sized out of combat only.)
		local b = hero and hero.button or { kind = "none" }
		-- (Without a button the lines take its room.)
		local wide = U.W - 44 - 14 - (b.kind == "none" and 0 or U.BUTTON_W)
		fit(f, wide, goal, sub, brief)
		if b.kind == "open" then
			f.button:Hide()
			ns.Home.Arm(f.open, b)
			f.open.spell = b.spell or false
			f.open:SetText(U.Label(b))
			f.open:Show()
		else
			f.open:Hide()
			if b.kind == "guide" or b.kind == "action" then
				f.button:SetText(U.Label(b))
				if b.enabled == false then f.button:Disable() else f.button:Enable() end
				f.button:Show()
			else
				f.button:Hide()
			end
		end
	end
	if P then P.Add("today", P.Clock() - t0) end
end)

-- A button's words: the whole label while it fits the bar's button, else
-- its short word.
function U.Label(b)
	local label = b.label or ""
	local chars = select(2, label:gsub("[^\128-\191]", ""))
	if chars > 22 and b.short then return b.short end
	return label
end

-- Its button pressed: the one action's (Home.lua H.Press), then drawn
-- again.
function U.Press()
	if ns.InCombat() then return false end
	local did = ns.Home and ns.Home.Press(U.hero)
	if ns.Debounce then ns.Debounce("hud", 0.2, U.Refresh) else U.Refresh() end
	return did
end

-- Drawn again after a change: what it rests on worked out a piece a frame
-- first (each loot asks for it, and all of it in one frame was a hitch).
local function redraw()
	if not (U.frame and U.frame:IsShown()) then return end
	ns.Home.Soon("hud", U.Refresh)
end
U.Redraw = redraw
local function soon()
	if U.frame and U.frame:IsShown() then
		if ns.Debounce then ns.Debounce("hud", 0.5, redraw) else ns.Safe(U.Refresh) end
	end
end
U.Soon = soon

-- What is looted while farming moves the meter: drawn again once, U.METER
-- seconds after the first of a burst (a fight's end draws it too).
U.METER = 3
local function metered()
	if not (U.frame and U.frame:IsShown() and U.hero and U.hero.source == "farming") then return end
	if ns.Debounce then ns.Debounce("hud.meter", U.METER, redraw) end
end
for _, event in ipairs({ "CHAT_MSG_LOOT", "CHAT_MSG_MONEY", "LOOT_CLOSED" }) do ns.On(event, metered) end

-- ---------------------------------------------------------------- wiring

-- After the login's work, put off to the frames after it.
ns.On("PLAYER_LOGIN", function()
	U.away = nil
	if not U.Wanted() then return end
	if ns.Later then ns.Later("hud", function() U.Update() end) else ns.Safe(U.Update) end
end)
-- Combat: hidden just before the lockdown; back after it.
ns.On("PLAYER_REGEN_DISABLED", function()
	if U.frame and U.frame:IsShown() then quietHide(U.frame) end
end)
-- (Before the login's job has built it, nothing: the first showing is
-- that job's.)
ns.On("PLAYER_REGEN_ENABLED", function() if U.Wanted() and U.frame then ns.Safe(U.Update, true) end end)
-- An instance entered or left.
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
	ns.On(event, function() if U.Wanted() and U.frame then ns.Safe(U.Update, true) end end)
end
-- What moves the one action: the same events as the terminal's.
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MERCHANT_SHOW", "MERCHANT_CLOSED",
	"MAIL_SHOW", "MAIL_CLOSED", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_ITEM_CRAFTED_RESULT" }) do
	ns.On(event, soon)
end
if ns.News and ns.News.OnChange then ns.News.OnChange(soon) end
if ns.Services and ns.Services.OnChange then ns.Services.OnChange(soon) end
Th.OnChange(function() if U.frame and U.frame:IsShown() then ns.Safe(U.Refresh) end end)
