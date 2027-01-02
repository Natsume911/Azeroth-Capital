-- Azeroth Capital — the profession window, inside the game's own window
-- (Blizzard_Professions, read from the client's own UI source):
--
--   Path     a slim bar along the top of the window: the skill on its way
--            to 300 with the rank's cap and each stretch's end as ticks, the
--            next step («Prossimo: 3 × Elixir of Lion's Strength, da 110 a
--            125 · circa 1s 16c a punto»; a click picks its recipe in the
--            game's list), or what stands in front of it (the rank to
--            learn, and where; the recipe to learn, and where); a small
--            toggle shows the next three stretches. The app's path, else
--            the addon's own (Leveling.lua).
--   List     each row of the game's recipe list gets a short label on its
--            right: the profit of one craft (green when it pays, red when
--            it loses, «(mercante)» when a merchant pays more, nothing
--            when a price is unknown), «crea 5» on the plan's recipes,
--            «per salire · 1s 16c a punto» on the path's next one («per
--            salire · impara» while it is still to learn), «Strumento» on a
--            tool's recipe, the tool a recipe lacks (amber).
--   Quantity picking a planned recipe writes the plan's quantity (as many
--            as the bags allow) in the game's own quantity box; the path's
--            next recipe gets the crafts its stretch takes. The game's
--            Create button crafts.
--   Details  the recipe's pane gets its lines: «Crea 5 · rende circa
--            60s», one craft's three facts («Costo 3s 21c · ricavo 2s 5c
--            (mercante) · -1s 16c a creazione», then «prezzi di 9 h fa» in
--            amber when the oldest price they rest on is over two hours
--            old; the labels and the pane are drawn again when a scan ends
--            or a search answers for one of the items shown, while the
--            window is open), and on the path's recipe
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
--   Buy      «Compra i materiali» beside the pane's line: the recipe's
--            complete sets (Sets.lua S.ForRecipe: the plan's crafts left,
--            else the path's stretch, else the game's count box; less what
--            you hold; only whole crafts the gold less the reserve and the
--            listings allow). At the auction house with Auctionator, one
--            click searches them in its Shopping tab; without it, the
--            strip over the search serves this recipe alone and its first
--            reagent's buy page opens. With the auction house closed it
--            waits, and the recipe is offered first when it opens. Its
--            hover is the set's overview.
--
-- Nothing here crafts or buys: the count is written, the clicks are yours.

local _, ns = ...
local N = ns.Native
local K = {}
ns.NativeCraft = K

local function T(it, en) return ns.T(it, en) end
-- What the addon adds to a game frame is kept beside it, never in it.
local labels = setmetatable({}, { __mode = "k" })
local lines = setmetatable({}, { __mode = "k" })
-- The colour code of the game's windows (Native.lua).
local HEX = N.HEX or {}
local GOLD = HEX.gold or "|cffd9b866"
local GREEN = HEX.green or "|cff66db80"
local GREY = HEX.grey or "|cff9e9e9e"
local AMBER = HEX.amber or "|cffffc24d"
local RED = HEX.red or "|cffff5c54"

local WAIT = { "si aggancia quando apri una professione", "attaches when a profession window opens" }
N.Define("craft:list", { "Professione: profitto nell'elenco delle ricette", "Profession: profit in the recipe list" }, WAIT)
N.Define("craft:quantity", { "Professione: quantità del piano nel riquadro", "Profession: the plan's quantity in the box" }, WAIT)
N.Define("craft:details", { "Professione: una riga nei dettagli", "Profession: one line in the details" }, WAIT)
N.Define("craft:path", { "Professione: la barra del percorso verso 300", "Profession: the path's bar to 300" }, WAIT)
N.Define("craft:buy", { "Professione: Compra i materiali", "Profession: Buy the materials" }, WAIT)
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
	local info = ns.OpenProfession()
	if not info then return nil end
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
-- goes when it is not the auction house and who disenchants it, usual =
-- what its product usually sells for when it pays at today's price only,
-- path =
-- crafts its stretch takes, to = the skill it reaches, step = the path's
-- step (PathStep), learn = the path's step when this recipe is the next
-- one and still to learn }.
function K.Info(spell)
	local out = {}
	if not spell then return out end
	for _, line in ipairs(ns.AppData() and ns.Lists().crafts or {}) do
		if line.spell == spell then
			local n = tonumber(line.n) or 0
			local left = ns.Session.CraftLeft(spell, n)
			if left > 0 then
				out.plan = left
				out.profit = (tonumber(line.profit) and n > 0) and math.floor(line.profit * left / n + 0.5) or nil
				out.outlet, out.by, out.usual = line.outlet, line.by, tonumber(line.usual)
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

-- One craft's profit with where it sells: «+12s» green, «-1s 16c» red
-- (even: grey), «(mercante)» when a merchant pays more than the auction
-- house nets, «(solo oggi)» when it pays at today's price only, «(disincanto ~1g 2s)» when disenchanting it gives more than
-- selling it.
local function signedColor(v)
	if math.floor(math.abs(v) + 0.5) == 0 then return GREY end
	return v > 0 and GREEN or RED
end
function K.ProfitText(v)
	if not (v and v.profit) then return nil end
	local text = signedColor(v.profit) .. ns.Signed(v.profit) .. "|r"
	if v.outlet == "merchant" then text = text .. GREY .. T(" (mercante)", " (merchant)") .. "|r" end
	if v.onlyToday then text = text .. GREY .. T(" (solo oggi)", " (today only)") .. "|r" end
	if v.outlet == "disenchant" and v.disenchant then text = text .. GREY .. string.format(T(" (disincanto ~%s)", " (disenchant ~%s)"), ns.Coins(v.disenchant)) .. "|r" end
	return text
end

-- A row's label: the plan's gold mark («crea 5»: the same verb as the
-- tooltip's «Crea 5»), or «per salire · 1s 16c a punto»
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
		parts[#parts + 1] = GOLD .. string.format(T("crea %d", "craft %d"), info.plan) .. "|r" .. GREY .. T(" da disincantare", " to disenchant") .. "|r"
		local one = info.profit and math.floor(info.profit / info.plan + 0.5)
		if one then parts[#parts + 1] = signedColor(one) .. ns.Signed(one) .. "|r" end
	elseif info.plan then
		parts[#parts + 1] = GOLD .. string.format(T("crea %d", "craft %d"), info.plan) .. "|r"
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
		local p = K.Piece(spell)
		if p then parts[#parts + 1] = GOLD .. string.format(T("prima: crea %d", "first: craft %d"), p.n) .. "|r" end
		parts[#parts + 1] = K.ProfitText(v)
	end
	local missing = C and C.MissingTool and C.MissingTool(spell)
	if missing then parts[#parts + 1] = AMBER .. string.format(T("serve %s", "needs %s"), C.ToolName(missing)) .. "|r" end
	if #parts == 0 then return nil end
	return table.concat(parts, " ")
end

-- What was added to a frame (for the tests).
function K.Added(frame)
	return { label = labels[frame], line = lines[frame] }
end

-- The craft the player opened from the addon's own pages (K.Open, the
-- buttons that open a profession): { spell, n }, one less at each made;
-- `first`: the same of a material it has made before it; `at`: when, or of
-- the last one made. Good for K.CHOSEN seconds (the trip to the auction
-- house and back), and until a page opens one without saying how many. The
-- number of the path's next step stays the path's: its ceilings, its
-- merchants, and as many as the skill still asks.
K.chosen, K.CHOSEN = nil, 1800
-- The number the player moved over «Buy the materials» (K.Nudge), a recipe
-- each: { [spell] = { n, at } }, one less at each made, good for as long. It
-- comes before every other.
K.hand = {}
function K.HandLeft(spell)
	local h = K.hand[spell or 0]
	if h and ns.Now() - h.at > K.CHOSEN then K.hand[spell], h = nil, nil end
	return h and h.n or nil
end
function K.Choose(spell, n)
	spell, n = tonumber(spell), math.floor(tonumber(n) or 0)
	K.picked, K.made = spell, nil
	K.hand[spell or 0] = nil
	K.chosen = spell and n > 0 and K.Info(spell).path ~= n and { spell = spell, n = n, at = ns.Now() } or nil
end
function K.ChosenLeft(spell)
	local c = K.chosen
	if c and ns.Now() - c.at > K.CHOSEN then K.chosen, c = nil, nil end
	if c and c.first and c.first.spell == spell then c = c.first end
	return c and c.spell == spell and c.n > 0 and c.n or nil
end
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
	local c = K.chosen
	if unit ~= "player" or ns.Secret(spellID) then return end
	if spellID == K.picked then K.made = spellID end
	local h = K.HandLeft(spellID)
	if h then K.hand[spellID] = h > 1 and { n = h - 1, at = ns.Now() } or nil end
	if not c then return end
	if ns.Now() - c.at > K.CHOSEN then K.chosen = nil return end
	local f = c.first
	if f and f.spell == spellID then
		f.n, c.at = f.n - 1, ns.Now()
		if f.n <= 0 then c.first = nil end
	elseif spellID == c.spell and c.n > 0 then
		c.n, c.at = c.n - 1, ns.Now()
		if c.n <= 0 then K.chosen = nil end
	end
end)

-- Chosen and picked in the open window, for `n` crafts when said: itself, or
-- the material it has made first when that is what the bags allow, saying so.
-- True when picked.
function K.PickFor(spell, n)
	K.Choose(spell, n)
	if not n then return K.Pick(spell) end
	local first, many = ns.CraftQueue.PickFirst(spell, n)
	if first ~= spell then
		-- (The path's own number is not kept, K.Choose; the material's is.)
		K.chosen = K.chosen or { spell = spell, n = 0, at = ns.Now() }
		K.chosen.first = { spell = first, n = many }
	end
	if not K.Pick(first) then return false end
	if first ~= spell then
		local function called(s) return ns.Plain((ns.CraftQueue.Record(s) or {}).name or "#" .. s) end
		ns.Flash(string.format(T("Prima crea %d × %s: serve per %s.", "First craft %d × %s: it goes into %s."), many, called(first), called(spell)))
	end
	return true
end

-- How many to write for a recipe: what the player chose on the pane, the
-- crafts of the one followed, or opened from the addon's pages, left; the
-- plan's, else the path's stretch; nil for any other recipe.
function K.Want(spell)
	local hand = K.HandLeft(spell)
	if hand then return hand end
	local left = ns.Follow and ns.Follow.Left(spell)
	if left and left > 0 then return left end
	local chosen = K.ChosenLeft(spell)
	if chosen then return chosen end
	local info = K.Info(spell)
	local p = not (info.plan or info.path) and K.Piece(spell)
	return info.plan or info.path or p and p.n or nil
end

-- A material the plan's crafts, or a recipe followed, have made first
-- (Sets.lua S.Pieces: { n, of, … }), nil for another recipe.
function K.Piece(spell)
	for _, p in ipairs(ns.Sets and ns.Sets.Pieces and ns.Sets.Pieces() or {}) do
		if p.spell == spell then return p end
	end
	return nil
end

-- «Costo 3s 21c · ricavo 2s 5c (mercante) · -1s 16c a creazione»: one
-- craft's three facts, which add up. A product dearer today than usual
-- counts halfway to its usual price (Guard.lua G.Shown): said, with the
-- profit at the price right now beside it, which is what other addons show.
function K.Facts(v)
	if not v then return nil end
	if not v.cost then
		return #v.missing > 0 and string.format(T("Manca il prezzo di: %s", "No price for: %s"), table.concat(v.missing, ", ")) or nil
	end
	local text = string.format(T("Costo %s", "Cost %s"), ns.Coins(v.cost))
	if v.revenue then
		text = text .. " · " .. string.format(v.today and T("ne ricaverai circa %s", "should fetch about %s") or T("ricavo %s", "fetches %s"), ns.Coins(v.revenue)) .. (v.outlet == "merchant" and T(" (mercante)", " (merchant)") or (v.outlet == "disenchant" and T(" (da disincantare)", " (to disenchant)") or ""))
	else
		text = text .. " · " .. T("ricavo sconosciuto", "sale price unknown")
	end
	if v.profit then text = text .. " · " .. string.format(T("%s a creazione", "%s a craft"), ns.Signed(v.profit)) end
	if v.profit and v.today then text = text .. string.format(T(" (%s al prezzo di adesso)", " (%s at the price right now)"), ns.Signed(v.today)) end
	if v.onlyToday then text = text .. ". " .. ns.Guard.OnlyToday(v.usual) end
	return text
end

-- What the cost counts as made by the character itself, for less than it
-- costs to buy; nil when nothing is.
function K.MakeText(v)
	local C = ns.CraftQueue
	local text = v and v.cost and C and C.MakeText and C.MakeText(v)
	return text and string.format(T("Il costo conta %s creati da te: comprarli costa di più.", "The cost counts %s made by you: buying them costs more."), text) or nil
end

-- With everything it takes at hand: what selling the materials as they are
-- brings over crafting; nil when crafting brings as much, or some are still
-- to buy.
function K.ResaleText(v)
	if not (v and v.sellReagents and tonumber(v.resale) and tonumber(v.revenue)) then return nil end
	local held = false
	for _, x in ipairs(v.reagents or {}) do
		if not (x.vendor or x.basis == "merchant") then
			if x.basis ~= "held" then return nil end
			held = true
		end
	end
	local more = math.floor(v.resale - v.revenue + 0.5)
	if not held or more <= 0 then return nil end
	return AMBER .. string.format(T("Hai già i materiali: venderli così come sono rende %s in più che creare.", "You have the materials: selling them as they are brings %s more than crafting."), ns.Coins(more)) .. "|r"
end

-- How old an item's price is, in seconds (nil when unknown), as the
-- tooltip tells it (Market.lua): a search newer than your scan, else the
-- scan; the app's export; Auctionator's by the day (today counts as
-- fresh).
function K.PriceAge(itemID)
	local source = itemID and ns.PriceSource and ns.PriceSource(itemID)
	local S, now = ns.Scan, ns.Now()
	if source == "scan" and S then
		local seen = S.SeenAt and S.SeenAt(itemID)
		if seen then return math.max(0, now - seen) end
		local s = S.Current and S.Current()
		local at = s and tonumber(s.at)
		return at and math.max(0, now - at) or nil
	elseif source == "auctionator" then
		local Au = ns.Auctionator
		local days = Au and Au.Price and select(2, Au.Price(itemID))
		days = tonumber(days)
		if not days then return nil end
		return days >= 1 and math.floor(days) * 86400 or 0
	elseif source == "pack" then
		return ns.Pack.Age()
	elseif source == "app" then
		local d = ns.AppData()
		local generated = ns.AppPriced(d)
		return generated and math.max(0, now - generated) or nil
	end
	return nil
end

-- Past this the pane says how old a craft's prices are, in amber (the
-- tooltip's own mark of an old price).
K.STALE = 2 * 3600

-- The oldest price a craft's figures rest on (the product's at auction,
-- the reagents bought there), in seconds; nil when none is known.
function K.OldestPrice(v)
	if type(v) ~= "table" then return nil end
	local oldest
	local function take(id)
		local age = K.PriceAge(id)
		if age and (not oldest or age > oldest) then oldest = age end
	end
	if v.ask and v.out then take(v.out) end
	for _, x in ipairs(v.reagents or {}) do
		if x.make then
			-- (What it is made of.)
			for _, r in ipairs(x.make.r) do if r.unit and not r.vendor then take(r.i) end end
		elseif x.i and x.basis ~= "merchant" and not x.vendor and x.unit then
			take(x.i)
		end
	end
	return oldest
end

-- «prezzi di 9 h fa» when a craft's oldest price is past K.STALE, in
-- amber; nil when they are fresh or unknown.
function K.AgeText(v)
	local age = K.OldestPrice(v)
	if not (age and age > K.STALE) then return nil end
	local text = age >= 2 * 86400 and string.format(T("prezzi di %d g fa", "prices %d d old"), math.floor(age / 86400))
		or string.format(T("prezzi di %d h fa", "prices %d h old"), math.floor(age / 3600))
	return AMBER .. text .. "|r"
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
	if ns.Caution then ns.Caution.Say(spell, v, nil, K.Want(spell)) end
	local out = {}
	if info.plan then
		local outlet = C and C.OutletText and C.OutletText(info) or ""
		out[#out + 1] = info.profit and string.format(T("Crea %d%s · rende circa %s", "Craft %d%s · earns about %s"), info.plan, outlet, ns.Coins(info.profit))
			or string.format(T("Crea %d%s", "Craft %d%s"), info.plan, outlet)
		if info.usual then out[#out + 1] = ns.Guard.OnlyToday(info.usual) end
	elseif K.ChosenLeft(spell) then
		-- (Opened from the addon's pages: as many as they said, or as the
		-- player made of it on the pane.)
		out[#out + 1] = string.format(T("Crea %d%s", "Craft %d%s"), K.HandLeft(spell) or K.ChosenLeft(spell), "")
	end
	local p = K.Piece(spell)
	if p then
		local of = {}
		for s in pairs(p.of) do of[#of + 1] = ns.Plain((C.Record(s) or {}).name or "#" .. s) end
		table.sort(of)
		out[#out + 1] = string.format(T("Creane %d: servono per %s, e ti costano meno che comprarli.", "Craft %d: they go into %s, and cost you less than buying them."), p.n, table.concat(of, ", "))
	end
	local tool = toolOf(spell)
	if tool then
		out[#out + 1] = K.ToolText(tool, v)
	else
		-- How old its prices are, when they are old.
		local facts, age = K.Facts(v), K.AgeText(v)
		if facts and age then facts = facts .. " · " .. age end
		out[#out + 1] = facts
		out[#out + 1] = K.MakeText(v)
		out[#out + 1] = K.ResaleText(v)
	end
	local missing = C and C.MissingTool and C.MissingTool(spell)
	if missing then out[#out + 1] = string.format(T("Serve %s: non ce l'hai.", "Needs %s: you do not have it."), C.ToolName(missing)) end
	local L = ns.Leveling
	local step = info.step
	-- The path's next recipe is still to learn: said on whatever recipe is
	-- picked, since nothing of the path can be crafted before.
	local cur = not step and pathStep() or nil
	cur = cur or step
	local first = cur and L and L.LearnFirst and L.LearnFirst(not cur.known and cur.learn and cur.row or cur.part, cur.slug)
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
			elseif L and step.row and step.row.np then
				head = head .. " · " .. tostring(L.LacksText({ step.row }))
			end
			out[#out + 1] = head
		end
	end
	local at = step or (first and cur) or nil
	if at then
		-- What the gold cannot pay of the next step: it decides what can be
		-- bought now, so it stays.
		local cap = step and L and L.Capital(step.row, step.path, prices())
		if cap and cap.text then out[#out + 1] = cap.text .. "." end
		-- With Shift: what else the path weighed for the stretch.
		local alt = shift and step and not step.tool and L and L.AltLines and step.row and L.AltLines(step.row.step)
		for _, line in ipairs(alt or {}) do out[#out + 1] = GREY .. line .. "|r" end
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

-- The rows whose name was cut for our label: { [frame] = { to, was, text } }.
local cuts = setmetatable({}, { __mode = "k" })
-- Cuts a row's name to `room`, from the width the game gave it: a row
-- painted again with a shorter label, or with none (no `room`), gets its
-- name back.
local function fitName(frame, room)
	local name = frame.Label
	if type(name) ~= "table" or type(name.GetWidth) ~= "function" then return end
	local now, c = tonumber((name:GetWidth())), cuts[frame]
	cuts[frame] = nil
	if not now then return end
	local was = c and math.abs(now - c.to) < 1 and name:GetText() == c.text and c.was or now
	local to = room and room > 40 and room < was and room or was
	if to < was then cuts[frame] = { to = to, was = was, text = name:GetText() } end
	if to ~= now then name:SetWidth(to) end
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
	if not text then
		label:Hide()
		fitName(frame)
		return nil
	end
	label:SetText(ns.Coined(text))
	label:Show()
	-- Right of the row, left of the game's lock when it shows one.
	local lock = frame.LockedIcon
	local locked = type(lock) == "table" and type(lock.IsShown) == "function" and lock:IsShown()
	label:ClearAllPoints()
	if locked then label:SetPoint("RIGHT", lock, "LEFT", -2, 0) else label:SetPoint("RIGHT", frame, "RIGHT", -4, 0) end
	-- The recipe's name is cut short so that it, the game's count after it
	-- ("[16]") and the label all fit: the game sizes the name for its own
	-- elements only.
	local w = tonumber(label.GetStringWidth and label:GetStringWidth())
	local rowW = tonumber(frame.GetWidth and frame:GetWidth())
	if w and rowW and rowW > 0 then
		local function width(f)
			if type(f) ~= "table" or type(f.IsShown) ~= "function" or not f:IsShown() then return 0 end
			-- A font string's text, else the frame (a button has no text width).
			local w = type(f.GetStringWidth) == "function" and tonumber((f:GetStringWidth())) or nil
			if not w and type(f.GetWidth) == "function" then w = tonumber((f:GetWidth())) end
			return w or 0
		end
		fitName(frame, rowW - w - width(frame.Count) - width(frame.SkillUps) - (locked and width(lock) or 0) - 22)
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

local refreshAll
local function paintSoon()
	if ns.Debounce then ns.Debounce("craftlabels", 0.2, refreshAll) else ns.Safe(refreshAll) end
end

-- ------------------------------------------------- the quantity and the line

local function current(p)
	local form = p.SchematicForm
	if type(form) ~= "table" or type(form.GetRecipeInfo) ~= "function" then return nil end
	local ok, info = pcall(form.GetRecipeInfo, form)
	return ok and type(info) == "table" and info.recipeID or nil
end

-- A recipe picked in the game's list, by the game itself:
-- C_TradeSkillUI.OpenRecipe has its window answer (OPEN_RECIPE_RESPONSE,
-- Blizzard_ProfessionsFrame.lua), as a click on a tracked recipe does.
-- Never the page's own SelectRecipe: what it writes (the recipe of the
-- pane) would count as the addon's, the game reads it each time it opens
-- the bags beside that window, and then it refuses what comes after: the
-- bank's free tab, the items used from the bags until the next /reload.
-- The game picks only what its list shows: when a moment later the recipe
-- is not on screen, the list's search and filters are cleared and it is
-- asked for once more. (Never one still to learn: this game's list has
-- none.) False when the game did not take it.
local REVEAL = {
	{ "SetRecipeItemNameFilter", "" }, { "SetShowLearned", true }, { "SetOnlyShowMakeableRecipes", false }, { "SetOnlyShowSkillUpRecipes", false },
	{ "SetOnlyShowFirstCraftRecipes", false }, { "ClearInventorySlotFilter" }, { "ClearRecipeSourceTypeFilter" }, { "ClearRecipeCategoryFilter" },
}
K.ANSWER = 0.15 -- seconds the game takes to show a recipe asked for
K.REMADE = 0.3 -- and to make its list again
K.WAITS = 20 -- times it is given for the list of a window just opened
local function reveal(p)
	local S = C_TradeSkillUI
	local box = type(p.RecipeList) == "table" and p.RecipeList.SearchBox
	if type(box) == "table" and type(box.SetText) == "function" then box:SetText("") end
	for _, f in ipairs(REVEAL) do
		if type(S[f[1]]) == "function" then pcall(S[f[1]], f[2]) end
	end
end
-- Picking writes nothing of the addon's in the game's window: the game is
-- asked, and its own window answers. So it is done with the writing off
-- too (ns.WriteBoxes), unless the game refused an action while the recipe
-- shown was held to be the addon's (K.OnBlocked): with this version the
-- recipe is then said, not picked, until the writing is turned on again.
function K.MayPick()
	return not (ns.db and ns.db.pickOff == ns.version)
end
local function pick(p, spell)
	local S = C_TradeSkillUI
	if type(S) ~= "table" then return false end
	ns.Trail.Add("picks recipe " .. tostring(spell))
	K.picked, K.made = spell, nil
	if type(S.OpenRecipe) ~= "function" then
		-- (A client without it: the page's own, the only way left.)
		local info = type(S.GetRecipeInfo) == "function" and S.GetRecipeInfo(spell)
		return type(info) == "table" and type(p.SelectRecipe) == "function" and pcall(p.SelectRecipe, p, info) and true or false
	end
	K.asked = nil
	if not pcall(S.OpenRecipe, spell) then return false end
	if current(p) == spell or not (C_Timer and C_Timer.After) then return true end
	local ask, before = {}, current(p)
	K.asked = ask
	-- (Another one picked meanwhile, by the addon or by the player's own
	-- click, or the window closed: left alone.)
	local function waiting()
		return K.asked == ask and page() == p and ProfessionsFrame:IsShown() and current(p) ~= spell
	end
	local function changing() return type(S.IsDataSourceChanging) == "function" and S.IsDataSourceChanging() and true or false end
	-- (A window just opened answers once its list is made: waited for, and
	-- the recipe it then shows by itself is no choice of the player's.)
	local settling, tries = before == nil or changing(), 0
	local function look()
		if not waiting() then return end
		if settling then
			tries = tries + 1
			settling, before = changing() and tries < K.WAITS, current(p)
			C_Timer.After(K.ANSWER, look)
			return
		end
		if current(p) ~= before then return end
		ns.Safe(reveal, p)
		C_Timer.After(K.REMADE, function()
			if waiting() and current(p) == before then pcall(S.OpenRecipe, spell) end
		end)
	end
	C_Timer.After(K.ANSWER, look)
	return true
end

-- Whether a recipe belongs to the profession whose window is open, and the
-- window to the player (one of another would open that one's window in its
-- place); true when the client does not say.
local function ofThisWindow(spell)
	local S = C_TradeSkillUI
	if ns.OthersProfession() then return false end
	if not (S.GetTradeSkillLineForRecipe and S.GetBaseProfessionInfo) then return true end
	local ok, line, _, parent = pcall(S.GetTradeSkillLineForRecipe, spell)
	local known, info = pcall(S.GetBaseProfessionInfo)
	local open = known and type(info) == "table" and tonumber(info.professionID)
	if not (ok and tonumber(line) and open and open > 0) then return true end
	return (tonumber(parent) or tonumber(line)) == open or tonumber(line) == open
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
	-- (As a typed number: the game's box takes it over itself, and nothing
	-- of its own is written by the addon; see `pick`.)
	if type(box.SetNumber) == "function" then box:SetNumber(n) else box:SetValue(n) end
	K.written = { spell = spell, n = n }
	return n
end

-- Where the recipe's reagents end in the pane, from the screen's bottom;
-- nil when the client does not say.
local function reagentsEnd(form)
	local low
	local function take(f)
		local on = type(f) == "table" and type(f.GetBottom) == "function" and type(f.IsShown) == "function" and f:IsShown()
		local y = on and tonumber((f:GetBottom()))
		if y and (not low or y < low) then low = y end
	end
	for _, key in ipairs({ "Reagents", "OptionalReagents", "FinishingReagents" }) do take(form[key]) end
	for _, slots in pairs(type(form.reagentSlots) == "table" and form.reagentSlots or {}) do
		for _, slot in ipairs(type(slots) == "table" and slots or {}) do take(slot) end
	end
	return low
end

-- The text in the room under the reagents, never over them: beside the
-- button while it fits, else above it as wide as the pane, and then the
-- last sentences left out until it does (the first ones matter most; the
-- first alone is cut to the lines there are).
K.PANE = { side = 22, foot = 46, above = 70, gap = 6 }
function K.Fit(form, line, button, text)
	local P = K.PANE
	local beside = button and button:IsShown()
	-- (With the number of crafts beside the button, what is left of the row
	-- is a column too narrow to read: above it, as wide as the pane.)
	local b = K.buy
	local narrow = beside and b and b.button == button and b.pick and b.pick:IsShown() and true or false
	local wide = type(form.GetWidth) == "function" and tonumber((form:GetWidth())) or 0
	local function place(over)
		line:ClearAllPoints()
		line:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", P.side, over and P.above or P.foot)
		if beside and not over then
			line:SetPoint("BOTTOMRIGHT", button, "BOTTOMLEFT", -8, 2)
		else
			line:SetPoint("BOTTOMRIGHT", form, "BOTTOMRIGHT", -P.side, over and P.above or P.foot)
		end
		if wide > 0 then line:SetWidth(math.max(60, wide - 2 * P.side - ((beside and not over) and (tonumber((button:GetWidth())) or 150) + 8 or 0))) end
	end
	if line.SetMaxLines then line:SetMaxLines(0) end
	line:SetText(text)
	place(narrow)
	local top, foot = reagentsEnd(form), type(form.GetBottom) == "function" and tonumber((form:GetBottom())) or nil
	if not (top and foot) then return text end
	local function tall() return tonumber((line:GetStringHeight())) or 0 end
	local room = top - foot - P.gap
	if tall() <= room - (narrow and P.above or P.foot) then return text end
	if beside and not narrow then place(true) end
	room = room - (beside and P.above or P.foot)
	while tall() > room do
		local cut = text:match("^(.*)\n[^\n]*$")
		if not cut then
			-- (A client's own line is about 12 high.)
			if line.SetMaxLines then line:SetMaxLines(math.max(1, math.floor(room / 12))) end
			break
		end
		text = cut
		line:SetText(text)
	end
	return text
end

function K.Detail(p, spell)
	local form = p.SchematicForm
	if type(form) ~= "table" or type(form.CreateFontString) ~= "function" then return nil end
	local text = spell and K.DetailText(spell)
	-- «Buy the materials» at the line's right, the line beside it.
	local button = K.RefreshBuy(spell)
	local line = lines[form]
	if text and not line then
		-- At the foot of the pane, above the game's "track recipe" box: the
		-- top holds the recipe's name and what it requires, and the space
		-- under the reagents is left to the game and other addons.
		line = form:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		line:SetJustifyH("LEFT")
		if line.SetJustifyV then line:SetJustifyV("BOTTOM") end
		lines[form] = line
	end
	if not line then return nil end
	if text then
		text = K.Fit(form, line, button, text)
		line:Show()
	else
		line:Hide()
	end
	return text
end

-- ------------------------------------------------- «Buy the materials»

-- How many crafts to buy for, where the player moved no number: what is
-- left of the recipe asked for already, else the plan's crafts left, else as
-- many as the addon's page it was opened from said, else the path's stretch,
-- else the shopping list's, else as many as it pays to make now, the number
-- Today says (Home.lua H.ToMake); one where nothing says more. Never the
-- game's own count box: it goes no further than what the bags allow, and is
-- off where a material is missing, just when there is something to buy.
-- Second value: where it comes from ("chosen", "plan", "path", "pays",
-- "one").
local function ownCrafts(spell, info)
	local F, H = ns.Follow, ns.Home
	local left, by = nil, nil
	if F and F.Left then left, by = F.Left(spell) end
	-- (The plan's and the path's own say how many are left by themselves.)
	if left and left > 0 and not (by == "plan" and info.plan or by == "path" and info.path) then return left, "chosen" end
	if info.plan then return info.plan, "plan" end
	local chosen = K.ChosenLeft(spell)
	if chosen then return chosen, "chosen" end
	if info.path then return info.path, "path" end
	local _, at = K.OnList(spell)
	local m = at and ns.Char().shopRecipes[at]
	if m and (tonumber(m.n) or 0) >= 1 then return m.n, "chosen" end
	local v = H and H.ToMake and H.Made and value(spell)
	local n = v and (tonumber(v.profit) or 0) > 0 and math.floor(tonumber(H.ToMake(v, H.Made())) or 0) or 0
	if n > 1 then return n, "pays" end
	return 1, "one"
end
-- How many, the player's own number first; third value: K.Info.
function K.Crafts(spell)
	local info = K.Info(spell)
	local hand = K.HandLeft(spell)
	if hand then return hand, "chosen", info end
	local n, from = ownCrafts(spell, info)
	return n, from, info
end

-- The next number of crafts from `n`, up (`way` > 0) or down: one at a time
-- to ten, by fives to fifty, by tens to two hundred, by fifties beyond.
K.MOST = 1000
local function stride(n) return n < 10 and 1 or n < 50 and 5 or n < 200 and 10 or 50 end
function K.Stride(n, way)
	if way > 0 then
		local s = stride(n)
		return math.min(K.MOST, (math.floor(n / s) + 1) * s)
	end
	local s = stride(n - 1)
	return math.max(1, (math.ceil(n / s) - 1) * s)
end

-- The player moves the number over the button, by one or (`fast`) by a
-- round step: from what the gold and the listings allow when that is less
-- than asked (down), and never past the recipe's own number without
-- stopping at it. Returns the number.
function K.Nudge(way, fast)
	local b = K.buy
	if not (b and b.spell and b.state) then return nil end
	local n, _, info = K.Crafts(b.spell)
	local own, fit = ownCrafts(b.spell, info), b.state.set.fit or 0
	local to = (way < 0 and fit > 0 and fit < n) and fit or fast and K.Stride(n, way) or math.max(1, math.min(K.MOST, n + way))
	if (n - own) * (to - own) < 0 then to = own end
	K.hand[b.spell] = to ~= own and { n = to, at = ns.Now() } or nil
	K.Sync()
	return to
end

-- The path's ceilings and merchant reagents for its stretch (Leveling.lua
-- L.Shopping): what S.ForRecipe takes as `opts`.
function K.PathOpts(step)
	local L = ns.Leveling
	if not (type(step) == "table" and step.path and step.row and L and L.Shopping) then return nil end
	local ok, auction, vendor = pcall(L.Shopping, step.path, { step.row }, L.Sure and L.Sure() or 0)
	if not ok then return nil end
	local opts = { ceilings = {}, vendor = {} }
	for _, e in ipairs(auction or {}) do
		if tonumber(e.i) and tonumber(e.max) then opts.ceilings[tonumber(e.i)] = tonumber(e.max) end
	end
	for _, e in ipairs(vendor or {}) do
		if tonumber(e.i) then opts.vendor[tonumber(e.i)] = true end
	end
	return opts
end

-- The recipe's complete sets now (Sets.lua S.ForRecipe), with `from` and
-- `opts`; nil when its reagents are not known.
function K.Set(spell)
	local S = ns.Sets
	if not (spell and S and S.ForRecipe) then return nil end
	local crafts, from, info = K.Crafts(spell)
	local opts = from == "path" and K.PathOpts(info.step) or nil
	local r = S.ForRecipe(spell, crafts, opts)
	if r then r.from, r.opts = from, opts end
	return r
end

-- The set's overview, for the button's hover and the remembered recipe's
-- chip at the auction house: per reagent what you have, what to buy, the
-- most to pay and where it comes from (or the merchant), then the total
-- and the gold. { { text, r, g, b } }.
function K.Overview(r)
	local out = {}
	if type(r) ~= "table" then return out end
	local function add(text, c)
		c = c or { 1, 1, 1 }
		out[#out + 1] = { text, c[1], c[2], c[3] }
	end
	local amber, grey = N.COLORS.amber, { 0.62, 0.62, 0.62 }
	local FROM = {
		plan = T("prezzo massimo del piano", "the plan's most to pay"),
		path = T("prezzo massimo del percorso", "the path's most to pay"),
		price = T("il prezzo di oggi più un decimo", "today's price plus a tenth"),
	}
	local ON = { now = T("in vendita ora", "on sale now"), scan = T("dalla scansione", "from the scan") }
	-- Several recipes: each with its cost (or why it does not close), then
	-- the materials of all of them, one line an item.
	if r.many then
		for _, b in ipairs(r.batches) do
			local short = ns.Sets.FitText(b)
			add(b.fit > 0 and string.format("%d × %s: %s", b.fit, b.name, ns.Coins(b.cost)) or b.name, N.COLORS.gold)
			if short then add("  " .. short, amber) end
		end
		for _, e in ipairs(r.lines) do
			if e.need > 0 then
				local text = string.format(T("%s: da comprare %d · al massimo %s", "%s: to buy %d · at most %s"), e.name, e.need, ns.Coins(e.max or 0))
				add(ON[e.avail] and (text .. ", " .. ON[e.avail]) or text)
				local other = ns.Alts and ns.Alts.BuyHint(e)
				if other then add("  " .. other, amber) end
			end
		end
		for _, e in ipairs(r.merchant) do
			add(string.format(T("%s: %d dal mercante, %s l'uno", "%s: %d from a merchant, %s each"), e.name, e.need, ns.Coins(e.max or 0)), grey)
		end
		add(string.format(T("Totale: %s per %s", "Total: %s for %s"), ns.Coins(r.cost), ns.Sets.What(r)), N.COLORS.gold)
		add(string.format(T("Puoi spendere %s: la riserva di %s resta da parte.", "You can spend %s: the reserve of %s stays aside."), ns.Coins(r.spendable or 0), ns.Coins(r.reserve or 0)), grey)
		return out
	end
	for _, g in ipairs(r.reagents or {}) do
		local have = tonumber(g.have) or 0
		if g.make and (g.make.units or 0) > 0 then
			add(string.format(T("%s: ne hai %d · da creare %d, costa meno che comprarli", "%s: you have %d · %d to craft, cheaper than buying them"), g.name, have, g.make.units))
		elseif g.vendor then
			if (g.buy or 0) > 0 then
				add(string.format(T("%s: ne hai %d · %d dal mercante, %s l'uno", "%s: you have %d · %d from a merchant, %s each"), g.name, have, g.buy, ns.Coins(g.price or 0)))
			else
				add(string.format(T("%s: ne hai %d · basta", "%s: you have %d · enough"), g.name, have), grey)
			end
		elseif (g.buy or 0) > 0 then
			local text = string.format(T("%s: ne hai %d · da comprare %d · al massimo %s (%s)", "%s: you have %d · to buy %d · at most %s (%s)"), g.name, have, g.buy, ns.Coins(g.max or 0), FROM[g.from] or FROM.plan)
			if ON[g.avail] then text = text .. ", " .. ON[g.avail] end
			add(text)
			-- Another of the player's characters holds it already (Alts.lua).
			local other = ns.Alts and ns.Alts.Hint(g.i)
			if other then add("  " .. other, amber) end
			if g.avail == "unknown" then add("  " .. T("cercalo per primo: nessuna scansione recente dice quanti ce ne sono", "search it first: no recent scan says how many there are"), amber) end
		elseif g.cv and g.cv.n > 0 and ns.Disenchant and ns.Sets then
			-- An essence bought as the other one of its tier: what to do.
			add(ns.Disenchant.BuyText({ way = g.cv.greater and "join" or "split", n = g.cv.n, cost = g.cv.cost, wanted = g.cv.wanted, direct = g.cv.direct }, ns.Sets.Name(g.cv.i), g.name))
		elseif g.noPrice then
			add(string.format(T("%s: ne hai %d · nessun prezzo", "%s: you have %d · no price"), g.name, have), amber)
		else
			add(string.format(T("%s: ne hai %d · basta", "%s: you have %d · enough"), g.name, have), grey)
		end
	end
	if (r.fit or 0) > 0 then
		add(string.format(T("Totale: %s per %d × %s", "Total: %s for %d × %s"), ns.Coins(r.cost or 0), r.fit, r.name), N.COLORS.gold)
	end
	local S = ns.Sets
	local short = (r.fit or 0) == 0 and r.why and r.why[1] or (S and S.FitText(r.batch))
	if short then add(short, amber) end
	add(string.format(T("Puoi spendere %s: la riserva di %s resta da parte.", "You can spend %s: the reserve of %s stays aside."), ns.Coins(r.spendable or 0), ns.Coins(r.reserve or 0)), grey)
	return out
end

-- The recipes on the shopping list, a line each: «Sulla lista: 20 × Elixir
-- of X», the others under it.
function K.ListLines()
	local rec = K.Remembered()
	local out = {}
	for _, x in ipairs(rec and (rec.recipes or { rec }) or {}) do
		out[#out + 1] = string.format(T("Sulla lista: %d × %s", "On the list: %d × %s"), x.crafts, x.name)
	end
	return out
end

-- What the button can do for a recipe now: { set, mode ("auctionator",
-- "chips", "remember"), enabled, why (a disabled button's reason, or what
-- the auction house closed means), level ("cannot", "merchant", "held",
-- "closed") }; nil when the recipe's reagents are not known (no button).
-- With the auction house closed the button is on: its click remembers the
-- recipe for it.
function K.BuyState(spell)
	local r = spell and K.Set(spell)
	if not r then return nil end
	local st = { set = r, spell = spell }
	local open = ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen()
	if r.fit == 0 then
		st.why, st.level = r.why[1] or (ns.Sets and ns.Sets.WhyNot(r.batch)), "cannot"
	elseif #r.lines == 0 then
		if #r.merchant > 0 then
			local parts = {}
			for _, e in ipairs(r.merchant) do parts[#parts + 1] = string.format("%d %s", e.need, e.name) end
			st.why, st.level = string.format(T("Solo dal mercante: %s.", "Only from a merchant: %s."), table.concat(parts, ", ")), "merchant"
		else
			st.why, st.level = T("Hai tutti i materiali.", "You have all the materials."), "held"
		end
	elseif not open then
		st.why, st.level = T("Apri la casa d'aste: te la proporrà per prima.", "Open the auction house: it will offer this recipe first."), "closed"
		st.enabled, st.mode = true, "remember"
	else
		st.enabled = true
		local Au = ns.Auctionator
		st.mode = (Au and Au.CanShop()) and "auctionator" or "chips"
	end
	-- (One on the list with nothing to buy now, or that no longer closes:
	-- it can still be taken off.)
	if not open and not st.enabled and select(2, K.OnList(spell)) then
		st.enabled, st.mode, st.off = true, "remember", true
	end
	return st
end

-- The recipes whose button was clicked while the auction house was closed:
-- a shopping list, offered first on the strip when it opens
-- (NativeAuction.lua), each for a day at most. Only a click puts a recipe
-- on it (the profession window picks one by itself as it opens, and the
-- bags and the gold redraw it); a second click takes it off.
K.REMEMBER_HOURS = 24
K.LIST_MAX = 8

-- The list kept for this character, in the order of the clicks; those a
-- day old, and a plan's recipe whose crafts are all made, leave it.
local function kept()
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return {} end
	-- (Before 0.21 one recipe alone was remembered.)
	if type(c.shopRecipe) == "table" then
		c.shopRecipes, c.shopRecipe = { c.shopRecipe }, nil
	end
	if type(c.shopRecipes) ~= "table" then return {} end
	local out = {}
	for _, m in ipairs(c.shopRecipes) do
		if type(m) == "table" and tonumber(m.s) and ns.Now() - (tonumber(m.at) or 0) <= K.REMEMBER_HOURS * 3600
			and (m.from ~= "plan" or K.Info(tonumber(m.s)).plan) then out[#out + 1] = m end
	end
	if #out == 0 then c.shopRecipes = nil elseif #out < #c.shopRecipes then c.shopRecipes = out end
	return out
end

-- How many recipes are on the list, and the place of `spell` in it (nil:
-- not on it).
function K.OnList(spell)
	local list = kept()
	for i, m in ipairs(list) do
		if tonumber(m.s) == spell then return #list, i end
	end
	return #list, nil
end

-- Puts a recipe on the list; one already there is replaced where it is.
-- false when the list is full.
function K.Remember(r)
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" or type(r) ~= "table" then return false end
	local n, at = K.OnList(r.spell)
	if not at and n >= K.LIST_MAX then return false end
	local opts = r.opts or {}
	c.shopRecipes = c.shopRecipes or {}
	c.shopRecipes[at or n + 1] = { s = r.spell, n = r.crafts, from = r.from, c = opts.ceilings, v = opts.vendor, t = ns.Plain(r.name or ""), at = ns.Now() }
	return true
end

function K.TakeOff(spell)
	local _, at = K.OnList(spell)
	if not at then return false end
	if ns.Follow then ns.Follow.Drop(spell) end
	local c = ns.Char()
	table.remove(c.shopRecipes, at)
	if #c.shopRecipes == 0 then c.shopRecipes = nil end
	return true
end

function K.ForgetRemembered()
	local c = ns.Char and ns.Char()
	if type(c) == "table" then c.shopRecipe, c.shopRecipes = nil, nil end
end

-- What the auction house offers: { spell, crafts, from, opts } of the one
-- recipe on the list, { recipes = { … } } of several; nil when none.
function K.Remembered()
	local out = {}
	for i, m in ipairs(kept()) do
		local crafts = tonumber(m.n) or 0
		if m.from == "plan" then crafts = K.Info(tonumber(m.s)).plan or crafts end
		out[i] = { spell = tonumber(m.s), crafts = crafts, from = m.from, name = tostring(m.t or "#" .. tostring(m.s)),
			opts = { ceilings = type(m.c) == "table" and m.c or nil, vendor = type(m.v) == "table" and m.v or nil } }
	end
	if #out > 1 then return { recipes = out } end
	return out[1]
end

-- The button's click: with the auction house closed the recipe
-- remembered for it; with Auctionator the set searched in its Shopping
-- tab (refused: the strip instead), else the strip on this recipe and its
-- first reagent's buy page. Nothing is bought here. Returns what it did.
function K.BuyMaterials(spell)
	local st = K.BuyState(spell)
	if not st then return nil end
	if not st.enabled then
		if st.why then ns.Flash(st.why) end
		return "disabled"
	end
	local r = st.set
	local A = ns.NativeAuction
	if st.mode == "remember" then
		local name = ns.Plain(r.name or "")
		if K.ListWay(st) == "off" then
			K.TakeOff(spell)
			ns.Flash(string.format(T("%s: tolta dalla lista della spesa.", "%s: off the shopping list."), name))
			K.RefreshBuy(spell)
			return "off"
		end
		if not K.Remember(r) then
			ns.Flash(string.format(T("La lista della spesa ha già %d ricette: compra quelle, o togline una.", "The shopping list has %d recipes already: buy those, or take one off."), K.LIST_MAX))
			return "full"
		end
		-- What the player asked for stays the step to do until it is sold.
		if ns.Follow then ns.Follow.Craft(r) end
		local n = K.OnList(spell)
		ns.Flash(n > 1 and string.format(T("%s: sulla lista della spesa, %d ricette. Alla casa d'aste ne compri i materiali tutti insieme.", "%s: on the shopping list, %d recipes. At the auction house you buy their materials all together."), name, n)
			or string.format(T("%s: ricordata. Apri la casa d'aste: te la proporrà per prima.", "%s: remembered. Open the auction house: it will offer this recipe first."), name))
		K.RefreshBuy(spell)
		return "remembered"
	end
	if ns.Follow then ns.Follow.Craft(r) end
	-- (Done all the same: the click is the player's, who may want it for
	-- himself.)
	local loss = ns.Caution and ns.Caution.LossText(r)
	if loss then ns.Flash(loss) end
	if st.mode == "auctionator" then
		local Au = ns.Auctionator
		local out = Au.Shop(r.lines, A and A.RecipeFor and A.RecipeFor(r) or nil)
		if (out and out.ok) or Au.CanShop() then return "auctionator" end
	end
	if not (A and A.ShowRecipe) then return nil end
	A.ShowRecipe({ spell = spell, crafts = r.crafts, from = r.from, opts = r.opts })
	return "chips"
end

-- What a click does to the shopping list with the auction house closed:
-- "off" (this recipe is on it for as many crafts), "count" (on it for
-- another count; second value, that count), "more" (others are), "first"
-- (nothing on it).
function K.ListWay(st)
	if st.off then return "off" end
	local n, at = K.OnList(st.spell)
	if at then
		-- (Those left go down as they are made: the same line.)
		local m, left = ns.Char().shopRecipes[at], ns.Follow and ns.Follow.Left(st.spell)
		local had = m.from == "plan" and st.set.from == "plan" and st.set.crafts or left and left > 0 and left or tonumber(m.n) or 0
		if had == st.set.crafts then return "off" end
		return "count", had
	end
	return n > 0 and "more" or "first"
end

-- The button's words.
local function buyLabel(st)
	local way = st and st.mode == "remember" and K.ListWay(st)
	if way == "off" then return T("Togli dalla lista", "Take off the list") end
	if way == "count" then return T("Aggiorna la lista", "Update the list") end
	if way == "more" then return T("Aggiungi alla lista", "Add to the list") end
	return T("Compra i materiali", "Buy the materials")
end

-- The hover: what the click does (or why it cannot), how many crafts and
-- why that many, the set's overview. Over the number of crafts: those alone.
local function buyTooltip(owner)
	-- (Worked out again: the bags may have moved since.)
	if K.buy then K.buy.state = K.BuyState(K.buy.spell) end
	local st = K.buy and K.buy.state
	if not (st and GameTooltip) then return end
	local tt = GameTooltip
	tt:SetOwner(owner, "ANCHOR_RIGHT")
	local gold, amber, grey = N.COLORS.gold, N.COLORS.amber, { 0.62, 0.62, 0.62 }
	local many = owner ~= K.buy.button
	tt:AddLine(many and string.format("%d × %s", st.set.crafts, ns.Plain(st.set.name or "")) or buyLabel(st), gold[1], gold[2], gold[3])
	if many then
		tt:AddLine(T("Quante ne vuoi creare: i materiali si comprano per tutte.", "How many you want to craft: the materials are bought for all of them."), 1, 1, 1, true)
	elseif st.mode == "remember" then
		local way, had = K.ListWay(st)
		if way == "count" then
			tt:AddLine(string.format(T("Clic: sulla lista della spesa passa da %d a %d creazioni.", "Click: on the shopping list it goes from %d to %d crafts."), had, st.set.crafts), 1, 1, 1, true)
		elseif way == "off" then
			tt:AddLine(T("È sulla lista della spesa per la casa d'aste. Clic: la togli.", "It is on the shopping list for the auction house. Click: takes it off."), 1, 1, 1, true)
		elseif way == "more" then
			tt:AddLine(T("Clic: la aggiunge alla lista della spesa. Alla casa d'aste compri i materiali di tutte insieme, contando una volta sola quelli che hai.", "Click: adds it to the shopping list. At the auction house you buy the materials of all of them together, what you hold counted once."), 1, 1, 1, true)
		else
			tt:AddLine(T("Clic: ricorda questa ricetta per la casa d'aste.", "Click: remembers this recipe for the auction house."), 1, 1, 1, true)
			tt:AddLine(st.why, amber[1], amber[2], amber[3], true)
		end
		if way ~= "first" then
			for _, l in ipairs(K.ListLines()) do tt:AddLine(l, grey[1], grey[2], grey[3], true) end
		end
	elseif st.enabled and st.mode == "auctionator" then
		tt:AddLine(T("Clic: la scheda Shopping di Auctionator cerca questi materiali, con la quantità e il prezzo massimo. Compri coi suoi pulsanti.", "Click: Auctionator's Shopping tab searches these materials, with the quantity and the most to pay. You buy with its buttons."), 1, 1, 1, true)
	elseif st.enabled then
		tt:AddLine(T("Clic: la lista sopra la ricerca passa a questa ricetta e si apre la pagina del primo materiale, con la quantità scritta. Compri col pulsante Compra del gioco.", "Click: the list over the search switches to this recipe and the first material's page opens, the quantity written. You buy with the game's Buy button."), 1, 1, 1, true)
	elseif st.why then
		tt:AddLine(st.why, amber[1], amber[2], amber[3], true)
	end
	local r = st.set
	local loss = st.enabled and not st.off and ns.Caution and ns.Caution.LossText(r)
	if loss then tt:AddLine(loss, N.COLORS.red[1], N.COLORS.red[2], N.COLORS.red[3], true) end
	local source = (r.from == "plan" and T("quelle rimaste nel piano", "those left in the plan"))
		or (r.from == "path" and T("il tratto del percorso", "the path's stretch"))
		or (r.from == "pays" and T("quante se ne vendono bene adesso", "as many as sell well now"))
		or (r.from == "one" and T("scegli quante coi pulsanti - e + qui accanto", "choose how many with the - and + buttons beside it"))
		or T("quelle che hai scelto", "those you chose")
	tt:AddLine(ns.Words(T("%d creazioni: %s", "%d crafts: %s"), r.crafts, source), grey[1], grey[2], grey[3], true)
	for _, l in ipairs(K.Overview(r)) do tt:AddLine(l[1], l[2], l[3], l[4], true) end
	tt:Show()
end

-- The button, made once on the recipe's pane.
function K.BuyButton(form)
	if K.buy and K.buy.button then return K.buy.button end
	if type(form) ~= "table" or type(CreateFrame) ~= "function" then return nil end
	local b = CreateFrame("Button", nil, form, "UIPanelButtonTemplate")
	b:SetSize(150, 22)
	b:SetPoint("BOTTOMRIGHT", form, "BOTTOMRIGHT", -22, 44)
	b:SetText(T("Compra i materiali", "Buy the materials"))
	-- Its hover says why when it is off.
	if type(b.SetMotionScriptsWhileDisabled) == "function" then b:SetMotionScriptsWhileDisabled(true) end
	b:SetScript("OnClick", function() if K.buy then ns.Safe(K.BuyMaterials, K.buy.spell) end end)
	K.buy = { button = b }
	K.Hover(b)
	K.Picker(form, b)
	return b
end

function K.Hover(b)
	b:SetScript("OnEnter", function(self)
		K.buy.over = self
		ns.Safe(buyTooltip, self)
	end)
	b:SetScript("OnLeave", function()
		K.buy.over = nil
		if GameTooltip then GameTooltip:Hide() end
	end)
end

-- How many crafts to buy for, at the button's left: «- 20 +», one a press
-- as the game's own arrows do, by round steps while it is held or with the
-- wheel; the hover follows, its total with it. Amber when the gold or what
-- is on sale does not make them all.
K.HOLD, K.EVERY = 0.4, 0.12
function K.Picker(form, button)
	local pick = CreateFrame("Frame", nil, form)
	pick:SetSize(84, 22)
	pick:SetPoint("RIGHT", button, "LEFT", -6, 0)
	pick:EnableMouse(true)
	pick:EnableMouseWheel(true)
	pick:SetScript("OnMouseWheel", function(_, delta) ns.Safe(K.Move, delta, true) end)
	K.Hover(pick)
	local function arrow(text, way, side)
		local a = CreateFrame("Button", nil, pick, "UIPanelButtonTemplate")
		a:SetSize(22, 22)
		a:SetPoint(side, pick, side, 0, 0)
		a:SetText(text)
		a:SetScript("OnMouseDown", function(self, mouse)
			if mouse and mouse ~= "LeftButton" then return end
			if self.IsEnabled and not self:IsEnabled() then return end
			ns.Safe(K.Move, way)
			local at = ns.Clock() + K.HOLD
			self:SetScript("OnUpdate", function()
				if ns.Clock() < at then return end
				at = ns.Clock() + K.EVERY
				ns.Safe(K.Move, way, true)
			end)
		end)
		local function stop(self) self:SetScript("OnUpdate", nil) end
		a:SetScript("OnMouseUp", stop)
		a:SetScript("OnHide", stop)
		K.Hover(a)
		return a
	end
	local count = pick:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	count:SetPoint("CENTER", pick, "CENTER", 0, 0)
	K.buy.pick, K.buy.count, K.buy.less, K.buy.more = pick, count, arrow("-", -1, "LEFT"), arrow("+", 1, "RIGHT")
end

-- The player's step, drawn at once.
function K.Move(way, fast)
	local b = K.buy
	if not (b and K.Nudge(way, fast)) then return end
	local p = page()
	if p then K.Detail(p, b.spell) end
	if b.over then buyTooltip(b.over) end
end

-- The button for the recipe picked: shown when its reagents are known, on
-- when there is something to buy (with the auction house closed, its click
-- remembers the recipe for it). Returns the button.
function K.RefreshBuy(spell)
	local b = K.buy and K.buy.button
	if not b then return nil end
	if not (ProfessionsFrame and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown()) then return b end
	local st = spell and K.BuyState(spell)
	K.buy.spell, K.buy.state = spell, st
	local pick = K.buy.pick
	if not st then
		b:Hide()
		if pick then pick:Hide() end
		return b
	end
	b:SetText(buyLabel(st))
	if st.enabled then b:Enable() else b:Disable() end
	b:Show()
	if pick then
		local n = st.set.crafts
		local c = (st.set.fit or 0) < n and st.level ~= "held" and N.COLORS.amber or { 1, 1, 1 }
		K.buy.count:SetText(tostring(n))
		K.buy.count:SetTextColor(c[1], c[2], c[3])
		if n > 1 then K.buy.less:Enable() else K.buy.less:Disable() end
		if n < K.MOST then K.buy.more:Enable() else K.buy.more:Disable() end
		pick:Show()
	end
	return b
end

-- --------------------------------------------------------------- the key

-- The Next step key at the profession window: the next planned recipe the
-- bags allow (else the path's), picked in the game's list, its count
-- written. nil away from it.
-- (`choices`: what there is to craft here now, in order; `step`, with none,
-- the path's.)
local function toCraft()
	local C = ns.CraftQueue
	local choices = {}
	for _, e in ipairs(C and C.Entries and C.Entries() or {}) do
		if math.min(e.n, e.craftable) > 0 and ofThisWindow(e.spell) then choices[#choices + 1] = e.spell end
	end
	-- What the player follows (Follow.lua) before the rest of the plan.
	local followed = ns.Follow and ns.Follow.CraftHere()
	if followed then choices = { followed } end
	local step = #choices == 0 and pathStep() or nil
	if step and step.spell and step.known and (step.ready or 0) > 0 then choices[1] = step.spell end
	return choices, step
end
function K.Next()
	local p = page()
	if not (p and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown()) then return nil end
	if type(C_TradeSkillUI) ~= "table" or type(C_TradeSkillUI.OpenRecipe or p.SelectRecipe) ~= "function" then return nil end
	-- (A window of somebody else's: nothing of the player's to craft in it.)
	if ns.OthersProfession() then return nil end
	local choices, step = toCraft()
	if #choices == 0 then
		-- The path's next recipe is still to learn: say how (the window
		-- lists only those learned).
		local first = step and ns.Leveling and ns.Leveling.LearnFirst and ns.Leveling.LearnFirst(not step.known and step.learn and step.row or step.part, step.slug)
		if first then
			ns.Flash(first)
			return "learn"
		end
		ns.Flash(T("Niente da creare qui con quello che hai nelle borse.", "Nothing to craft here with what your bags hold."))
		return "idle"
	end
	local now = current(p)
	local chosen = choices[1]
	for i, spell in ipairs(choices) do
		if spell == now then chosen = choices[i % #choices + 1] end
	end
	local info = C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeInfo(chosen)
	if type(info) ~= "table" then return "idle" end
	-- (Where the game held it against the addon: said, not picked.)
	if not K.MayPick() then
		ns.Flash(string.format(T("Prossimo: %s.", "Next: %s."), ns.Plain(info.name or tostring(chosen))))
		return "off"
	end
	pick(p, chosen)
	K.Sync()
	return "recipe"
end

-- A batch is done: the next recipe is picked by itself, with its count,
-- when the one on the page was picked by the addon (one the player picked
-- stays), was made here, and has nothing left to make. Crafting stays the
-- game's button.
-- True when it was.
function K.GoOn()
	local p = page()
	if not (p and K.Showing() and K.MayPick()) or ns.InCombat() then return false end
	local now = current(p)
	if not now or now ~= K.picked or now ~= K.made then return false end
	if (K.ChosenLeft(now) or 0) > 0 and craftable(now) > 0 then return false end
	local S = C_TradeSkillUI
	if (tonumber(S.GetRemainingRecasts and S.GetRemainingRecasts()) or 0) > 0 or (UnitCastingInfo and UnitCastingInfo("player")) then return false end
	local choices = toCraft()
	for _, spell in ipairs(choices) do if spell == now then return false end end
	return choices[1] ~= nil and K.Pick(choices[1]) or false
end

-- One recipe picked in the game's list, as the key picks the next planned
-- one (the welcome's first opportunity: Welcome.lua); its quantity is
-- written by the list's own hook. True when the window is open and took it;
-- never one still to learn, which its list does not show.
function K.Pick(spell)
	local p = page()
	if not (spell and p and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown() and K.MayPick()) then return false end
	local info = C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeInfo(spell)
	if type(info) ~= "table" or info.learned == false or not ofThisWindow(spell) or not pick(p, spell) then return false end
	K.Sync()
	return true
end

-- Whether the game's profession window is on screen, on any of its pages…
function K.OnScreen()
	return type(ProfessionsFrame) == "table" and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown() and true or false
end
-- …and shows the recipes of one of the player's own.
function K.Showing()
	local p = page()
	if not (p and K.OnScreen()) or ns.OthersProfession() then return false end
	return type(p.IsShown) ~= "function" or p:IsShown() and true or false
end

-- A craft the addon proposes, opened from any of its pages with one click:
-- its profession's window, on its recipe, for `n` crafts. The window open
-- already picks it; closed, the game opens it on the recipe, as it does
-- for a tracked one (C_TradeSkillUI.OpenRecipe), and the recipe is asked
-- for again once the window is there (Home.lua H.PickOnOpen). False when
-- it cannot be done from here (the caller then shows the page with the
-- secure buttons that open the professions): an unknown recipe, a client
-- that refuses it or whose window did not come twice.
K.OPENS = 2 -- seconds the game takes to open the window, at most
function K.Open(spell, n)
	spell = tonumber(spell)
	local S, H, c = C_TradeSkillUI, ns.Home, ns.Char()
	if not spell or type(S) ~= "table" or type(S.OpenRecipe) ~= "function" then return false end
	if not (c and type(c.recipes) == "table" and c.recipes[spell]) then return false end
	if ns.InCombat() then
		ns.Flash(T("Le professioni si aprono dopo il combattimento.", "Professions open once the fight is over."))
		return true
	end
	if K.Showing() and K.PickFor(spell, n) then
		ns.Terminal.UnderCraft()
		return true
	end
	if K.shut or not K.MayPick() then
		-- (Once its button opens the profession.)
		H.PickOnOpen(spell, n)
		return false
	end
	H.PickOnOpen(spell, n)
	-- (The window on the game's page of professions, this one open behind it:
	-- the recipe would be chosen out of sight. Closed, it opens again.)
	local rec = K.OnScreen() and not K.Showing() and ns.CraftQueue.Record(spell)
	if rec and rec.prof and H.Crafting(rec.prof) and type(S.CloseTradeSkill) == "function" then pcall(S.CloseTradeSkill) end
	ns.Trail.Add("opens recipe " .. spell)
	local ask = {}
	K.opening = ask
	if not pcall(S.OpenRecipe, spell) then return false end
	if C_Timer and C_Timer.After then
		C_Timer.After(K.OPENS, function()
			-- (Come, even if closed since; or another asked for meanwhile.)
			if K.opening ~= ask or K.Showing() or ns.InCombat() or K.shut then return end
			K.opening = nil
			-- (On screen with the game's own list of professions: no miss.)
			K.missed = (K.missed or 0) + (K.OnScreen() and 0 or 1)
			H.PickOnOpen(spell, n)
			K.Instead("no window came", K.missed > 1)
		end)
	end
	return true
end

-- (Opened by its button meanwhile, it says nothing of this way.)
ns.On("TRADE_SKILL_SHOW", function() if K.opening then K.opening, K.missed = nil, nil end end)

-- This client does not open a profession from an ordinary click: the page
-- with the secure buttons instead; `shut`: for the rest of this session.
function K.Instead(why, shut)
	K.shut = shut or nil
	ns.Trail.Add("the recipe's window does not open from here: " .. why)
	ns.Home.ByItsButton(ns.Home.pick and ns.Home.pick.spell)
end
-- An action refused to the addon (Core.lua ns.Blocked): true when it was
-- this opening. Any other, with the profession's recipe held to be the
-- addon's: no more picking with this version (K.MayPick).
function K.OnBlocked(fn)
	if tostring(fn):find("OpenRecipe", 1, true) then
		if not K.shut then K.Instead("refused", true) end
		return true
	end
	local p = page()
	if p and ns.db and ns.Clean and ns.Clean.Writer(p.SchematicForm, "currentRecipeInfo") == ns.name then
		ns.db.pickOff = ns.version
		ns.Trail.Add("the recipe shown is held to be the addon's: no more picked")
	end
	return false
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
		out[#out + 1] = K.MakeText(v)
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
		local head = (p.crafts and p.from and p.to) and ns.Words(T("Nel tuo percorso: %d creazioni da %d a %d", "On your path: %d crafts from %d to %d"), p.crafts, p.from, p.to)
			or T("Nel tuo percorso verso 300", "On your path to 300")
		if p.cost and p.cost.point then
			head = head .. " · " .. (p.cost.point > 0 and string.format(T("circa %s a punto", "about %s a point"), ns.Coins(p.cost.point)) or T("si ripaga", "it pays for itself"))
		end
		out[#out + 1] = head
	elseif v and v.profit and v.profit > 0 and learn > 0 and not v.onlyToday then
		out[#out + 1] = ns.Words(T("Impararla costa %s: si ripaga in %d creazioni.", "Learning it costs %s: it pays for itself in %d crafts."), ns.Coins(learn), math.ceil(learn / v.profit))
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
	label:SetText(ns.Coined(text))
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

-- ------------------------------------------------------- the path's bar
--
-- A slim bar along the top of the profession window (a child of its
-- crafting page, so it shows on the recipes' tab only, over the window's
-- top edge as the auction house's chips are: nothing of the game's is
-- covered): the skill on its way to 300, the part the rank lets you reach
-- now, each stretch's end as a tick (the ranks' in gold); one line under
-- it with the next step and what a skill point costs on it, or what
-- stands in front of it (a rank to learn, a recipe to learn, a tool to
-- have once), and where. A small toggle shows the next three stretches. A
-- click on a step picks its recipe in the game's list. The path is the
-- app's when it sent one, else the addon's own (Leveling.lua); nothing is
-- worked out here that the path did not say.

local BAR_H, LINE_H, ROOM = 8, 14, 3
-- The room of «Portami a 300» at the end of the first line.
local FOLLOW_W = 130
local NEXT_LINES = 3

-- A rank step in a few words: «Impara Esperto (fino a 225) dall'istruttore»,
-- from a book, with a quest; and where (Leveling.lua L.RankPlace, else the
-- first place the path names).
function K.RankText(row, slug)
	local s = type(row) == "table" and row.step or nil
	if type(s) ~= "table" then return nil end
	local name, cap = ns.Plain(tostring(s.n or "?")), tonumber(s.b) or 0
	local how = tostring(s.how or "trainer")
	local text
	if how == "book" then
		text = string.format(T("Impara %s (fino a %d) da un libro", "Learn %s (up to %d) from a book"), name, cap)
	elseif how == "quest" then
		text = string.format(T("Impara %s (fino a %d) con una missione", "Learn %s (up to %d) with a quest"), name, cap)
	else
		text = string.format(T("Impara %s (fino a %d) dall'istruttore", "Learn %s (up to %d) at the trainer"), name, cap)
	end
	local spot = ns.Leveling and ns.Leveling.RankPlace and ns.Leveling.RankPlace(slug, s)
	local place = spot and spot.n and { false, spot.n, spot.z } or type(s.places) == "table" and s.places[1] or nil
	if type(place) == "table" and type(place[2]) == "string" and place[2] ~= "" then
		local where = ns.Plain(place[2]) .. ((type(place[3]) == "string" and place[3] ~= "") and (", " .. ns.Plain(place[3])) or "")
		text = text .. " · " .. where
	end
	return text
end

-- What a skill point costs on a stretch, in its colour: «circa 1s 16c a
-- punto» (gold: the path's), «si ripaga» (green). nil when unknown.
local function pointText(row)
	local c = K.PathCost({ row = row })
	if not c and row.np and ns.Leveling then return GREY .. tostring(ns.Leveling.LacksText({ row })) .. "|r", nil end
	if not c then return nil, nil end
	if c.point > 0 then return GOLD .. string.format(T("circa %s a punto", "about %s a point"), ns.Coins(c.point)) .. "|r", c.point end
	return GREEN .. T("si ripaga", "it pays for itself") .. "|r", c.point
end

-- One stretch of the path as the bar says it: { text, kind ("craft",
-- "learn", "tool", "rank"), spell (the recipe a click picks), point (a
-- skill point's cost), row }. `first`: the next step (what stands in front
-- of it said whole, where included).
function K.StretchLine(row, slug, first)
	local L = ns.Leveling
	if type(row) ~= "table" or not L then return nil end
	local lead = GOLD .. (first and T("Prossimo", "Next") or T("Poi", "Then")) .. ":|r "
	if row.kind == "r" then
		return { kind = "rank", row = row, text = lead .. ((first or row.due) and AMBER or "") .. tostring(K.RankText(row, slug)) .. ((first or row.due) and "|r" or "") }
	end
	if row.kind == "t" then
		local text = string.format(T("%s, una volta sola", "%s, once"), tostring(row.name))
		if row.cost then text = text .. " · " .. GOLD .. ns.Coins(row.cost) .. "|r" end
		return { kind = "tool", row = row, spell = row.known and row.spell or nil, text = lead .. text }
	end
	if row.kind ~= "c" then return nil end
	local name = L.Name(row.step)
	local spell = tonumber(row.step.id)
	if first and (row.learn or row.part) then
		-- The recipe is still to learn (or that of a material it makes on
		-- the way): how, from where, then the crafts and what a point costs.
		local how = L.LearnFirst and L.LearnFirst(row.learn and row or row.part, slug)
		if how then
			local point, copper = pointText(row)
			return { kind = "learn", row = row, learn = row.learn and row or row.part, spell = spell, point = copper, text = AMBER .. how:gsub("%.$", "") .. "|r" .. (point and (" · " .. point) or "") }
		end
	end
	local span = string.format(T("da %d a %d", "%d to %d"), tonumber(row.from) or 0, tonumber(row.to) or 0)
	local body = row.crafts and string.format("%d × %s, %s", row.crafts, name, span) or string.format("%s, %s", name, span)
	if row.learn then body = body .. T(" (da imparare)", " (to learn)") end
	local point, copper = pointText(row)
	return { kind = row.learn and "learn" or "craft", row = row, spell = spell, point = copper, text = lead .. body .. (point and (" · " .. point) or "") }
end

-- What stands in front of the path once a stretch is done, in a few words
-- for the end of the next step's line: «a 75: impara Lavorante
-- dall'istruttore» (a book, a quest), «a 110: compra Recipe: … all'asta».
-- nil for a stretch that is not in the way.
function K.BlockerText(row)
	local L = ns.Leveling
	if type(row) ~= "table" or not L then return nil end
	if row.kind == "r" then
		local s = row.step
		local how = tostring(s.how or "trainer")
		local where = how == "book" and T("da un libro", "from a book") or (how == "quest" and T("con una missione", "with a quest")) or T("dall'istruttore", "at the trainer")
		return string.format(T("a %d: impara %s %s", "at %d: learn %s %s"), tonumber(s.a) or 0, ns.Plain(tostring(s.n or "?")), where)
	end
	if row.kind == "c" and row.learn then
		-- (As the Next step's title has it: Leveling.lua L.LearnTitle.)
		local learn, at = row.learn, tonumber(row.from) or 0
		local recipe = L.Name(row.step)
		if learn.item and (tonumber(learn.have) or 0) > 0 then return string.format(T("a %d: usa %s", "at %d: use %s"), at, learn.name or recipe) end
		if learn.how == "vendor" then return string.format(T("a %d: compra %s da un mercante", "at %d: buy %s from a merchant"), at, learn.name or recipe) end
		if learn.how == "auction" then return string.format(T("a %d: compra %s all'asta", "at %d: buy %s at the auction house"), at, learn.name or recipe) end
		return string.format(T("a %d: impara %s dall'istruttore", "at %d: learn %s at the trainer"), at, recipe)
	end
	return nil
end

-- What the bar shows at the open profession window: { prof, slug, skill,
-- max (the rank's cap), target (300), ticks = { { at, rank } }, lines (the
-- next step, then up to three more stretches), ended (what to say when the
-- path has nothing left) }; nil without a path.
function K.Progress()
	local name, skill, max = openProfession()
	local L = ns.Leveling
	if not (name and skill and L and L.Path and L.Rows) then return nil end
	local ok, path, slug = pcall(L.Path, name)
	if not (ok and type(path) == "table" and type(path.steps) == "table") then return nil end
	max = tonumber(max) or skill
	local target = tonumber(path.target) or 300
	if target <= 0 then target = 300 end
	local okRows, rows = pcall(L.Rows, path, skill, max, slug)
	if not (okRows and type(rows) == "table") then return nil end
	local out = { prof = name, slug = slug, skill = skill, max = max, target = target, own = path.own and true or nil, path = path, rows = rows, ticks = {}, lines = {} }
	-- The ticks: each stretch's end, and where each rank is needed (the cap
	-- before it), one a point; a rank's wins.
	local at = {}
	for _, r in ipairs(rows) do
		local x, rank
		if r.kind == "c" then x = tonumber(r.to) elseif r.kind == "r" then x, rank = tonumber(r.step.a) or max, true end
		if x and (at[x] == nil or rank) then
			if at[x] == nil then out.ticks[#out.ticks + 1] = { at = x } end
			at[x] = rank or false
		end
	end
	for _, t in ipairs(out.ticks) do t.rank = at[t.at] or nil end
	-- The next step as the path's step has it (Crafting.lua C.PathStep): a
	-- rank due, a tool, or a stretch; a rank not due yet is no step.
	local start
	for k, r in ipairs(rows) do
		if (r.kind == "r" and r.due) or r.kind == "t" or r.kind == "c" then start = k break end
	end
	for k = start or (#rows + 1), #rows do
		if #out.lines > NEXT_LINES then break end
		local line = K.StretchLine(rows[k], slug, #out.lines == 0)
		if line then out.lines[#out.lines + 1] = line end
	end
	-- The next step's line says what stands in front of the path right
	-- after it: the rank to learn, the recipe to learn, and where.
	local after = out.lines[2]
	local blocker = after and out.lines[1].kind ~= "rank" and K.BlockerText(after.row)
	if blocker then
		out.blocker = after
		out.lines[1].text = out.lines[1].text .. " · " .. AMBER .. blocker .. "|r"
	end
	if #out.lines == 0 then
		if skill >= target then
			out.ended = T("Sei arrivato.", "You are there.")
		elseif type(path.stop) == "string" and path.stop ~= "" then
			out.ended = ns.Plain(path.stop)
		elseif path.own then
			out.ended = T("Il percorso finisce qui.", "The path ends here.")
		else
			out.ended = T("Il percorso dell'app finisce qui: sincronizza per averne uno nuovo.", "The app's path ends here: sync for a new one.")
		end
	end
	out.next = out.lines[1]
	return out
end

-- The crafts of the open profession that pay most now, the best first: what
-- is left of the app's plan, then those Today works out (Terminal.lua
-- T.OwnCrafts), whose gold can be counted on and is there for the
-- materials. { spell, n, name, gold (the whole batch), cost (materials to
-- buy), plan }.
K.BEST = 5
function K.BestNow()
	local open = openProfession()
	local slug = open and ns.ProfessionSlug and ns.ProfessionSlug(open)
	local W, out, seen = ns.Terminal, {}, {}
	if not (slug and W and W.OwnCrafts and ns.db) then return out end
	local function here(prof) return prof and ns.ProfessionSlug(prof) == slug end
	for _, l in ipairs(ns.AppData() and ns.Lists().crafts or {}) do
		local sch = ns.db.schematics and ns.db.schematics[l.spell]
		local n, left = tonumber(l.n) or 0, ns.Session.StillToDo({ k = "craft", s = l.spell, n = l.n, g = 1 }) or 0
		local gold = left > 0 and n > 0 and (tonumber(l.profit) or 0) * left / n or 0
		if gold > 0 and sch and here(sch.prof) then
			seen[l.spell] = true
			out[#out + 1] = { spell = l.spell, n = left, name = ns.Plain(l.name or sch.name or ""), gold = gold, plan = true }
		end
	end
	for _, e in ipairs(W.OwnCrafts()) do
		if here(e.prof) and not seen[e.spell] and not e.later and not e.doubt and e.profit > 0 and #out < K.BEST then
			out[#out + 1] = { spell = e.spell, n = e.n, name = e.name, gold = e.profit, cost = e.cost }
		end
	end
	return out
end

-- Worked out in the frames after the window opens or what it rests on
-- moves (Home.lua H.Ready), then drawn: the line comes a moment after the
-- bar. Kept for the profession it was worked out at.
local function bestSoon()
	local H = ns.Home
	if K.bestWaits or not (H and H.Ready and ns.Later) or ns.InCombat() then return end
	K.bestWaits = true
	ns.Later("best", function(pause)
		K.bestWaits = nil
		if not K.OnScreen() then return end
		local from = H.Ready(pause, true)
		pause(true)
		if not K.OnScreen() then return end
		ns.Holding(from, function() K.best, K.bestAt = K.BestNow(), (openProfession()) end)
		pause(true)
		K.RefreshBar()
	end, true)
end

-- The bar's line of it: «Rende di più adesso: 5 × Enchanted Leather · +1g
-- 20s». nil with nothing that pays.
local function bestLine()
	local best = K.best and K.bestAt == openProfession() and K.best or nil
	local e = best and best[1]
	if not e then return nil end
	local text = string.format(T("%sRende di più adesso:|r %s · %s", "%sPays most now:|r %s · %s"), N.HEX.green, string.format("%d × %s", e.n, e.name), (N.Figure(e.gold, "gain")) or "")
	if (tonumber(e.cost) or 0) > 0 then text = text .. GREY .. string.format(T(" · materiali da comprare %s", " · materials to buy %s"), ns.Coins(e.cost)) .. "|r" end
	return { kind = "best", spell = e.spell, n = e.n, best = best, text = text }
end

-- Who teaches what a line says to learn, or sells it, as a place with a
-- position; nil otherwise.
local function whereTo(line)
	local L, P = ns.Leveling, K.progress
	local slug = P and P.slug
	local spot
	if line.kind == "rank" then spot = L.RankPlace(slug, line.row and line.row.step)
	elseif line.kind == "learn" then spot = L.LearnPlace(line.learn or line.row, slug) end
	return spot and (tonumber(spot.map) or 0) > 0 and spot or nil
end

-- A line's click: its recipe picked in the game's list (said, where no
-- more are picked: K.MayPick); a rank says where it is learned. What is to
-- learn from somebody known: on the map too, or TomTom's arrow
-- (Places.lua P.Go), without opening the map over the window.
function K.PickLine(line)
	if type(line) ~= "table" then return nil end
	if line.kind == "best" then return ns.Home.OpenRecipe(line.spell, line.n) and "picked" or "said" end
	local spot = ns.Places and whereTo(line)
	if spot then ns.Places.Go(spot) end
	if line.kind == "rank" then
		local s = line.row and line.row.step
		local where = type(s) == "table" and type(s.t) == "table" and s.t[2]
		ns.Flash(ns.Plain(tostring(where or K.RankText(line.row) or "")))
		return "rank"
	end
	if not line.spell then return nil end
	local how
	if line.kind == "learn" and ns.Leveling and ns.Leveling.LearnFirst then
		how = ns.Leveling.LearnFirst(line.learn or line.row, K.progress and K.progress.slug)
		if how then ns.Flash(how) end
	end
	if K.Pick(line.spell) then return "picked" end
	if how then return "said" end
	if not K.MayPick() or line.kind == "learn" then
		ns.Flash(string.format(T("Prossimo: %s.", "Next: %s."), ns.Plain(ns.Leveling and ns.Leveling.Name(line.row.step) or tostring(line.spell))))
		return "said"
	end
	return nil
end

-- The hover of a line: what the path says of the stretch; on the next
-- step also the longer horizons (the rest of the rank against the gold,
-- the rest of the path to 300); what a click does.
local function lineTooltip(owner)
	local line = owner.line
	local L = ns.Leveling
	if not (line and GameTooltip and L) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	local c = N.COLORS.gold
	if line.kind == "best" then
		GameTooltip:AddLine(T("Cosa rende di più adesso in questa professione", "What pays most now in this profession"), c[1], c[2], c[3], true)
		for _, e in ipairs(line.best) do
			GameTooltip:AddDoubleLine(string.format("%d × %s", e.n, e.name), (N.Figure(e.gold, "gain")) or "", 1, 1, 1, 0.4, 0.86, 0.5)
		end
		GameTooltip:AddLine(T("Il guadagno di tutte le creazioni dette, tolti i materiali e il taglio della casa d'aste: quante se ne vendono davvero.", "The gain of all the crafts said, less the materials and the auction house's cut: as many as really sell."), 0.62, 0.62, 0.62, true)
		GameTooltip:AddLine(T("Clic: la sceglie nell'elenco, con quante crearne.", "Click: picks it in the list, with how many to craft."), 0.62, 0.62, 0.62, true)
		GameTooltip:Show()
		return
	end
	GameTooltip:AddLine(line.text, c[1], c[2], c[3], true)
	local P = K.progress
	for _, l in ipairs(line.row and L.Explain and L.Explain(line.row, P and P.skill, P and P.slug, P and P.path) or {}) do GameTooltip:AddLine(l, 1, 1, 1, true) end
	if line == (P and P.next) and L.HorizonLines and P.rows then
		for _, l in ipairs(L.HorizonLines(P.rows, P.skill, prices())) do GameTooltip:AddLine(l, 0.62, 0.62, 0.62, true) end
	end
	local spot = ns.Places and whereTo(line)
	if spot then GameTooltip:AddLine(ns.Places.Hint(spot), 0.62, 0.62, 0.62, true) end
	if line.spell then
		GameTooltip:AddLine(T("Clic: la scegli nell'elenco del gioco.", "Click: picks it in the game's list."), 0.62, 0.62, 0.62, true)
	end
	GameTooltip:Show()
end

-- The hover of the bar: where the skill stands, what the ticks are.
local function barTooltip(owner)
	local P = K.progress
	if not (P and GameTooltip) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	local c = N.COLORS.gold
	GameTooltip:AddLine(string.format(T("%s: abilità %d, al massimo %d con il tuo rango; il percorso va fino a %d.", "%s: skill %d, at most %d with your rank; the path goes to %d."),
		ns.Plain(tostring(P.prof)), P.skill, P.max, P.target), c[1], c[2], c[3], true)
	GameTooltip:AddLine(T("Le tacche: dove finisce ogni tratto del percorso; in oro, i ranghi.", "The ticks: where each stretch of the path ends; in gold, the ranks."), 0.62, 0.62, 0.62, true)
	if ns.Leveling and ns.Leveling.HorizonLines and P.rows then
		for _, l in ipairs(ns.Leveling.HorizonLines(P.rows, P.skill, prices())) do GameTooltip:AddLine(l, 1, 1, 1, true) end
	end
	GameTooltip:Show()
end

local function newLine(bar)
	local b = CreateFrame("Button", nil, bar)
	b:SetHeight(LINE_H)
	b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.text:SetPoint("LEFT", b, "LEFT", 0, 0)
	b.text:SetPoint("RIGHT", b, "RIGHT", 0, 0)
	b.text:SetJustifyH("LEFT")
	if b.text.SetWordWrap then b.text:SetWordWrap(false) end
	b:SetScript("OnClick", function(self) ns.Safe(K.PickLine, self.line) end)
	b:SetScript("OnEnter", function(self) ns.Safe(lineTooltip, self) end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	return b
end

local function setToggle(button, open)
	local face = open and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up"
	if button.SetNormalTexture then button:SetNormalTexture(face) end
	if button.SetPushedTexture then button:SetPushedTexture(open and "Interface\\Buttons\\UI-MinusButton-Down" or "Interface\\Buttons\\UI-PlusButton-Down") end
	button.open = open
end

local WHITE8 = "Interface\\Buttons\\WHITE8X8"

-- The bar, made once.
function K.BuildBar()
	if K.bar then return K.bar end
	local p, f = page(), ProfessionsFrame
	if not p then return nil end
	local bar = CreateFrame("Frame", "AzerothCapitalPathBar", p, BackdropTemplateMixin and "BackdropTemplate" or nil)
	bar:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 58, 4)
	bar:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", -6, 4)
	bar:SetHeight(ROOM * 2 + BAR_H + 3 + LINE_H)
	if bar.SetBackdrop then
		bar:SetBackdrop({ bgFile = WHITE8, edgeFile = WHITE8, edgeSize = 1 })
		bar:SetBackdropColor(0.06, 0.05, 0.04, 0.92)
		bar:SetBackdropBorderColor(0.85, 0.72, 0.4, 0.6)
	end
	-- The track: hovered for what it shows.
	local track = CreateFrame("Button", nil, bar)
	track:SetPoint("TOPLEFT", bar, "TOPLEFT", 6, -ROOM - 1)
	track:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -86, -ROOM - 1)
	track:SetHeight(BAR_H)
	track.bg = track:CreateTexture(nil, "BACKGROUND")
	track.bg:SetAllPoints(track)
	track.bg:SetColorTexture(0.15, 0.13, 0.1, 1)
	-- What the rank lets you reach now, lighter; what you have, gold; the
	-- stretch you are on, gold faded.
	track.reach = track:CreateTexture(nil, "BORDER")
	track.reach:SetColorTexture(0.3, 0.27, 0.21, 1)
	track.ahead = track:CreateTexture(nil, "ARTWORK")
	track.ahead:SetColorTexture(0.85, 0.72, 0.4, 0.35)
	track.fill = track:CreateTexture(nil, "ARTWORK", nil, 1)
	track.fill:SetColorTexture(0.85, 0.72, 0.4, 1)
	track.ticks = {}
	track:SetScript("OnEnter", function(self) ns.Safe(barTooltip, self) end)
	track:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	-- The ticks stand at a share of the track's width: laid out again when
	-- the game gives it its width (the first opening) or changes it.
	track:SetScript("OnSizeChanged", function() if K.progress then ns.Safe(K.RefreshBar) end end)
	bar.track = track
	bar.count = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.count:SetPoint("LEFT", track, "RIGHT", 6, 0)
	-- The toggle: the next stretches shown or not, remembered.
	local toggle = CreateFrame("Button", nil, bar)
	toggle:SetSize(14, 14)
	toggle:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -4, -ROOM + 2)
	if toggle.SetHighlightTexture then toggle:SetHighlightTexture("Interface\\Buttons\\UI-PlusButton-Hilight", "ADD") end
	toggle:SetScript("OnClick", function(self)
		ns.db.settings.pathBarOpen = (not self.open) and true or nil
		ns.Safe(K.RefreshBar)
	end)
	toggle:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(self.open and T("Nascondi i prossimi tratti", "Hide the next stretches") or T("Mostra i prossimi tratti", "Show the next stretches"), 1, 1, 1)
		GameTooltip:Show()
	end)
	toggle:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	bar.toggle = toggle
	-- «Portami a 300» / «Smetti di seguire» (Follow.lua), at the end of the
	-- next step's line.
	local follow = CreateFrame("Button", nil, bar)
	follow:SetSize(FOLLOW_W, LINE_H)
	follow.text = follow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	follow.text:SetPoint("RIGHT", follow, "RIGHT", 0, 0)
	follow.text:SetJustifyH("RIGHT")
	follow:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -6, -ROOM - 1 - BAR_H - 3)
	follow:SetScript("OnClick", function(self) if ns.Follow and self.slug then ns.Safe(ns.Follow.Toggle, self.slug) end end)
	follow:SetScript("OnEnter", function(self)
		if not (GameTooltip and ns.Follow) then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		for i, l in ipairs(ns.Follow.Tip(self.slug)) do
			if i == 1 then GameTooltip:AddLine(l, 0.85, 0.72, 0.4) else GameTooltip:AddLine(l, 1, 1, 1, true) end
		end
		GameTooltip:Show()
	end)
	follow:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	follow:Hide()
	bar.follow = follow
	bar.lines = {}
	K.bar = bar
	return bar
end

-- A texture from `from` to `to` along the track (skill points over
-- `target`); hidden when it has no width.
local function span(track, tex, from, to, target, width)
	from, to = math.max(0, from), math.min(target, to)
	if to <= from then tex:Hide() return end
	tex:ClearAllPoints()
	tex:SetPoint("TOPLEFT", track, "TOPLEFT", math.floor(from / target * width + 0.5), 0)
	tex:SetPoint("BOTTOMLEFT", track, "BOTTOMLEFT", math.floor(from / target * width + 0.5), 0)
	tex:SetWidth(math.max(1, math.floor((to - from) / target * width + 0.5)))
	tex:Show()
end

-- The track and what goes with it: shown with a path, away without one.
local function pathParts(bar, on)
	for _, part in ipairs({ bar.track, bar.count, bar.toggle, bar.follow, }) do
		if on then part:Show() else part:Hide() end
	end
end

-- The bar as the path stands now, with what pays most under it. Returns
-- what it shows of the path (K.Progress), or nil without one: the bar is
-- then the other line alone, or hidden (nothing that pays, the window
-- closed).
function K.RefreshBar()
	local bar = K.bar
	if not bar then return nil end
	local open = ProfessionsFrame and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown()
	local P = open and K.Progress() or nil
	K.progress = P
	-- (Without a path in hand: the one recipe that pays the most now.)
	local best = open and not P and bestLine() or nil
	if not (P or best) then bar:Hide() return nil end
	local track = bar.track
	pathParts(bar, P ~= nil)
	if not P then
		local b = bar.lines[1] or newLine(bar)
		bar.lines[1] = b
		b.line = best
		b.text:SetText(best.text)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", bar, "TOPLEFT", 6, -ROOM)
		b:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
		b:Show()
		for k = 2, #bar.lines do bar.lines[k].line = nil bar.lines[k]:Hide() end
		bar:SetHeight(ROOM * 2 + LINE_H)
		bar:Show()
		return nil
	end
	local width = tonumber(track.GetWidth and track:GetWidth()) or 0
	if width <= 0 then width = 600 end
	local target = P.target
	span(track, track.reach, 0, P.max, target, width)
	span(track, track.fill, 0, P.skill, target, width)
	local nextRow = P.next and P.next.row
	local upTo = nextRow and nextRow.kind == "c" and tonumber(nextRow.to) or nil
	if upTo then span(track, track.ahead, P.skill, upTo, target, width) else track.ahead:Hide() end
	-- The ticks: each stretch's end, the ranks' in gold and taller.
	local n = 0
	for _, t in ipairs(P.ticks) do
		if t.at > 0 and t.at < target then
			n = n + 1
			local tex = track.ticks[n]
			if not tex then
				tex = track:CreateTexture(nil, "OVERLAY")
				track.ticks[n] = tex
			end
			tex:ClearAllPoints()
			local x = math.floor(t.at / target * width + 0.5)
			if t.rank then
				tex:SetColorTexture(0.85, 0.72, 0.4, 1)
				tex:SetSize(2, BAR_H + 4)
			else
				tex:SetColorTexture(0.62, 0.62, 0.62, 0.9)
				tex:SetSize(1, BAR_H)
			end
			tex:SetPoint("CENTER", track, "LEFT", x, 0)
			tex:Show()
		end
	end
	for k = n + 1, #track.ticks do track.ticks[k]:Hide() end
	bar.count:SetText(string.format("%d / %d", P.skill, target))
	-- The lines: the next step, and with the toggle the next stretches.
	local wanted = ns.db.settings.pathBarOpen and #P.lines or math.min(1, #P.lines)
	local shownLines = 0
	local texts = {}
	if #P.lines == 0 then texts[1] = { text = GREY .. tostring(P.ended or "") .. "|r" } end
	for k = 1, wanted do texts[#texts + 1] = P.lines[k] end
	local above = track
	local F = ns.Follow
	local follows = F and P.slug and (F.IsPath(P.slug) or #P.lines > 0 and F.CanPath(P.slug)) or false
	bar.follow.slug = follows and P.slug or nil
	if follows then
		bar.follow.text:SetText(GOLD .. F.Label(P.slug) .. "|r")
		bar.follow:Show()
	else
		bar.follow:Hide()
	end
	for k, line in ipairs(texts) do
		local b = bar.lines[k] or newLine(bar)
		bar.lines[k] = b
		b.line = line.kind and line or nil
		b.text:SetText(line.text)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -(k == 1 and 3 or 0))
		b:SetPoint("RIGHT", bar, "RIGHT", (follows and k == 1) and -(FOLLOW_W + 12) or -6, 0)
		b:Show()
		above, shownLines = b, k
	end
	for k = shownLines + 1, #bar.lines do bar.lines[k].line = nil bar.lines[k]:Hide() end
	bar:SetHeight(ROOM * 2 + BAR_H + 3 + LINE_H * math.max(1, shownLines))
	setToggle(bar.toggle, ns.db.settings.pathBarOpen and true or false)
	if #P.lines > 1 then bar.toggle:Show() else bar.toggle:Hide() end
	bar:Show()
	return P
end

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
		-- A scan ending while the window is open draws the labels again.
		K.BuildWatch()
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
	N.Try("craft:buy", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "ProfessionsFrame.CraftingPage.SchematicForm", "table" }, { "ProfessionsFrame.CraftingPage.SchematicForm.GetRecipeInfo", "function" } })
		if missing then return false, missing end
		return K.BuyButton(page().SchematicForm) ~= nil, "CreateFrame"
	end)
	N.Try("craft:path", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "ProfessionsFrame.CraftingPage", "table" }, { "ProfessionsFrame.IsShown", "function" } })
		if missing then return false, missing end
		return K.BuildBar() ~= nil, "ProfessionsFrame.CraftingPage"
	end)
end

-- The labels and the bar follow the bags, the prices, the plan and the
-- skill, a moment after they move (never more than once a fifth of a
-- second).
function refreshAll()
	K.PaintList()
	if K.bar then
		K.RefreshBar()
		bestSoon()
	end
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

-- The auction house opening or closing, the gold and a purchase move the
-- button: what it can do, and its set.
local function refreshBuySoon()
	local p = page()
	if not (p and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown()) then return end
	local refresh = function() K.Detail(p, current(p)) end
	if ns.Debounce then ns.Debounce("craftbuy", 0.2, refresh) else ns.Safe(refresh) end
end
for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "PLAYER_MONEY", "COMMODITY_PURCHASE_SUCCEEDED", "AUCTION_HOUSE_PURCHASE_COMPLETED", "COMMODITY_SEARCH_RESULTS_UPDATED" }) do
	ns.On(event, refreshBuySoon)
end

-- Bags, prices, the plan and the skill move the labels, the count and the
-- bar.
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_ITEM_CRAFTED_RESULT", "SKILL_LINES_CHANGED", "NEW_RECIPE_LEARNED" }) do
	ns.On(event, function()
		local p = page()
		if p and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown() then
			K.Forget()
			paintSoon()
			refreshBuySoon()
			if ns.Debounce then ns.Debounce("craftnext", 0.6, function() ns.Safe(K.GoOn) end) end
		end
	end)
end

-- --------------------------------------------------- new prices, drawn again

local function windowShown()
	return page() ~= nil and type(ProfessionsFrame.IsShown) == "function" and ProfessionsFrame:IsShown() and true or false
end

-- Whether the window shows an item now: the product or a reagent of the
-- recipe picked, or of a row of the list in sight.
function K.Shows(itemID)
	itemID = tonumber(itemID)
	return itemID ~= nil and K.ShowsAny({ [itemID] = true })
end
-- The same of several items at once (`ids`: a set).
function K.ShowsAny(ids)
	if not windowShown() then return false end
	local db = ns.db
	local function uses(spell)
		local s = spell and db and ((db.schematics and db.schematics[spell]) or (db.unlearned and db.unlearned[spell]))
		if type(s) ~= "table" then return false end
		if ids[tonumber(s.out) or 0] then return true end
		for _, r in ipairs(type(s.r) == "table" and s.r or {}) do
			if type(r) == "table" and ids[tonumber(r[1]) or 0] then return true end
		end
		return false
	end
	if uses(current(page())) then return true end
	local found = false
	N.EachRow(listBox(), function(frame, elementData)
		if not found and uses(rowSpell(frame, elementData)) then found = true end
	end)
	return found
end

-- New prices for what the window shows: the labels and the pane worked
-- out again a moment after (once for answers that come together), only
-- while the window is open. True when they will be.
function K.PricesMoved()
	if not windowShown() then return false end
	K.Forget()
	paintSoon()
	refreshBuySoon()
	return true
end

-- A search's answer (the game's, the sell window's, Auctionator's, the
-- addon's own) for an item the window shows.
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
	if K.Shows(itemID) then K.PricesMoved() end
end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	if type(itemKey) == "table" and K.Shows(itemKey.itemID) then K.PricesMoved() end
end)

-- A browse's results (Scan.lua S.OnBrowse: the game's list, Auctionator's).
function K.PricesSeen(ids) return K.ShowsAny(ids) and K.PricesMoved() end

-- A scan that ended while the window is open (Scan.lua writes it whole,
-- its time with it): looked at once a second, by a frame of the window's
-- own, so only while it shows.
K.WATCH = 1
local function scanAt()
	local s = ns.Scan and ns.Scan.Last and ns.Scan.Last()
	return s and tonumber(s.at) or 0
end
function K.WatchScan(elapsed)
	K.waited = (K.waited or 0) + (tonumber(elapsed) or 0)
	if K.waited < K.WATCH then return false end
	K.waited = 0
	local at = scanAt()
	if K.scanAt == nil then K.scanAt = at return false end
	if at == K.scanAt then return false end
	K.scanAt = at
	return K.PricesMoved()
end

function K.BuildWatch()
	if K.watch then return K.watch end
	local f = type(ProfessionsFrame) == "table" and ProfessionsFrame or nil
	if not f then return nil end
	K.watch = CreateFrame("Frame", nil, f)
	K.watch:SetScript("OnUpdate", function(_, elapsed) ns.SafeLoop("craft:watch", K.WatchScan, elapsed) end)
	-- (The scan seen as the window opens is the one its labels are drawn
	-- with.)
	K.watch:SetScript("OnShow", function() K.scanAt, K.waited = scanAt(), 0 end)
	return K.watch
end
