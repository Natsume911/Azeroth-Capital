-- Azeroth Capital — the session's summary. When a play session ends and it
-- made gold with the addon's advice followed, one small card, once, in the
-- addon's style: «Il tuo oro oggi: +12g 40s · 11g 20s all'ora · consiglio
-- seguito: Vendi 6× Vision Dust» / «Your gold today: +12g 40s · 11g 20s an
-- hour · advice you followed: Sell 6× Vision Dust». The gold is the
-- character's own change, whatever made it: never called the addon's. Closable; never in chat, never in combat or an
-- instance; the options' Advanced page turns it off.
--
-- What it says is what the addon measures, never a figure made up (one
-- not known is left out):
--   today's gold  what each session of the day made on this character (its
--                 gold now against the gold at login, Session.lua's
--                 S.startMoney), summed;
--   an hour       that gold over the time the character played today
--                 (Session.lua's ns.Play: a pause over 10 minutes is no
--                 play), from 10 minutes of play up;
--   best          of the steps the player took on the addon's advice (the
--                 one action's button, a row's button, the next-step bar,
--                 the Next step key), the one with the highest figure.
-- A session counts when its own gold reached R.MIN and at least one such
-- step was taken in it.
--
-- With a goal (Goal.lua) the session is the goal's checkpoint, and the
-- card says so on a second line: «Sessione: previsto +2g, reale +1g 20s ·
-- 100g entro domenica: 35% · probabile entro il 2 gennaio» (what the plan
-- expected of the minutes played, what the character's gold did, the
-- goal's odds and likely day now). Such a session counts from
-- Goal.lua's G.MIN_SESSION minutes of play, whatever its gold (a session
-- that lost gold is said as it is) and whether or not advice was
-- followed; the review's line still waits for sessions that made gold.
-- From the third session with a forecast, a third line sums the last ten:
-- «Le tue ultime 10 sessioni: previsto 41g, fatto 36g» (the gold in the
-- purse, never what single pieces of advice were worth on paper).
--
-- When: as the logout or the exit starts (the game's countdown), under the
-- game's countdown window, never over its buttons. An instant logout (in a
-- city or an inn) leaves no time to show it (a card on screen under
-- R.SEEN seconds counts as not shown): it waits for the next login,
-- «Oggi» / «Today» the same day, «Ieri» / «Yesterday» the next, by the
-- player's own calendar, and is dropped after that. A logout cancelled
-- takes the card away: the session goes on and is summed again.
--
-- Once per account, from the third such session, one quiet line under it:
-- «Ti è utile? Una recensione su CurseForge aiuta altri giocatori a
-- trovarlo.», with a button that shows the page's link to copy (the game
-- opens no link). Nothing is ever sent by itself.
--
-- A reload of the interface (the app's sync makes one) is no end: the
-- game says logout and login around it, and the session goes on.
--
-- Saved: the day's figures on the character (`recap` = { d (the day, by
-- the server's clock: ns.Play's), g, best, bg, pending, at (the last
-- logout's time, for «Oggi» / «Ieri» by the player's calendar), carry =
-- the session at the last logout, read back by a reload }), the sessions
-- that had a card and whether the line was shown on the account
-- (`recapCount`, `recapInvited`), the switch (`settings.recap = false`
-- off).

local _, ns = ...
local R = {}
ns.Recap = R

-- The least gold (copper) a session makes to count; the least play
-- (seconds) for a figure an hour; the sessions with a card before the
-- review's line; the seconds after login before a card left by an instant
-- logout shows.
R.MIN, R.MIN_PLAY, R.INVITE_AFTER, R.LOGIN_DELAY = 10000, 600, 3, 10
-- A card on screen this long (seconds) has been seen: one taken away
-- sooner by the logout itself (an instant one: the countdown is all the
-- time it had) counts as not shown, and spends neither a count nor the
-- review's line.
R.SEEN = 3
-- A login this soon after the logout, on a client that does not say
-- whether it was a reload, is taken for one (seconds).
R.RELOAD = 30
R.CURSEFORGE = "https://www.curseforge.com/wow/addons/azeroth-capital"

-- This session, in memory: the steps taken on the addon's advice, the best
-- of them (its words and its figure), whether its card was shown, the
-- gold it made before a reload of the interface (a reload goes on with the
-- same session: the game says logout and login around it), whether its
-- card was counted already (seen, then a logout cancelled), and the card
-- on screen now (`up`: when it showed, what it spent).
R.steps, R.best, R.bestGold, R.shown, R.carried = 0, nil, nil, false, 0
R.counted, R.up = nil, nil
-- The UTC day the session (or what followed a reload) began on and the
-- seconds played on it by then: an evening in New York crosses midnight
-- UTC, and its gold is the whole evening's.
R.from = nil

local function settings() return ns.db and ns.db.settings or {} end
function R.On() return settings().recap ~= false end

local function today() return math.floor(ns.Now() / 86400) end

-- The day of `t` by the player's own calendar (the computer's clock):
-- «20261220». nil where the client gives no date.
local function localDay(t)
	local fmt = date or (os and os.date)
	if not (fmt and tonumber(t)) then return nil end
	local ok, s = pcall(fmt, "%Y%m%d", t)
	return ok and s or nil
end

-- What a click only leads to (a farm spot, the auction house to read, a
-- goal to choose): the step itself is still to do. `R.did`: another was
-- done (Session.lua S.DidToday).
local WAYS = { farm = true, prices = true, goal = true, professions = true, nothing = true }
-- A step taken on the addon's advice (`o`: the opportunity or the one
-- action, with its words and its figure when it has them).
function R.Acted(o)
	R.steps = R.steps + 1
	if not (type(o) == "table" and WAYS[o.kind or ""]) then R.did = true end
	if ns.Learn then ns.Safe(ns.Learn.Acted, o) end
	if type(o) ~= "table" then return end
	local gold = tonumber(o.gold)
	local what = o.what or o.title
	if gold and gold > 0 and type(what) == "string" and what ~= "" and gold > (R.bestGold or 0) then
		R.best, R.bestGold = ns.Plain(what), gold
	end
end

-- What the character made since the last login or reload (copper), nil
-- before it started.
local function sinceLogin()
	local S = ns.Session
	if not (S and S.startMoney and GetMoney) then return nil end
	return GetMoney() - S.startMoney
end

-- What this session made so far (copper), nil before it started.
function R.SessionGold()
	local g = sinceLogin()
	if g == nil then return nil end
	return (tonumber(R.carried) or 0) + g
end

-- The session against the goal's plan (Goal.lua G.SessionSummary), nil
-- without a goal or for a session too short to check. `kept`: with the
-- odds kept, none worked out (the logout itself).
function R.Goal(kept)
	local G = ns.Goal
	if not (G and G.SessionSummary) then return nil end
	local ok, s = pcall(G.SessionSummary, kept)
	if not ok then
		ns.RecordError(s)
		return nil
	end
	return s
end

-- Whether this session made gold with the addon's advice followed.
function R.Earned()
	local gold = R.SessionGold()
	return R.steps > 0 and gold ~= nil and gold >= R.MIN
end

-- Whether this session gets a card: gold made with the addon's advice
-- followed, or a goal's checkpoint.
function R.Qualifies(kept)
	return R.On() and (R.Earned() or R.Goal(kept) ~= nil)
end

-- The character's day as saved, for `day` (a day of its own once another
-- one starts).
local function record(c, day)
	local r = type(c.recap) == "table" and c.recap or nil
	if not r or r.d ~= day then return { d = day, g = 0 } end
	return r
end

-- The seconds the character played on `day` (ns.Play), nil unknown.
local function played(c, day)
	local P = ns.Play
	local d = P and P.Day and P.Day(c, day)
	local s = d and tonumber(d.seconds)
	return (s and s > 0) and s or nil
end

-- The seconds of this session played on the days before `day`: the gold it
-- made then counts in the day's.
local function before(c, day)
	local P, from = ns.Play, R.from
	if not (P and P.Day and from and from.day < day) then return 0 end
	local total = -from.seconds
	for d = from.day, day - 1 do total = total + P.Day(c, d).seconds end
	return math.max(total, 0)
end

-- The card's figures: { when = "today" | "yesterday", gold, hour, best }.
-- `live`: the day so far with this session in it; else the day saved at
-- the last logout. nil when there is nothing to show.
function R.Summary(live)
	local c = ns.Char and ns.Char()
	if not c then return nil end
	local now = today()
	local sum
	if live then
		local r = record(c, now)
		local gold = (tonumber(r.g) or 0) + (sinceLogin() or 0)
		local best = r.best
		if R.best and (R.bestGold or 0) > (tonumber(r.bg) or 0) then best = R.best end
		sum = { when = "today", day = now, gold = gold, best = best, goal = R.Goal(), before = (tonumber(r.s) or 0) + before(c, now) }
	else
		local r = type(c.recap) == "table" and c.recap or nil
		if not (r and r.pending and tonumber(r.d)) then return nil end
		-- «Oggi» / «Ieri» by the player's calendar, from the logout's time
		-- (the day's key is the server's: it turns at another hour).
		local at, here = tonumber(r.at), localDay(ns.Now())
		local when
		if at and here and localDay(at) then
			when = (localDay(at) == here and "today") or (localDay(at) == localDay(ns.Now() - 86400) and "yesterday") or nil
		else
			when = (r.d == now and "today") or (r.d == now - 1 and "yesterday") or nil
		end
		if not when then return nil end
		sum = { when = when, day = r.d, gold = tonumber(r.g) or 0, best = r.best, goal = type(r.goal) == "table" and r.goal or nil, before = tonumber(r.s) or 0 }
	end
	-- (A day that made nothing has a card only for a goal's checkpoint.)
	if sum.gold <= 0 and not sum.goal then return nil end
	local seconds = (played(c, sum.day) or 0) + sum.before
	sum.before = nil
	if seconds > 0 and seconds >= R.MIN_PLAY then sum.hour = math.floor(sum.gold * 3600 / seconds) end
	return sum
end

-- The card's line: «Oggi: +12g 40s · 11g 20s all'ora · la mossa migliore:
-- Vendi 6× …»; what is not known left out.
function R.Text(sum)
	local X = ns.Theme and ns.Theme.X or {}
	local gain = sum.gold < 0 and (X.loss or "|cffe0604a") or (X.gain or "|cff3fbf7f")
	local gold = gain .. ns.Signed(sum.gold) .. "|r"
	local parts = { string.format(sum.when == "yesterday" and ns.T("Il tuo oro ieri: %s", "Your gold yesterday: %s") or ns.T("Il tuo oro oggi: %s", "Your gold today: %s"), gold) }
	if sum.hour and sum.hour > 0 then parts[#parts + 1] = string.format(ns.T("%s all'ora", "%s an hour"), ns.Coins(sum.hour)) end
	if sum.best and sum.best ~= "" then parts[#parts + 1] = string.format(ns.T("consiglio seguito: %s", "advice you followed: %s"), sum.best) end
	return table.concat(parts, "  ·  ")
end

-- The card's second line with a goal (Goal.lua G.SessionText): the
-- session planned and real, the goal's odds and likely day. nil without.
function R.GoalText(sum)
	local G = ns.Goal
	if not (sum and sum.goal and G and G.SessionText) then return nil end
	return G.SessionText(sum.goal)
end

-- What the plan said and what the purse did over the last sessions
-- (Goal.lua's checkpoints, those with a forecast): «Le tue ultime 10
-- sessioni: previsto 41g, fatto 36g». `live`: this session with them, as
-- it is now. nil without a goal or with fewer than R.SAID_FROM. Second
-- value: how many, planned, made.
R.SAID_FROM, R.SAID_LAST = 3, 10
function R.SaidText(live)
	local G = ns.Goal
	if not (G and G.Get and G.Get() and G.Checkpoints) then return nil end
	local list = {}
	for _, cp in ipairs(G.Checkpoints()) do list[#list + 1] = cp end
	local now = live and G.Checkpoint and G.Checkpoint() or nil
	if now and now.at then list[#list + 1] = now end
	local n, planned, made = 0, 0, 0
	for k = #list, 1, -1 do
		local said = tonumber(list[k].planned)
		if said and said > 0 and n < R.SAID_LAST then
			n, planned, made = n + 1, planned + said, made + (tonumber(list[k].gold) or 0)
		end
	end
	if n < R.SAID_FROM then return nil end
	return string.format(ns.T("Le tue ultime %d sessioni: previsto %s, fatto %s", "Your last %d sessions: planned %s, made %s"),
		n, ns.Coins(planned), made < 0 and ns.Signed(made) or ns.Coins(made)), { n = n, planned = planned, made = made }
end

-- Whether a card may show now: on, out of combat, outside instances.
function R.Allowed()
	if not R.On() or ns.InCombat() then return false end
	if IsInInstance then
		local inside = IsInInstance()
		if inside then return false end
	end
	return true
end

-- ------------------------------------------------------------- the card

local W, H, INNER = 460, 66, 432
-- What the goal's line adds to the card's height, and the one under it.
local GOAL_H, SAID_H = 30, 16

-- The game's popup windows shown now (StaticPopup1 to 4, stacked one under
-- the other: the logout's and the exit's countdown among them): the
-- lowest. nil when none is.
local function popup()
	local last
	for i = 1, 4 do
		local p = _G["StaticPopup" .. i]
		if type(p) == "table" and type(p.IsShown) == "function" and p:IsShown() then last = p end
	end
	return last
end

-- The layers of the screen, lowest first: the card sits one under the
-- popup's (never over its Cancel and Exit buttons, wherever it was
-- dragged), HIGH at most.
local STRATA = { "BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN", "FULLSCREEN_DIALOG", "TOOLTIP" }
local function strataUnder(p)
	local ok, mine = pcall(p.GetFrameStrata, p)
	for i, s in ipairs(STRATA) do
		if ok and s == mine then return STRATA[math.max(1, math.min(i - 1, 4))] end
	end
	return "HIGH"
end

-- Where the card goes when the player has not dragged it: under the
-- game's popups while one is shown (the countdown is, at a logout), else
-- clear of where they show.
local function defaultPlace(frame)
	local p = popup()
	if p then
		frame:SetPoint("TOP", p, "BOTTOM", 0, -12)
	else
		frame:SetPoint("TOP", UIParent, "TOP", 0, -260)
	end
end

-- The card placed as the screen is now, and in its layer.
function R.Place()
	local f = R.frame
	if not f then return end
	local p = popup()
	f:SetFrameStrata(p and type(p.GetFrameStrata) == "function" and strataUnder(p) or "HIGH")
	if ns.Windows then ns.Windows.Place("recap") end
end

local function build()
	local Th = ns.Theme
	local f = CreateFrame("Frame", "AzerothCapitalRecap", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(W, H)
	f:SetFrameStrata("HIGH")
	if Th then Th.Surface(f, "window") end
	if ns.Windows then
		ns.Windows.Attach(f, "recap", nil, defaultPlace)
		ns.Windows.Escape("AzerothCapitalRecap")
	end
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -10)
	f.title:SetText("AZEROTH CAPITAL")
	if Th then Th.Ink(f.title, "accent") end
	f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 2, 2)
	f.close:SetScript("OnClick", function() f:Hide() end)
	f.line = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.line:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -30)
	f.line:SetWidth(INNER)
	f.line:SetJustifyH("LEFT")
	if f.line.SetWordWrap then f.line:SetWordWrap(true) end
	if f.line.SetMaxLines then f.line:SetMaxLines(2) end
	-- With a goal: the session against the plan, the goal's odds.
	f.goal = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.goal:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -58)
	f.goal:SetWidth(INNER)
	f.goal:SetJustifyH("LEFT")
	if f.goal.SetWordWrap then f.goal:SetWordWrap(true) end
	if f.goal.SetMaxLines then f.goal:SetMaxLines(2) end
	f.goal:Hide()
	-- What was planned and made over the last sessions (R.SaidText).
	f.said = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.said:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -58 - GOAL_H)
	f.said:SetWidth(INNER)
	f.said:SetJustifyH("LEFT")
	f.said:Hide()
	-- Once per account: the review's line and its link to copy.
	f.ask = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.ask:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -68)
	f.ask:SetWidth(INNER - 150)
	f.ask:SetJustifyH("LEFT")
	if f.ask.SetWordWrap then f.ask:SetWordWrap(true) end
	f.link = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	if Th then Th.Button(f.link) end
	f.link:SetSize(140, 20)
	f.link:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -66)
	f.link:SetScript("OnClick", function() ns.Safe(R.CopyLink) end)
	f:Hide()
	R.frame = f
	return f
end

-- The CurseForge page in the copy box.
function R.CopyLink()
	if not (ns.Items and ns.Items.Copy) then return false end
	return ns.Items.Copy(R.CURSEFORGE, ns.T("Azeroth Capital su CurseForge: copia il link", "Azeroth Capital on CurseForge: copy the link"))
end

-- Shows the card for `sum` (R.Summary), with the review's line when its
-- time has come. `own`: this session's card (once seen, not counted
-- twice). Returns true when it showed.
function R.Show(sum, own)
	if not (sum and R.Allowed()) then return false end
	local f = R.frame or build()
	f.line:SetText(R.Text(sum))
	local goal = R.GoalText(sum)
	local more = goal and GOAL_H or 0
	if goal then
		f.goal:SetText(goal)
		f.goal:Show()
	else
		f.goal:Hide()
	end
	local said = goal and R.SaidText(own) or nil
	if said then
		more = more + SAID_H
		f.said:SetText(said)
		f.said:Show()
	else
		f.said:Hide()
	end
	local db = ns.db
	-- A session that made gold counts toward the review's line; a goal's
	-- checkpoint that made none does not, and never carries it.
	local counted = sum.gold > 0 and not (own and R.counted)
	if counted then db.recapCount = (tonumber(db.recapCount) or 0) + 1 end
	local invite = sum.gold > 0 and not db.recapInvited and (tonumber(db.recapCount) or 0) >= R.INVITE_AFTER
	if invite then
		db.recapInvited = true
		f.ask:SetText(ns.T("Ti è utile? Una recensione su CurseForge aiuta altri giocatori a trovarlo.", "Useful? A review on CurseForge helps other players find it."))
		f.link:SetText(ns.T("Link di CurseForge", "CurseForge link"))
		f.ask:ClearAllPoints()
		f.ask:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -68 - more)
		f.link:ClearAllPoints()
		f.link:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -66 - more)
		f.ask:Show()
		f.link:Show()
		f:SetHeight(H + 34 + more)
	else
		f.ask:Hide()
		f.link:Hide()
		f:SetHeight(H + more)
	end
	f.invite = invite
	R.up = { at = ns.Clock(), counted = counted, invite = invite, own = own or nil }
	R.Place()
	f:Show()
	-- (The game's countdown may come a moment after: under it then.)
	if C_Timer and C_Timer.After then C_Timer.After(0, function() if f:IsShown() then ns.Safe(R.Place) end end) end
	return true
end

-- The card on screen taken away by the logout itself or a cancelled one:
-- shown under R.SEEN seconds and still there, it was not seen (an instant
-- logout's), so what it spent is given back. True when it counts as seen.
local function takenAway()
	local up, f = R.up, R.frame
	R.up = nil
	if not up then return true end
	if not (f and f:IsShown()) or ns.Clock() - (tonumber(up.at) or 0) >= R.SEEN then return true end
	local db = ns.db
	if up.counted then db.recapCount = math.max(0, (tonumber(db.recapCount) or 1) - 1) end
	if up.invite then db.recapInvited = nil end
	return false
end

-- The logout or the exit started (the game's countdown): this session's
-- card, the day so far, once.
function R.OnEnd()
	if R.shown or not R.Qualifies() then return false end
	if R.Show(R.Summary(true), true) then
		R.shown = true
		return true
	end
	return false
end

-- The logout or the exit cancelled (LOGOUT_CANCEL: the countdown's
-- Cancel, a move, Escape): the card goes, and the session goes on, to be
-- summed again at its end. A card seen is not counted again then.
function R.Cancelled()
	local seen = true
	if R.shown then
		seen = takenAway()
		R.shown = false
		if seen then R.counted = true end
	end
	if R.frame and R.frame:IsShown() then R.frame:Hide() end
	return seen
end

-- The logout (or a reload: the game says the same): what was made since
-- the login folded into the character's day; a session that counts and
-- had no card leaves it for the next login. What the session was is kept
-- (`carry`) for a reload, which goes on with it (R.Entered).
function R.Fold()
	local c = ns.Char and ns.Char()
	if not c then return end
	local day = today()
	local gold = sinceLogin() or 0
	local saved = type(c.recap) == "table" and c.recap.d == day
	-- The goal's checkpoint as it is at the logout, for a card shown at
	-- the next login.
	local goal = R.On() and R.Goal(true) or nil
	-- A session that changed nothing keeps nothing (a goal's checkpoint,
	-- whatever its gold, is something).
	if gold == 0 and R.steps == 0 and not saved and not goal then return end
	-- The card of an instant logout, on screen for a moment: not seen.
	if R.shown and R.up and R.up.own and not takenAway() then R.shown = false end
	local r = record(c, day)
	local was = r.pending
	r.at = ns.Now()
	r.g = (tonumber(r.g) or 0) + gold
	local early = before(c, day)
	if early > 0 then r.s = (tonumber(r.s) or 0) + early end
	if R.best and (R.bestGold or 0) > (tonumber(r.bg) or 0) then r.best, r.bg = R.best, R.bestGold end
	r.goal = goal
	-- (a card still waiting from earlier the same day keeps waiting)
	r.pending = (((R.Qualifies(true) and not R.shown) or was) and (r.g > 0 or r.goal ~= nil)) or nil
	r.carry = { at = ns.Now(), n = R.steps, did = R.did or nil, shown = R.shown or nil, g = R.SessionGold(), best = R.best, bg = R.bestGold, wait = was or nil, counted = R.counted or nil }
	c.recap = r
end

-- The world entered after a login: a reload of the interface goes on with
-- the session it ended (nothing shown); a login shows the card an instant
-- logout left, a moment later. `initial`, `reload`: the game's words, when
-- it gives them; else a login within R.RELOAD seconds of the logout is
-- taken for a reload.
function R.Entered(initial, reload)
	local c = ns.Char and ns.Char()
	local r = c and type(c.recap) == "table" and c.recap or nil
	local carry = r and type(r.carry) == "table" and r.carry or nil
	if r then r.carry = nil end
	local again = reload == true
		or (reload == nil and initial == nil and carry ~= nil and ns.Now() - (tonumber(carry.at) or 0) < R.RELOAD)
	if again then
		if carry then
			R.steps, R.shown, R.carried = tonumber(carry.n) or 0, carry.shown == true, tonumber(carry.g) or 0
			R.best, R.bestGold, R.counted, R.did = carry.best, tonumber(carry.bg), carry.counted == true or nil, carry.did == true or nil
			r.pending = carry.wait or nil
		end
		return "reload"
	end
	local later = function() ns.Safe(R.Pending) end
	if C_Timer and C_Timer.After then C_Timer.After(R.LOGIN_DELAY, later) else later() end
	return "login"
end

-- The card an instant logout left, at the next login, out of combat and
-- instances (tried again as they end). Once.
function R.Pending()
	local c = ns.Char and ns.Char()
	local r = c and type(c.recap) == "table" and c.recap or nil
	if not (r and r.pending) then return false end
	local sum = R.Summary(false)
	-- Turned off, or too old: dropped.
	if not (sum and R.On()) then
		r.pending = nil
		return false
	end
	if R.Show(sum) then
		r.pending = nil
		return true
	end
	return false
end

ns.On("PLAYER_LOGIN", function()
	R.steps, R.best, R.bestGold, R.shown, R.carried = 0, nil, nil, false, 0
	R.counted, R.up, R.did = nil, nil, nil
	R.entered = false
	local d = ns.Play and ns.Play.Day and ns.Play.Day(nil, today())
	R.from = { day = today(), seconds = d and tonumber(d.seconds) or 0 }
end)
-- The first time after the login only (it comes again at every loading
-- screen).
ns.On("PLAYER_ENTERING_WORLD", function(_, initial, reload)
	if R.entered then return end
	R.entered = true
	ns.Safe(R.Entered, initial, reload)
end)
ns.On("PLAYER_CAMPING", function() ns.Safe(R.OnEnd) end)
ns.On("PLAYER_QUITING", function() ns.Safe(R.OnEnd) end)
ns.On("LOGOUT_CANCEL", function() ns.Safe(R.Cancelled) end)
ns.On("PLAYER_LOGOUT", function() ns.Safe(R.Fold) end)
-- A card waiting: out of a fight, out of an instance.
ns.On("PLAYER_REGEN_ENABLED", function() ns.Safe(R.Pending) end)
ns.On("ZONE_CHANGED_NEW_AREA", function() ns.Safe(R.Pending) end)
-- Never over a fight.
ns.On("PLAYER_REGEN_DISABLED", function()
	if R.frame and R.frame:IsShown() then R.frame:Hide() end
end)
