-- «Non adesso» / "Not now": the one action (Home.lua H.Hero) put off with a
-- right click on it, on the step bar or on Today's card. The next best step
-- takes its place wherever it is said, until logout or a /reload. In memory
-- only: nothing is forgotten for good. Never offered for the gold waiting at
-- the mailbox, the app's new data, the farming under way or the first steps.
--
--   L.KeysOf(hero)   what would be put off with it, nil when it cannot be
--   L.Put(hero)      put off
--   L.Is(key)        whether an opportunity or an activity is
--   L.Step(step)     whether all of a goal's step is
--   L.Task(task)     whether a guide's task is
--   L.Rest()         what the guide says when nothing else is left

local _, ns = ...

local L = {}
ns.NotNow = L
local function T(it, en) return ns.T(it, en) end

L.off = {}

-- One name for the same thing to do, whoever says it: a recipe of the
-- addon's own list or of the app's plan, the posts of the bags.
local function same(key)
	key = tostring(key or "")
	if key == "sell:bags" then return "sell" end
	return (key:gsub("^recipe:", "craft:"))
end

function L.Is(key)
	if not key or next(L.off) == nil then return false end
	key = same(key)
	-- (The trip to buy bargains put off: each of them.)
	return (L.off[key] or L.off.buy and (key:find("^deal:") or key:find("^carry:"))) and true or false
end

function L.Step(step)
	local keys = type(step) == "table" and type(step.keys) == "table" and step.keys or {}
	if #keys == 0 then return false end
	for _, k in ipairs(keys) do if not L.Is(k) then return false end end
	return true
end

-- A task's key (Session.lua S.Tasks): nil for one never put off.
local TASKS = { debuy = "buy", merchant = "merchant", bank = "bank", disenchant = "disenchant", undercut = "undercut", sell = "sell", sets = "sets",
	path = "path", rank = "path", learn = "path", capital = "path", prices = "prices", professions = "professions", junk = "junk" }
local PLAN = { craft = "craft", cooldown = "craft", flip = "deal", disenchant = "deal", carry = "carry", resale = "resale" }
local function taskKey(t)
	if type(t) ~= "table" then return nil end
	if t.later then return same(t.later) end
	if t.key == "buy" then return t.what == "materials" and "materials" or "buy" end
	if t.key == "craft" then return t.spell and "craft:" .. t.spell or nil end
	if t.key == "resale" then return t.item and "resale:" .. t.item or nil end
	if t.key == "plan" then
		if t.kind == "sell" then return "sell" end
		local kind = PLAN[t.kind or ""]
		local id = kind == "craft" and t.spell or t.item
		return kind and id and kind .. ":" .. id or nil
	end
	return TASKS[t.key or ""]
end

function L.Task(t)
	if next(L.off) == nil then return false end
	return L.Is(taskKey(t))
end

function L.KeysOf(hero)
	if type(hero) ~= "table" or hero.first or hero.source == "farming" or hero.source == "done" then return nil end
	if hero.later then return { same(hero.later) } end
	if hero.source == "goal" then
		local keys = {}
		for _, k in ipairs(hero.step and hero.step.keys or {}) do keys[#keys + 1] = same(k) end
		return #keys > 0 and keys or nil
	end
	if hero.source == "opportunity" then return hero.o and hero.o.key and { same(hero.o.key) } or nil end
	-- (The farm the player set off to, not begun yet: it is let go too.)
	if hero.source == "trip" then return hero.farm and { "farm:" .. hero.farm } or nil end
	if hero.source ~= "guide" then return nil end
	local key = taskKey(hero.next and hero.next.task)
	return key and { key } or nil
end

function L.Count()
	local n = 0
	for _ in pairs(L.off) do n = n + 1 end
	return n
end

-- Whether a right click on the one action has something to say.
function L.Offers(hero) return L.KeysOf(hero) ~= nil or L.Count() > 0 end

local function redraw()
	ns.Touch()
	for _, w in ipairs({ ns.Terminal or false, ns.Hud or false }) do
		if w and w.Refresh then ns.Safe(w.Refresh) end
	end
end

function L.Put(hero)
	local keys = L.KeysOf(hero)
	if not keys then return false end
	for _, k in ipairs(keys) do L.off[k] = true end
	if ns.Meter then ns.Meter.Went() end
	redraw()
	return true
end

function L.Clear()
	if next(L.off) == nil then return false end
	L.off = {}
	redraw()
	return true
end

function L.Rest()
	if next(L.off) == nil then return nil end
	return { key = "later", title = T("Il resto l'hai rimandato", "You put the rest off"), detail = T("torna quando vuoi tu, o al prossimo accesso", "it comes back when you say so, or at the next login"),
		button = { kind = "action", label = T("Riproponi", "Show it again"), run = L.Clear } }
end

-- The line under the one action's tooltip, nil when it cannot be put off.
function L.Hint(hero)
	return L.KeysOf(hero) and T("Clic destro, «Non adesso»: passo al prossimo.", "Right-click, \"Not now\": on to the next step.") or nil
end
