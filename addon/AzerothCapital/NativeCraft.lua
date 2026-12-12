-- Azeroth Capital — the profession window, inside the game's own window
-- (Blizzard_Professions, read from the client's own UI source):
--
--   List     each row of the game's recipe list gets a short label on its
--            right: the profit of one craft (green when it pays, grey
--            otherwise, «(mercante)» when a merchant pays more, nothing
--            when a price is unknown), a gold mark on the plan's recipes,
--            «per salire · 1s 16c a punto» on the path's next one, «Tool ·
--            made once» on a tool's recipe, the tool a recipe lacks.
--   Quantity picking a planned recipe writes the plan's quantity (as many
--            as the bags allow) in the game's own quantity box; the path's
--            next recipe gets the crafts its stretch takes. The game's
--            Create button crafts.
--   Details  the recipe's pane gets its lines: «Piano: 5 · rende circa
--            60s», one craft's three facts («Costo 3s 21c · ricavo 2s 5c
--            (mercante) · -1s 16c a creazione»), and on the path's recipe
--            «Per salire: 10 fino a 100 · circa 1s 16c a punto, 11s 60c in
--            tutto», the rest of the rank against the gold, and what the
--            gold cannot pay.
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

-- What the plan and the path say about a recipe: { plan = crafts left,
-- profit = what they earn (copper), path = crafts its stretch takes, to =
-- the skill it reaches, step = the path's step (PathStep) }.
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
			end
		end
	end
	local name, skill, max = openProfession()
	local step = name and skill and C and C.PathStep and C.PathStep(name, skill, max or 0)
	if step and step.spell == spell and step.known and not step.rank then
		out.path = step.crafts or step.n
		out.to = step.row and step.row.to
		out.step = step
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
-- «(mercante)» when a merchant pays more than the auction house nets.
function K.ProfitText(v)
	if not (v and v.profit) then return nil end
	local text = (v.profit > 0 and GREEN or GREY) .. ns.Signed(v.profit) .. "|r"
	if v.outlet == "merchant" then text = text .. GREY .. T(" (mercante)", " (merchant)") .. "|r" end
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
		if info.path then parts[#parts + 1] = GOLD .. T("per salire", "to level") .. "|r" end
		parts[#parts + 1] = GOLD .. T("Strumento · si crea una volta", "Tool · made once") .. "|r"
	elseif info.plan then
		parts[#parts + 1] = GOLD .. "•" .. info.plan .. "|r"
		parts[#parts + 1] = K.ProfitText(v)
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
		text = text .. " · " .. string.format(T("ricavo %s", "fetches %s"), ns.Coins(v.revenue)) .. (v.outlet == "merchant" and T(" (mercante)", " (merchant)") or "")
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
		out[#out + 1] = info.profit and string.format(T("Piano: %d · rende circa %s", "Plan: %d · earns about %s"), info.plan, ns.Coins(info.profit))
			or string.format(T("Piano: %d", "Plan: %d"), info.plan)
	end
	local tool = toolOf(spell)
	if tool then
		out[#out + 1] = K.ToolText(tool, v)
	else
		out[#out + 1] = K.Facts(v)
	end
	local missing = C and C.MissingTool and C.MissingTool(spell)
	if missing then out[#out + 1] = string.format(T("Serve %s: non ce l'hai.", "Needs %s: you do not have it."), C.ToolName(missing)) end
	local step = info.step
	if step then
		local L = ns.Leveling
		if step.tool then
			out[#out + 1] = string.format(T("Per salire: prima %s, una volta sola.", "To level: first %s, once."), step.name)
		else
			local c = K.PathCost(step)
			local head = info.to and string.format(T("Per salire: %d fino a %d", "To level: %d to %d"), info.path, info.to) or string.format(T("Per salire: %d", "To level: %d"), info.path)
			if c and c.point > 0 then
				head = head .. " · " .. string.format(T("circa %s a punto, %s in tutto", "about %s a point, %s in all"), ns.Coins(c.point), ns.Coins(c.total))
			elseif c then
				head = head .. " · " .. T("si ripaga", "it pays for itself")
			end
			out[#out + 1] = head
		end
		local total = L and step.rows and L.ToNextText(step.rows, step.skill, prices())
		if total then out[#out + 1] = (total:gsub("^%l", string.upper)) end
		local cap = L and L.Capital(step.row, step.path, prices())
		if cap and cap.text then out[#out + 1] = cap.text .. "." end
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
	-- A long recipe name is cut short instead of running under the label.
	local name = frame.Label
	local w = tonumber(label.GetStringWidth and label:GetStringWidth())
	local rowW = tonumber(frame.GetWidth and frame:GetWidth())
	if type(name) == "table" and type(name.GetWidth) == "function" and w and rowW and rowW > 0 then
		local room = rowW - w - 34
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
	if (tonumber(recasts) or 0) > 0 then return nil end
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
		line = form:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		line.ignoreInLayout = true
		line:SetPoint("TOPRIGHT", form, "TOPRIGHT", -16, -14)
		line:SetWidth(240)
		line:SetJustifyH("RIGHT")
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
	if #choices == 0 then
		local name, skill, max = openProfession()
		local step = name and skill and C and C.PathStep and C.PathStep(name, skill, max or 0)
		if step and step.spell and step.known and (step.ready or 0) > 0 then choices[1] = step.spell end
	end
	if #choices == 0 then
		ns.Print(T("niente da creare qui con quello che hai nelle borse.", "nothing to craft here with what your bags hold."))
		return "idle"
	end
	local now = current(p)
	local pick = choices[1]
	for i, spell in ipairs(choices) do
		if spell == now then pick = choices[i % #choices + 1] end
	end
	local info = C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeInfo(pick)
	if type(info) ~= "table" then return "idle" end
	pcall(p.SelectRecipe, p, info)
	K.Sync()
	return "recipe"
end

-- ---------------------------------------------------------------- attach

function K.Attach()
	N.Try("craft:list", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "ProfessionsFrame.CraftingPage.RecipeList.ScrollBox.ForEachFrame", "function" }, { "ScrollUtil.AddInitializedFrameCallback", "function" } })
		if missing then return false, missing end
		ScrollUtil.AddInitializedFrameCallback(listBox(), function(_, frame, elementData) K.PaintRow(frame, elementData) end, K)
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
end)
ns.On("TRADE_SKILL_SHOW", function()
	K.Attach()
	K.Forget()
	paintSoon()
	if ns.Selftest then
		if C_Timer and C_Timer.After then C_Timer.After(1, function() ns.Safe(ns.Selftest, true) end) else ns.Safe(ns.Selftest, true) end
	end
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
