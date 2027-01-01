-- Azeroth Capital — the last steps, kept for when something goes wrong.
--
-- An error's line says where it broke, never what led there. The addon
-- remembers its last steps and the game's: a window opened or closed, a
-- fight, a page of the terminal, a command typed, a recipe picked, a price
-- written, an errand started. The newest of them are kept with each error
-- (ns.RecordError) and each action the game refused (ns.Blocked), so that
-- the full check (/ac check, Checkup.lua) and the app's diagnostics can
-- say what came before.
--
-- Only words written here go in, with numbers of items and recipes: no
-- name of a character, no text of a player, no amount of gold. A /reload
-- forgets the steps; the ones kept with an error stay with it.
--
-- Also here:
--   * the errors nobody caught: what breaks inside the game's own windows,
--     or in a click the addon did not guard, goes to the game's list of
--     errors alone; those that name this addon are recorded with the rest
--     (the others are counted);
--   * which of the game's windows were opened with this version: the
--     check says which were never seen at work.

local _, ns = ...
local L = { MOST = 80, LAST = 14 }
ns.Trail = L

local texts, times, counts, at = {}, {}, {}, 0

-- A step, in words made here. The same one again counts on its line.
function L.Add(text)
	local now = ns.Clock()
	if at > 0 and texts[at] == text then
		counts[at], times[at] = counts[at] + 1, now
		return
	end
	at = at % L.MOST + 1
	texts[at], times[at], counts[at] = text, now, 1
end

-- The newest `n` steps, the oldest of them first, each with the seconds
-- before now: «-12.4s auction house opens».
function L.Last(n)
	local out, now = {}, ns.Clock()
	if at == 0 then return out end
	for back = math.min(n or L.LAST, L.MOST) - 1, 0, -1 do
		local k = (at - 1 - back) % L.MOST + 1
		if texts[k] then
			out[#out + 1] = string.format("-%.1fs %s%s", math.max(0, now - times[k]), texts[k], counts[k] > 1 and (" x" .. counts[k]) or "")
		end
	end
	return out
end

function L.Forget() texts, times, counts, at = {}, {}, {}, 0 end

-- -------------------------------------------------------- the game's steps

-- The game's windows the addon works in, in the check's order: their name,
-- the events that open and close them, the frames they are made of (looked
-- at after a visit: Traces.lua).
L.STATIONS = {
	{ key = "auction", name = "auction house", opens = "AUCTION_HOUSE_SHOW", closes = "AUCTION_HOUSE_CLOSED", frames = { "AuctionHouseFrame", } },
	{ key = "profession", name = "profession window", opens = "TRADE_SKILL_SHOW", closes = "TRADE_SKILL_CLOSE", frames = { "ProfessionsFrame", } },
	{ key = "bank", name = "bank", opens = "BANKFRAME_OPENED", closes = "BANKFRAME_CLOSED", frames = { "BankFrame", "BankPanel", } },
	{ key = "merchant", name = "merchant", opens = "MERCHANT_SHOW", closes = "MERCHANT_CLOSED", frames = { "MerchantFrame", } },
	{ key = "mail", name = "mailbox", opens = "MAIL_SHOW", closes = "MAIL_CLOSED", frames = { "MailFrame", "InboxFrame", "SendMailFrame", "OpenMailFrame", } },
	{ key = "trainer", name = "trainer", opens = "TRAINER_SHOW", closes = "TRAINER_CLOSED", frames = { "ClassTrainerFrame", } },
	{ key = "trade", name = "trade", opens = "TRADE_SHOW", closes = "TRADE_CLOSED", frames = { "TradeFrame", } },
}

-- How many times each was opened with this version of the addon.
function L.Visits()
	local db = ns.db
	if not db then return {} end
	if type(db.visits) ~= "table" or db.visits.v ~= ns.version then db.visits = { v = ns.version } end
	return db.visits
end

-- Whether a station is open now, and how it is told after it closes.
L.open = {}
for _, s in ipairs(L.STATIONS) do
	ns.On(s.opens, function()
		-- (Some say twice that they open.)
		if not L.open[s.key] then
			local v = L.Visits()
			v[s.key] = (tonumber(v[s.key]) or 0) + 1
		end
		L.open[s.key] = true
		L.Add(s.name .. " opens")
	end)
	ns.On(s.closes, function()
		if not L.open[s.key] then return end
		L.open[s.key] = nil
		L.Add(s.name .. " closes")
		if ns.Traces then ns.Traces.Left(s) end
	end)
end

for event, text in pairs({
	PLAYER_REGEN_DISABLED = "a fight begins", PLAYER_REGEN_ENABLED = "the fight ends",
	PLAYER_ENTERING_WORLD = "in the world",
}) do
	ns.On(event, function() L.Add(text) end)
end

-- ------------------------------------------------- errors nobody caught

-- Another addon's errors seen this session, and whether this client says
-- of any.
L.others, L.hears = 0, false

-- Only what names this addon: in the message, or in the calls that led to
-- it (the game's own code, run from here).
function L.Uncaught(message, stack)
	if ns.Secret(message) or ns.Secret(stack) then return false end
	message, stack = tostring(message or ""), tostring(stack or "")
	local mine = message:find("AzerothCapital", 1, true) ~= nil
	local file, line
	if not mine then file, line = stack:match("AzerothCapital[\\/]([%w_]+%.lua)[^%d\n]*(%d+)") end
	if not mine and not file then
		L.others = L.others + 1
		return false
	end
	ns.RecordError("uncaught: " .. message .. (file and (" (from " .. file .. ":" .. line .. ")") or ""))
	return true
end

ns.On("PLAYER_LOGIN", function()
	local F = ScriptErrorsFrame
	if L.hears or type(hooksecurefunc) ~= "function" then return end
	-- (An addon that gathers the errors takes the game's place: it is asked.)
	if type(BugGrabber) == "table" and type(BugGrabber.RegisterCallback) == "function" then
		L.hears = pcall(BugGrabber.RegisterCallback, L, "BugGrabber_BugGrabbed", function(_, e)
			if type(e) == "table" then ns.Safe(L.Uncaught, e.message, e.stack) end
		end)
	elseif type(F) == "table" and type(F.DisplayMessageInternal) == "function" then
		hooksecurefunc(F, "DisplayMessageInternal", function(_, message, _, stack) ns.Safe(L.Uncaught, message, stack) end)
		L.hears = true
	end
end)
