-- Azeroth Capital — the profession window, inside the game's own window
-- (Blizzard_Professions, read from the client's own UI source):
--
--   List     each row of the game's recipe list gets a short label on its
--            right: the profit of one craft (green when it pays, grey
--            otherwise, «(mercante)» when a merchant pays more, nothing
--            when a price is unknown), «piano ×5» on the plan's recipes,
--            «per salire · 1s 16c a punto» on the path's next one («per
--            salire · impara» while it is still to learn), «Tool · made
--            once» on a tool's recipe, the tool a recipe lacks.
--   Quantity picking a planned recipe writes the plan's quantity (as many
--            as the bags allow) in the game's own quantity box; the path's
--            next recipe gets the crafts its stretch takes. The game's
--            Create button crafts.
--   Details  the recipe's pane gets its lines: «Piano: 5 · rende circa
--            60s», one craft's three facts («Costo 3s 21c · ricavo 2s 5c
--            (mercante) · -1s 16c a creazione»), and on the path's recipe
--            its next step alone, «Prossimo: 10 × Greater Magic Wand, da
--            90 a 100 · circa 1s 16c a punto, 11s 60c in tutto», and what
--            the gold cannot pay; with Shift, the other recipes the path
--            weighed for the stretch, the rest of the rank against the
--            gold («Da 90 a 150 servono circa 1g 61s; hai 1s 71c.») and
--            the rest of the path («Fino a 300: 214 creazioni · circa 5g
--            21s.»): one horizon at a time. When the path's next recipe is
--            still to learn: «Per salire: prima impara … dall'istruttore
--            (…), poi 10 creazioni fino a 100.», on whatever recipe is
--            picked.
--
-- Nothing here crafts: the count is written, the click is yours.

local _, ns = ...
local N = ns.Native
local K = {}
ns.NativeCraft = K

local function T(it, en) return ns.T(it, en) end
-- What the addon adds to a game frame is kept beside it, never in it.
local labels = setmetatable({}, { __mode = "k" })
local lines = setmetatable({}, { __mode = "k" })
local GOLD = "|cffd9b866"
local GREEN = "|cff66db80"
local GREY = "|cff9e9e9e"
local ORANGE = "|cffff9933"

local WAIT = { "si aggancia quando apri una professione", "attaches when a profession window opens" }
N.Define("craft:list", { "Professione: profitto nell'elenco delle ricette", "Profession: profit in the recipe list" }, WAIT)
N.Define("craft:quantity", { "Professione: quantità del piano nel riquadro", "Profession: the plan's quantity in the box" }, WAIT)
N.Define("craft:details", { "Professione: una riga nei dettagli", "Profession: one line in the details" }, WAIT)
N.Define("trainer:list", { "Istruttore: costo e profitto di ogni ricetta", "Trainer: cost and profit of each recipe" }, { "si aggancia quando apri un istruttore", "attaches when a trainer opens" })
N.Define("trainer:tooltip", { "Istruttore: materiali e resa nel tooltip", "Trainer: materials and return in the tooltip" }, { "si aggancia al login", "attaches at login" })

local function page()
	local f = ProfessionsFrame
	local p = type(f) == "table" and f.CraftingPage
	return type(p) == "table" and p or nil
end

local function notLoaded()
	if type(ProfessionsFrame) ~= "table" then
		return T("la finestra delle professioni non è ancora caricata (il gioco la carica alla prima apertura)", "the profession window is not loaded yet (the game loads it when first opened)")
	end
	return nil
end

local function openProfession()
	local T2 = C_TradeSkillUI
	local info = T2 and T2.GetBaseProfessionInfo and T2.GetBaseProfessionInfo()
	if type(info) ~= "table" then return nil end
	return info.professionName, tonumber(info.skillLevel), tonumber(info.maxSkillLevel)
end

-- --------------------------------------------------------------- the facts

-- The path's current step at the open profession window (Crafting.lua's
-- PathStep: a recipe, known or still to learn, a tool, or a rank), or nil.
local function pathStep()
	local C = ns.CraftQueue
	local name, skill, max = openProfession()
	return name and skill and C and C.PathStep and C.PathStep(name, skill, max or 0) or nil
end

-- What the plan and the path say about a recipe: { plan = crafts left,
-- profit = what they earn (copper), outlet/by = where the plan's batch
-- goes when it is not the auction house and who disenchants it, path =
-- crafts its stretch takes, to = the skill it reaches, step = the path's
-- step (PathStep), learn = the path's step when this recipe is the next
-- one and still to learn }.
function K.Info(spell)
	local out = {}
	if not spell then return out end
	local C = ns.CraftQueue
	for _, line in ipairs(ns.AppData() and ns.Lists().crafts or {}) do
		if line.spell == spell then
			local n = tonumber(line.n) or 0
			local left = n - (C and C.Done and C.Done(spell) or 0)
			if left > 0 then
				out.plan = left
				out.profit = (tonumber(line.profit) and n > 0) and math.floor(line.profit * left / n + 0.5) or nil
				out.outlet, out.by = line.outlet, line.by
			end
		end
	end
	local step = pathStep()
	if step and step.spell == spell and step.known and not step.rank then
		out.path = step.crafts or step.n
		out.to = step.row and step.row.to
		out.step = step
	elseif step and step.spell == spell and not step.known and step.learn then
		out.learn = step
	end
	return out
end

-- Prices are worked out once a few seconds for the whole list (its rows
-- share their reagents).
local memo, memoAt = nil, 0
local function prices()
	if not memo or ns.Now() - memoAt > 5 then memo, memoAt = {}, ns.Now() end
	return memo
end
local function value(spell)
	local C = ns.CraftQueue
	if not (C and C.Value) then return nil end
	local ok, v = pcall(C.Value, spell, prices())
	return ok and v or nil
end
function K.Forget() memo = nil end

-- The product of a recipe when it is a profession tool (made once, kept).
local function toolOf(spell)
	local C = ns.CraftQueue
	local rec = C and C.Record and C.Record(spell)
	local out = type(rec) == "table" and tonumber(rec.out)
	return (out and C.IsTool(out)) and out or nil
end

-- What the path's stretch costs from here (Leveling.lua's RowCost).
function K.PathCost(step)
	local L = ns.Leveling
	if not (L and step and step.row and step.row.kind == "c") then return nil end
	local ok, c = pcall(L.RowCost, step.row, prices())
	return ok and c or nil
end

-- One craft's profit with where it sells: «+12s» green, «-1s 16c» grey,
-- «(mercante)» when a merchant pays more than the auction house nets,
-- «(disincanto ~1g 2s)» when disenchanting it gives more than selling it.
function K.ProfitText(v)
	if not (v and v.profit) then return nil end
	local text = (v.profit > 0 and GREEN or GREY) .. ns.Signed(v.profit) .. "|r"
	if v.outlet == "merchant" then text = text .. GREY .. T(" (mercante)", " (merchant)") .. "|r" end
	if v.outlet == "disenchant" and v.disenchant then text = text .. GREY .. string.format(T(" (disincanto ~%s)", " (disenchant ~%s)"), ns.Coins(v.disenchant)) .. "|r" end
	return text
end

-- A row's label: the plan's gold mark, or «per salire · 1s 16c a punto»
-- (the net cost of a skill point on the path's next recipe, never a bare
-- negative number), or the profit of one craft with where it sells; a
-- tool's recipe says it is made once; a recipe that asks for a tool the
-- character lacks says which. nil when there is nothing to say.
function K.Label(spell)
	local C = ns.CraftQueue
	local v = value(spell)
	local info = K.Info(spell)
	local parts = {}
	if toolOf(spell) then
		-- Short: the rods' names differ only at their end, which must show.
		parts[#parts + 1] = GOLD .. T("Strumento", "Tool") .. "|r"
	elseif info.plan and info.outlet == "disenchant" then
		-- The plan disenchants the batch (maybe by another character, whose
		-- Enchanting the game's own value here does not see): the plan's
		-- profit of one craft.
		parts[#parts + 1] = GOLD .. string.format(T("piano ×%d", "plan ×%d"), info.plan) .. "|r" .. GREY .. T(" da disincantare", " to disenchant") .. "|r"
		local one = info.profit and math.floor(info.profit / info.plan + 0.5)
		if one then parts[#parts + 1] = (one > 0 and GREEN or GREY) .. ns.Signed(one) .. "|r" end
	elseif info.plan then
		parts[#parts + 1] = GOLD .. string.format(T("piano ×%d", "plan ×%d"), info.plan) .. "|r"
		parts[#parts + 1] = K.ProfitText(v)
	elseif info.learn then
		-- The path's next recipe, still to learn: the pane says how.
		parts[#parts + 1] = GOLD .. T("per salire · impara", "to level · learn") .. "|r"
	elseif info.path then
		local c = K.PathCost(info.step)
		if c and c.point > 0 then
			parts[#parts + 1] = GOLD .. string.format(T("per salire · %s a punto", "to level · %s a point"), ns.Coins(c.point)) .. "|r"
		else
			parts[#parts + 1] = GOLD .. T("per salire", "to level") .. "|r"
			if c and v and v.profit and v.profit > 0 then parts[#parts + 1] = K.ProfitText(v) end
		end
	else
		parts[#parts + 1] = K.ProfitText(v)
	end
	local missing = C and C.MissingTool and C.MissingTool(spell)
	if missing then parts[#parts + 1] = ORANGE .. string.format(T("serve %s", "needs %s"), C.ToolName(missing)) .. "|r" end
	if #parts == 0 then return nil end
	return table.concat(parts, " ")
end

-- What was added to a frame (for the tests).
function K.Added(frame)
	return { label = labels[frame], line = lines[frame] }
end

-- How many to write for a recipe: the plan's crafts left, else the path's
-- stretch; nil for any other recipe.
function K.Want(spell)
	local info = K.Info(spell)
	return info.plan or info.path
end

-- «Costo 3s 21c · ricavo 2s 5c (mercante) · -1s 16c a creazione»: one
-- craft's three facts, which add up.
function K.Facts(v)
	if not v then return nil end
	if not v.cost then
		return #v.missing > 0 and string.format(T("Manca il prezzo di: %s", "No price for: %s"), table.concat(v.missing, ", ")) or nil
	end
	local text = string.format(T("Costo %s", "Cost %s"), ns.Coins(v.cost))
	if v.revenue then
		text = text .. " · " .. string.format(T("ricavo %s", "fetches %s"), ns.Coins(v.revenue)) .. (v.outlet == "merchant" and T(" (mercante)", " (merchant)") or (v.outlet == "disenchant" and T(" (da disincantare)", " (to disenchant)") or ""))
	else
		text = text .. " · " .. T("ricavo sconosciuto", "sale price unknown")
	end
	if v.profit then text = text .. " · " .. string.format(T("%s a creazione", "%s a craft"), ns.Signed(v.profit)) end
	return text
end

-- A tool's recipe: what it is for and what it costs once, or that the
-- character holds it already.
function K.ToolText(item, v)
	local C = ns.CraftQueue
	local uses = C.ToolUses(item)
	local serves = T("non si consuma", "it is never used up")
	if #uses == 1 then
		serves = string.format(T("serve per %s", "serves %s"), uses[1])
	elseif #uses > 1 then
		serves = string.format(T("serve per %d ricette (%s)", "serves %d recipes (%s)"), #uses, table.concat(uses, ", ", 1, math.min(3, #uses)) .. (#uses > 3 and "…" or ""))
	end
	if C.HasTool(item) then
		return string.format(T("Ce l'hai già: resta nelle borse, %s.", "You have it already: it stays in your bags, %s."), serves)
	end
	return string.format(T("Strumento: resta nelle borse, %s.", "Tool: it stays in your bags, %s."), serves)
		.. ((v and v.cost) and (" " .. string.format(T("Costo %s", "Cost %s"), ns.Coins(v.cost))) or "")
end

-- The recipe's pane: the plan's line, one craft's three facts (or the
-- tool's), a tool the recipe asks for and the character lacks, and on the
-- path's recipe the stretch with the cost of a point and in all, the rest
-- of the rank against the gold, and what the gold cannot pay.
function K.DetailText(spell)
	local C = ns.CraftQueue
	local info = K.Info(spell)
	local v = value(spell)
	local out = {}
	if info.plan then
		local outlet = C and C.OutletText and C.OutletText(info) or ""
		out[#out + 1] = info.profit and string.format(T("Piano: %d%s · rende circa %s", "Plan: %d%s · earns about %s"), info.plan, outlet, ns.Coins(info.profit))
			or string.format(T("Piano: %d%s", "Plan: %d%s"), info.plan, outlet)
	end
	local tool = toolOf(spell)
	if tool then
		out[#out + 1] = K.ToolText(tool, v)
	else
		out[#out + 1] = K.Facts(v)
	end
	local missing = C and C.MissingTool and C.MissingTool(spell)
	if missing then out[#out + 1] = string.format(T("Serve %s: non ce l'hai.", "Needs %s: you do not have it."), C.ToolName(missing)) end
	local L = ns.Leveling
	local step = info.step
	-- The path's next recipe is still to learn: said on whatever recipe is
	-- picked, since nothing of the path can be crafted before.
	local cur = not step and pathStep() or nil
	local first = cur and not cur.known and cur.learn and L and L.LearnFirst and L.LearnFirst(cur.row, cur.slug)
	if first then out[#out + 1] = first end
	local shift = IsShiftKeyDown and IsShiftKeyDown() and true or false
	if step then
		if step.tool then
			out[#out + 1] = string.format(T("Per salire: prima %s, una volta sola.", "To level: first %s, once."), step.name)
		else
			-- The next step alone, with its own cost: «Prossimo: 42 × Pozione
			-- di Mana Minore, da 62 a 90 · si ripaga».
			local c = K.PathCost(step)
			local head = L and L.NextText and step.row and step.row.kind and L.NextText(step.row)
				or (info.to and string.format(T("Prossimo: %d × %s, fino a %d", "Next: %d × %s, up to %d"), info.path, tostring(step.name), info.to))
				or string.format(T("Prossimo: %d × %s", "Next: %d × %s"), info.path, tostring(step.name))
			if c and c.point > 0 then
				head = head .. " · " .. string.format(T("circa %s a punto, %s in tutto", "about %s a point, %s in all"), ns.Coins(c.point), ns.Coins(c.total))
			elseif c then
				head = head .. " · " .. T("si ripaga", "it pays for itself")
			end
			out[#out + 1] = head
			-- With Shift: what else the path weighed for the stretch.
			local alt = shift and L and L.AltLines and step.row and L.AltLines(step.row.step)
			for _, line in ipairs(alt or {}) do out[#out + 1] = GREY .. line .. "|r" end
		end
	end
	local at = step or (first and cur) or nil
	if at then
		-- What the gold cannot pay of the next step: it decides what can be
		-- bought now, so it stays.
		local cap = step and L and L.Capital(step.row, step.path, prices())
		if cap and cap.text then out[#out + 1] = cap.text .. "." end
		-- The longer horizons (the rest of the rank against the gold, the
		-- rest of the path to 300) with Shift: one horizon at a time.
		if shift and L and L.HorizonLines and at.rows then
			for _, line in ipairs(L.HorizonLines(at.rows, at.skill, prices())) do out[#out + 1] = GREY .. line .. "|r" end
		end
	end
	if #out == 0 then return nil end
	return table.concat(out, "\n")
end

-- --------------------------------------------------------- the game's list

local function rowSpell(frame, elementData)
	local node = elementData
	if node == nil and type(frame.GetElementData) == "function" then
		local ok, v = pcall(frame.GetElementData, frame)
		node = ok and v or nil
	end
	local data = type(node) == "table" and type(node.GetData) == "function" and node:GetData() or node
	local info = type(data) == "table" and data.recipeInfo
	return type(info) == "table" and info.recipeID or nil
end

function K.PaintRow(frame, elementData)
	if type(frame) ~= "table" then return nil end
	local spell = rowSpell(frame, elementData)
	local text = spell and K.Label(spell)
	local label = labels[frame]
	if text and not label then
		label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		label:SetPoint("RIGHT", frame, "RIGHT", -4, 0)
		label:SetJustifyH("RIGHT")
		labels[frame] = label
	end
	if not label then return nil end
	if not text then label:Hide() return nil end
	label:SetText(text)
	label:Show()
	-- Right of the row, left of the game's lock when it shows one.
	local lock = frame.LockedIcon
	local locked = type(lock) == "table" and type(lock.IsShown) == "function" and lock:IsShown()
	label:ClearAllPoints()
	if locked then label:SetPoint("RIGHT", lock, "LEFT", -2, 0) else label:SetPoint("RIGHT", frame, "RIGHT", -4, 0) end
	-- The recipe's name is cut short so that it, the game's count after it
	-- ("[16]") and the label all fit: the game sizes the name for its own
	-- elements only.
	local name = frame.Label
	local w = tonumber(label.GetStringWidth and label:GetStringWidth())
	local rowW = tonumber(frame.GetWidth and frame:GetWidth())
	if type(name) == "table" and type(name.GetWidth) == "function" and w and rowW and rowW > 0 then
		local function width(f)
			if type(f) ~= "table" or type(f.IsShown) ~= "function" or not f:IsShown() then return 0 end
			-- A font string's text, else the frame (a button has no text width).
			local w = type(f.GetStringWidth) == "function" and tonumber((f:GetStringWidth())) or nil
			if not w and type(f.GetWidth) == "function" then w = tonumber((f:GetWidth())) end
			return w or 0
		end
		local room = rowW - w - width(frame.Count) - width(frame.SkillUps) - (locked and width(lock) or 0) - 22
		local now = tonumber((name:GetWidth()))
		if now and room > 40 and now > room then name:SetWidth(room) end
	end
	return text
end

local function listBox()
	local p = page()
	local list = p and p.RecipeList
	return type(list) == "table" and type(list.ScrollBox) == "table" and list.ScrollBox or nil
end

function K.PaintList()
	local n = 0
	if not N.EachRow(listBox(), function(frame, elementData)
		if K.PaintRow(frame, elementData) then n = n + 1 end
	end) then return 0 end
	K.painted = n
	return n
end

local function paintSoon()
	if ns.Debounce then ns.Debounce("craftlabels", 0.2, K.PaintList) else ns.Safe(K.PaintList) end
end

-- ------------------------------------------------- the quantity and the line

local function current(p)
	local form = p.SchematicForm
	if type(form) ~= "table" or type(form.GetRecipeInfo) ~= "function" then return nil end
	local ok, info = pcall(form.GetRecipeInfo, form)
	return ok and type(info) == "table" and info.recipeID or nil
end

local function craftable(spell)
	local n = C_TradeSkillUI and C_TradeSkillUI.GetCraftableCount and select(2, pcall(C_TradeSkillUI.GetCraftableCount, spell))
	if type(n) ~= "number" then n = ns.CraftQueue and ns.CraftQueue.Craftable and ns.CraftQueue.Craftable(spell) end
	return tonumber(n) or 0
end

-- The selected recipe's count in the game's box (the plan's crafts left, or
-- the path's stretch, as many as the bags allow), unless a batch is under
-- way or the player typed a number of their own; and its line.
function K.Sync()
	local p = page()
	if not p then return nil end
	local spell = current(p)
	K.Detail(p, spell)
	local box = p.CreateMultipleInputBox
	if not (spell and type(box) == "table" and type(box.SetValue) == "function" and type(box.GetValue) == "function") then return nil end
	local recasts = C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts and C_TradeSkillUI.GetRemainingRecasts() or 0
	if (tonumber(recasts) or 0) > 0 or not ns.WriteBoxes() then return nil end
	local want = K.Want(spell)
	if not want or want <= 1 then return nil end
	local n = math.min(want, craftable(spell))
	if n <= 1 then return nil end
	local now = tonumber((box:GetValue())) or 0
	if now == n then return n end
	if now > 1 and not (K.written and K.written.spell == spell and K.written.n == now) then return nil end
	box:SetValue(n)
	K.written = { spell = spell, n = n }
	return n
end

function K.Detail(p, spell)
	local form = p.SchematicForm
	if type(form) ~= "table" or type(form.CreateFontString) ~= "function" then return nil end
	local text = spell and K.DetailText(spell)
	local line = lines[form]
	if text and not line then
		-- At the foot of the pane, above the game's "track recipe" box: the
		-- top holds the recipe's name and what it requires, and the space
		-- under the reagents is left to the game and other addons.
		line = form:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		line.ignoreInLayout = true
		line:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 22, 46)
		line:SetPoint("BOTTOMRIGHT", form, "BOTTOMRIGHT", -22, 46)
		line:SetJustifyH("LEFT")
		if line.SetJustifyV then line:SetJustifyV("BOTTOM") end
		lines[form] = line
	end
	if not line then return nil end
	if text then
		line:SetText(text)
		line:Show()
	else
		line:Hide()
	end
	return text
end

-- --------------------------------------------------------------- the key

-- The Next step key at the profession window: the next planned recipe the
-- bags allow (else the path's), picked in the game's list, its count
-- written. nil away from it.
function K.Next()
	local p = page()
	if not (p and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown()) then return nil end
	if type(p.SelectRecipe) ~= "function" then return nil end
	local C = ns.CraftQueue
	local choices = {}
	for _, e in ipairs(C and C.Entries and C.Entries() or {}) do
		if math.min(e.n, e.craftable) > 0 then choices[#choices + 1] = e.spell end
	end
	local step = #choices == 0 and pathStep() or nil
	if step and step.spell and step.known and (step.ready or 0) > 0 then choices[1] = step.spell end
	if #choices == 0 then
		-- The path's next recipe is still to learn: say how, and pick it in
		-- the list when the window lists it.
		local first = step and not step.known and step.learn and ns.Leveling and ns.Leveling.LearnFirst and ns.Leveling.LearnFirst(step.row, step.slug)
		if first then
			ns.Flash(first)
			local info = step.spell and C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeInfo(step.spell)
			if type(info) == "table" and ns.WriteBoxes() then pcall(p.SelectRecipe, p, info) end
			K.Sync()
			return "learn"
		end
		ns.Flash(T("Niente da creare qui con quello che hai nelle borse.", "Nothing to craft here with what your bags hold."))
		return "idle"
	end
	local now = current(p)
	local pick = choices[1]
	for i, spell in ipairs(choices) do
		if spell == now then pick = choices[i % #choices + 1] end
	end
	local info = C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeInfo(pick)
	if type(info) ~= "table" then return "idle" end
	-- Writing in the game's windows off: the recipe is said, not picked.
	if not ns.WriteBoxes() then
		ns.Flash(string.format(T("Prossimo: %s.", "Next: %s."), ns.Plain(info.name or tostring(pick))))
		return "off"
	end
	pcall(p.SelectRecipe, p, info)
	K.Sync()
	return "recipe"
end

-- One recipe picked in the game's list, as the key picks the next planned
-- one (the welcome's first opportunity: Welcome.lua); its quantity is
-- written by the list's own hook. True when the window is open and took it.
function K.Pick(spell)
	local p = page()
	if not (spell and p and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown() and type(p.SelectRecipe) == "function" and ns.WriteBoxes()) then return false end
	local info = C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeInfo(spell)
	if type(info) ~= "table" or not pcall(p.SelectRecipe, p, info) then return false end
	K.Sync()
	return true
end

-- ------------------------------------------------ the trainer's window
--
-- Each line of a profession trainer's window gets a short label (the
-- profit of one craft, or what its materials cost for a recipe that makes
-- no item, and «nel percorso» when the path to 300 uses it), and its
-- tooltip what one craft takes and returns, how many crafts pay for
-- learning it, or where the path uses it. Read only: learning stays the
-- game's button.

-- The recipes the profession window listed (learned or not, or making no
-- item), by the item they make and by name; rebuilt every few seconds.
local known, knownAt = nil, 0
local function recipesBy()
	if known and ns.Now() - knownAt <= 5 then return known end
	known, knownAt = { out = {}, name = {} }, ns.Now()
	local db = ns.db or {}
	for _, set in ipairs({ db.schematics or {}, db.unlearned or {}, type(db.effects) == "table" and db.effects or {} }) do
		for spell, rec in pairs(set) do
			if type(rec) == "table" then
				local out = tonumber(rec.out)
				if out and known.out[out] == nil then known.out[out] = spell end
				if type(rec.name) == "string" and known.name[rec.name] == nil then known.name[rec.name] = spell end
			end
		end
	end
	return known
end

-- The recipe a trainer's line teaches: by the item it makes, else by its
-- name. nil for a line that is no recipe or one the profession window has
-- not listed yet, and for what the character knows already.
function K.TrainerSpell(index)
	if not (index and GetTrainerServiceInfo) then return nil end
	local name, kind = GetTrainerServiceInfo(index)
	if kind == "used" or kind == "header" then return nil end
	local link = GetTrainerServiceItemLink and GetTrainerServiceItemLink(index)
	local item = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
	local by = recipesBy()
	return (item and by.out[item]) or (type(name) == "string" and by.name[name]) or nil
end

-- What one craft's reagents cost at today's prices, each at the cheaper of
-- a merchant's price and its value at the auction house: { cost (nil when
-- one has no price), parts = { "2 Strange Dust 3s" }, missing = { names } }.
function K.Materials(spell)
	local C, G = ns.CraftQueue, ns.Guard
	local rec = C and C.Record and C.Record(spell)
	if type(rec) ~= "table" or type(rec.r) ~= "table" or #rec.r == 0 or not (G and G.Ask) then return nil end
	local memo = prices()
	local out = { cost = 0, parts = {}, missing = {} }
	for _, r in ipairs(rec.r) do
		local id, n = tonumber(r[1]), tonumber(r[2]) or 1
		if id then
			local m = memo[id]
			if not m then
				m = { G.Ask(id, memo) }
				m.vendor = ns.VendorBuyPrice and ns.VendorBuyPrice(id) or false
				memo[id] = m
			end
			local value, vendor = m[2], m.vendor or nil
			local unit = (value and vendor) and math.min(value, vendor) or value or vendor
			local name = ns.Plain(ns.Items and ns.Items.Name and ns.Items.Name(id, "#" .. id) or ("#" .. id))
			if unit then
				out.parts[#out.parts + 1] = string.format("%d %s %s", n, name, ns.Coins(unit * n))
				if out.cost then out.cost = out.cost + unit * n end
			else
				out.parts[#out.parts + 1] = string.format(T("%d %s (senza prezzo)", "%d %s (no price)"), n, name)
				out.missing[#out.missing + 1] = name
				out.cost = nil
			end
		end
	end
	return out
end

-- Where the character stands in the trainer's profession: skill, cap.
local function rankOf(skillName)
	local want = ns.ProfessionSlug and ns.ProfessionSlug(skillName)
	local c = ns.Char and ns.Char()
	if not want or type(c) ~= "table" then return nil end
	for _, p in ipairs(type(c.professions) == "table" and c.professions or {}) do
		if type(p) == "table" and ns.ProfessionSlug(p.name) == want then return tonumber(p.rank), tonumber(p.max) end
	end
	return nil
end

-- The path's stretches from where the character stands, a few seconds.
local paths, pathsAt = {}, 0
local function pathRows(skillName)
	if ns.Now() - pathsAt > 5 then paths, pathsAt = {}, ns.Now() end
	local hit = paths[skillName]
	if hit ~= nil then return hit or nil end
	local L = ns.Leveling
	local rank, max = rankOf(skillName)
	local path = rank and L and L.Path and L.Path(skillName)
	local ok, rows = false, nil
	if path then ok, rows = pcall(L.Rows, path, rank, max or 0) end
	paths[skillName] = (ok and type(rows) == "table") and rows or false
	return paths[skillName] or nil
end

-- Where the path to 300 uses a trainer's recipe: { from, to, crafts, cost }.
function K.TrainerPath(index, spell)
	local skillName = GetTrainerServiceSkillReq and GetTrainerServiceSkillReq(index)
	if type(skillName) ~= "string" or not spell then return nil end
	for _, r in ipairs(pathRows(skillName) or {}) do
		if r.kind == "c" and type(r.step) == "table" and tonumber(r.step.id) == spell then
			return { from = tonumber(r.from), to = tonumber(r.to), crafts = r.crafts, cost = K.PathCost({ row = r }) }
		end
	end
	return nil
end

local function tradeskill()
	return not IsTradeskillTrainer or IsTradeskillTrainer() == true
end

-- A trainer's line, in a few words: «nel percorso», then the profit of one
-- craft (where it sells), a tool's «Strumento», or what the materials of a
-- recipe that makes no item cost. nil when nothing is known.
function K.TrainerLabel(index)
	if not tradeskill() then return nil end
	local spell = K.TrainerSpell(index)
	if not spell then return nil end
	local parts = {}
	if K.TrainerPath(index, spell) then parts[#parts + 1] = GOLD .. T("nel percorso", "on the path") .. "|r" end
	if toolOf(spell) then
		parts[#parts + 1] = GOLD .. T("Strumento", "Tool") .. "|r"
	else
		local text = K.ProfitText(value(spell))
		if not text then
			local m = K.Materials(spell)
			text = (m and m.cost) and (GREY .. string.format(T("materiali %s", "materials %s"), ns.Coins(m.cost)) .. "|r") or nil
		end
		parts[#parts + 1] = text
	end
	if #parts == 0 then return nil end
	return table.concat(parts, " ")
end

-- The lines the trainer's tooltip gets: one craft's facts (or the
-- materials and what each costs), how many crafts pay for learning it, or
-- where the path uses it, and a tool it asks for that the character lacks.
function K.TrainerLines(index)
	if not tradeskill() then return nil end
	local spell = K.TrainerSpell(index)
	if not spell then return nil end
	local C = ns.CraftQueue
	local v = value(spell)
	local out = {}
	local tool = toolOf(spell)
	if tool then
		out[#out + 1] = K.ToolText(tool, v)
	elseif v and v.cost then
		out[#out + 1] = K.Facts(v)
	end
	local m = K.Materials(spell)
	if m then
		if not (v and v.cost) and not tool then
			out[#out + 1] = m.cost and string.format(T("Materiali: %s a creazione", "Materials: %s a craft"), ns.Coins(m.cost))
				or string.format(T("Manca il prezzo di: %s", "No price for: %s"), table.concat(m.missing, ", "))
		end
		out[#out + 1] = "  " .. table.concat(m.parts, ", ")
	end
	local learn = GetTrainerServiceCost and tonumber((GetTrainerServiceCost(index))) or 0
	local p = K.TrainerPath(index, spell)
	if p then
		local head = (p.crafts and p.from and p.to) and string.format(T("Nel tuo percorso: %d creazioni da %d a %d", "On your path: %d crafts from %d to %d"), p.crafts, p.from, p.to)
			or T("Nel tuo percorso verso 300", "On your path to 300")
		if p.cost and p.cost.point then
			head = head .. " · " .. (p.cost.point > 0 and string.format(T("circa %s a punto", "about %s a point"), ns.Coins(p.cost.point)) or T("si ripaga", "it pays for itself"))
		end
		out[#out + 1] = head
	elseif v and v.profit and v.profit > 0 and learn > 0 then
		out[#out + 1] = string.format(T("Impararla costa %s: si ripaga in %d creazioni.", "Learning it costs %s: it pays for itself in %d crafts."), ns.Coins(learn), math.ceil(learn / v.profit))
	elseif v and v.profit and v.profit <= 0 and not tool then
		out[#out + 1] = T("Per guadagnare non conviene: ogni creazione perde.", "Not worth it for gold: every craft loses.")
	end
	local missing = C and C.MissingTool and C.MissingTool(spell)
	if missing then out[#out + 1] = string.format(T("Serve %s: non ce l'hai.", "Needs %s: you do not have it."), C.ToolName(missing)) end
	return #out > 0 and out or nil
end

-- Writes a line's label on the game's own row (bottom right, beside what
-- the row says it requires).
function K.PaintTrainerRow(button, elementData)
	if type(button) ~= "table" then return nil end
	local data = type(elementData) == "table" and (elementData.data or elementData) or nil
	local index = type(data) == "table" and tonumber(data.skillIndex) or nil
	local text = index and K.TrainerLabel(index) or nil
	local label = labels[button]
	if text and not label then
		label = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		label:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -8, 7)
		label:SetJustifyH("RIGHT")
		labels[button] = label
	end
	if not label then return nil end
	if not text then label:Hide() return nil end
	label:SetText(text)
	label:Show()
	return text
end

-- Adds the lines under the game's own tooltip of a trainer's line.
function K.TrainerTooltip(tt, index)
	local list = K.TrainerLines(index)
	if not (list and tt and tt.AddLine) then return false end
	for k, line in ipairs(list) do
		if k == 1 then tt:AddLine(line, 0.85, 0.72, 0.4, true) else tt:AddLine(line, 0.85, 0.85, 0.85, true) end
	end
	if tt.Show then tt:Show() end
	return true
end

function K.AttachTrainer()
	N.Try("trainer:tooltip", function()
		local missing = N.Missing({ { "GameTooltip.SetTrainerService", "function" } })
		if missing then return false, missing end
		N.Hook(GameTooltip, "SetTrainerService", function(tt, index) K.TrainerTooltip(tt, index) end)
		return true
	end)
	N.Try("trainer:list", function()
		if type(ClassTrainerFrame) ~= "table" then return "wait", T("si aggancia quando apri un istruttore", "attaches when a trainer opens") end
		local missing = N.Missing({ { "ClassTrainerFrame_InitServiceButton", "function" } })
		if missing then return false, missing end
		N.Hook(_G, "ClassTrainerFrame_InitServiceButton", function(button, elementData) K.PaintTrainerRow(button, elementData) end)
		return true
	end)
end

ns.On("PLAYER_LOGIN", function() K.AttachTrainer() end)
ns.On("TRAINER_SHOW", function()
	known, paths = nil, {}
	K.Forget()
	K.AttachTrainer()
end)

-- ---------------------------------------------------------------- attach

function K.Attach()
	N.Try("craft:list", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "ProfessionsFrame.CraftingPage.RecipeList.ScrollBox.ForEachFrame", "function" }, { "ScrollUtil.AddInitializedFrameCallback", "function" } })
		if missing then return false, missing end
		-- Called from inside the game's list as each row is set up: an
		-- error here must never reach the game's code.
		ScrollUtil.AddInitializedFrameCallback(listBox(), function(_, frame, elementData) ns.Safe(K.PaintRow, frame, elementData) end, K)
		return true
	end)
	N.Try("craft:quantity", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "ProfessionsFrame.CraftingPage.CreateMultipleInputBox.SetValue", "function" }, { "ProfessionsFrame.CraftingPage.CreateMultipleInputBox.GetValue", "function" },
			{ "ProfessionsFrame.CraftingPage.SchematicForm.GetRecipeInfo", "function" }, { "ProfessionsFrame.CraftingPage.SetupMultipleInputBox", "function" } })
		if missing then return false, missing end
		local p = page()
		-- The game resets the box (to 1) whenever it checks the recipe again:
		-- the count is written back right after.
		N.Hook(p, "SetupMultipleInputBox", function() K.Sync() end)
		N.Hook(p, "ValidateControls", function() K.Sync() end)
		return true
	end)
	N.Try("craft:details", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "ProfessionsFrame.CraftingPage.SchematicForm.CreateFontString", "function" }, { "ProfessionsFrame.CraftingPage.SelectRecipe", "function" } })
		if missing then return false, missing end
		N.Hook(page(), "SelectRecipe", function(self) K.Detail(self, current(self)) end)
		return true
	end)
end

ns.On("ADDON_LOADED", function(_, name)
	if name == "Blizzard_Professions" then K.Attach() end
	if name == "Blizzard_TrainerUI" then K.AttachTrainer() end
end)
ns.On("TRADE_SKILL_SHOW", function()
	K.Attach()
	K.Forget()
	paintSoon()
	if ns.Selftest then
		if C_Timer and C_Timer.After then C_Timer.After(1, function() ns.Safe(ns.Selftest, true) end) else ns.Safe(ns.Selftest, true) end
	end
end)
-- Shift shows (and hides) what else the path weighed, in the pane.
ns.On("MODIFIER_STATE_CHANGED", function(_, key)
	if type(key) == "string" and not key:find("SHIFT", 1, true) then return end
	local p = page()
	if p and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown() then ns.Safe(function() K.Detail(p, current(p)) end) end
end)

-- Bags, prices and the plan move the labels and the count.
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_ITEM_CRAFTED_RESULT" }) do
	ns.On(event, function()
		local p = page()
		if p and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown() then
			K.Forget()
			paintSoon()
		end
	end)
end
