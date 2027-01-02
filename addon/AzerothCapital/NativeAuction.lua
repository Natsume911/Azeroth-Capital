-- Azeroth Capital — the auction house, inside the game's own window
-- (Blizzard_AuctionHouseUI, read from the client's own UI source):
--
--   Buy    a slim strip over the window with the shopping list's lines as
--          chips ("Earthroot ×20 ≤ 15s"), the plan's by complete sets, a
--          craft's reagents together (Sets.lua): a craft the gold or the
--          listings cannot complete offers nothing, and the strip says
--          why in one line. A click runs the game's own search; on the
--          game's commodity buy page the quantity box gets what is left to
--          buy and the price ceiling, the craft and the rest of its set
--          show under the game's price. The game's Buy button buys; a
--          bought line leaves the strip (the ledger counts purchases from
--          any window). One recipe alone: the profession window's «Buy the
--          materials» (NativeCraft.lua) puts the strip on that recipe's
--          set («Per 5 × Elixir of …:», a chip back to the whole list), the
--          first reagent's buy page open.
--   Auctionator  with it installed, the chips give way to one button that
--          searches today's list in Auctionator's Shopping tab, filtered,
--          with the quantities and the most to pay (Auctionator.lua A.Shop):
--          the addon says what to buy, Auctionator's buttons buy it.
--   Sell   an item put in the game's sell window gets the seller's guard's
--          price and the length the duration advice picks, with one line
--          under the Post button saying why (Guard.lua), your last posts
--          of it on that line's hover; the quantity of the sell list
--          when the game's (the slot's stack) is larger, and under a
--          market reset that sells (Anomaly.lua) no more than a quarter
--          of a day's sales at the new price. The game's Post button
--          posts.
--   Keep   «Non proporlo più» under that line, or /ac keep: an item the
--          player keeps, never offered for sale again (the sell list, the
--          corners, the key) until /ac unkeep.
--   Bags   while the house is open, the bag slots holding the five items
--          worth the most gold of what the plan or the stock for the reset
--          says to sell today get a green corner (selling earns: the colour
--          of the tooltip's «Vendi a»; never a material or recipe of a
--          profession never read), numbered 1 to 5 in the order the key
--          puts them in the sell window; the game's right-click puts them
--          in the sell window.
--   After a post  once the game confirms it, the next of those goes in
--          the game's sell window, its price written: only the game's
--          Post click is left.
--   Undercut  on the game's Auctions tab, your undercut auctions get a
--          label that says what to do: red «Annulla» when a cancel and a
--          new post pay, amber «Aspetta» when they do not (AuctionQueue.lua
--          Q.Hold: the floor, the units about to sell), with the price
--          under yours and who asks it (the game's own window names every
--          seller), and why on the row's hover; your other characters are
--          never counted as undercutting you, and gear with a random suffix
--          is compared with its own suffix only. Cancelling is the game's
--          button, or the one beside it that names the next to cancel
--          (Cancel.lua): one click, one auction.
--   Key    the Next step key serves the side of the window you are on:
--          the sell views sell first, the buy views buy first; on
--          Auctionator's Selling or Cancelling tab it stays there and says
--          the next item to sell, how many and at what price, for
--          Auctionator's own sale box.
--
-- Searching is a normal query; nothing here buys, posts or cancels.

local _, ns = ...
local N = ns.Native
local A = { chips = {} }
ns.NativeAuction = A

local function T(it, en) return ns.T(it, en) end
local WHITE8 = "Interface\\Buttons\\WHITE8X8"
-- The colour code of the game's windows (Native.lua).
local RED, GREEN, AMBER = N.COLORS.red, N.COLORS.green, N.COLORS.amber

-- What the addon adds to a game frame is kept beside it, never in it:
-- weak tables keyed by the frame (the price written, the corner, a label).
local function weak() return setmetatable({}, { __mode = "k" }) end
local written, setAt, corners, labels, ceilings, reasons, hovered = weak(), weak(), weak(), weak(), weak(), weak(), weak()
-- The place in the sell order written on a green corner.
local numbers = weak()
-- A chip of the strip's own: what its click does and what its hover says.
local actions, tips = weak(), weak()

local WAIT = { "si aggancia quando apri la casa d'aste", "attaches when the auction house opens" }
N.Define("auction:chips", { "Asta: lista della spesa sopra la ricerca", "Auction: the shopping list over the search" }, WAIT)
N.Define("auction:itembuy", { "Asta: prezzo massimo quando compri un oggetto singolo", "Auction: most to pay when buying a single item" }, WAIT)
N.Define("auction:buy", { "Asta: quantità e prezzo massimo quando compri", "Auction: quantity and most to pay when buying" }, WAIT)
N.Define("auction:sell", { "Asta: prezzo scritto quando vendi", "Auction: the price written when selling" }, WAIT)
N.Define("auction:bags", { "Asta: angolo verde su cosa vendere", "Auction: green corner on what to sell" }, { "si aggancia al login", "attaches at login" })
N.Define("auction:undercut", { "Asta: chi vende sotto di te, nella scheda Aste", "Auction: undercut auctions in the Auctions tab" }, WAIT)

local function soon(key, f, delay)
	if ns.Debounce then ns.Debounce(key, delay or 0.1, f) else ns.Safe(f) end
end

local function later(f, delay)
	if C_Timer and C_Timer.After then C_Timer.After(delay or 0, function() ns.Safe(f) end) else ns.Safe(f) end
end

local function notLoaded()
	if type(AuctionHouseFrame) ~= "table" then
		return T("la casa d'aste non è ancora caricata (il gioco la carica alla prima apertura)", "the auction house is not loaded yet (the game loads it when first opened)")
	end
	return nil
end

-- ------------------------------------------------------------------ chips

-- The lines still to buy at this house: the plan's complete sets
-- (Auctionator's list or not), the path's, the bargains, the trades to
-- carry. { i, name, need, max, kind }; second value: the sets (Sets.lua).
function A.AllLines()
	local Q = ns.Queue
	local out = {}
	if not (Q and Q.BuyList) then return out end
	local list, sets = Q.BuyList()
	for _, e in ipairs(list) do
		if (tonumber(e.need) or 0) > 0 and (tonumber(e.max) or 0) > 0 then out[#out + 1] = e end
	end
	return out, sets
end

-- The recipe the strip serves alone, from the profession window's «Buy the
-- materials» (NativeCraft.lua): { spell, crafts, opts (the path's
-- ceilings), from ("plan", "path", "chosen"…) }; nil: the whole list.
A.recipe = nil

-- A recipe's complete sets as they stand (Sets.lua S.ForRecipe), each line
-- tagged with what it is for: the plan's, the path's, none for a count of
-- the player's own. Worked out once while nothing it reads moves (the
-- stamp, ns.Fresh: the bags, the gold, the scan, a search's answer, the
-- purchases), for that recipe, count and ceilings: the strip, the buy page
-- and the key ask for it many times a search. A few kept at most (the
-- strip's recipe and the one remembered). The value is shared: read it,
-- never change it.
local recipeSets, recipeKept = {}, 0
function A.RecipeSet(rec)
	local S = ns.Sets
	if not (type(rec) == "table" and S and S.ForRecipe) then return nil end
	-- (A profession followed: its step, Follow.lua.)
	if rec.follow then return ns.Follow and ns.Follow.PathSet() end
	local opts = type(rec.opts) == "table" and rec.opts or {}
	local function keyOf(x, o) return string.format("%s:%s:%s:%s:%s", tostring(x.spell), tostring(x.crafts), tostring(x.from), tostring(o.ceilings), tostring(o.vendor)) end
	local key = keyOf(rec, opts)
	-- (The shopping list of several recipes: S.ForRecipes.)
	local several = type(rec.recipes) == "table" and rec.recipes or nil
	if several then
		local keys = {}
		for i, x in ipairs(several) do keys[i] = keyOf(x, x.opts or {}) end
		key = table.concat(keys, "|")
	end
	local m = recipeSets[key]
	if m and ns.Fresh(m.stamp, m.at) then return m.value end
	local stamp = ns.Stamp()
	local r, at
	if several then r, at = ns.Dated(S.ForRecipes, several) else r, at = ns.Dated(S.ForRecipe, rec.spell, rec.crafts, rec.opts) end
	local purpose = (rec.from == "plan" and "plan") or (rec.from == "path" and "path") or "own"
	for _, e in ipairs(r and r.lines or {}) do e.purpose = purpose end
	if not m then
		recipeKept = recipeKept + 1
		if recipeKept > 4 then recipeSets, recipeKept = {}, 1 end
	end
	recipeSets[key] = { stamp = stamp, at = at, value = r }
	return r
end

-- The lines the strip, the buy page and the key serve: the recipe's set
-- when the strip is on one recipe, else the whole list (A.AllLines).
-- Second value: the sets they come from.
function A.Lines()
	if A.recipe then
		local r = A.RecipeSet(A.recipe)
		local out = {}
		for _, e in ipairs(r and r.lines or {}) do
			if (tonumber(e.need) or 0) > 0 and (tonumber(e.max) or 0) > 0 then out[#out + 1] = e end
		end
		return out, r
	end
	return A.AllLines()
end

-- The lines to buy as the list over the search has them; away from the
-- auction house, before the path's next step has put its shopping there
-- (it does when the house opens), what it will put: the same count as the
-- Next step's. Second value: the sets they come from.
function A.ToBuy()
	local lines, sets = A.AllLines()
	local L = ns.Leveling
	if #lines > 0 or not (L and L.ShoppingLeft and L.NextShopping and L.StepLines) then return lines, sets end
	if (L.ShoppingLeft()) <= 0 then return lines, sets end
	local s = L.NextShopping()
	for _, e in ipairs(s and (L.WithinGold(L.StepLines(s), sets and sets.left or 0)) or {}) do
		lines[#lines + 1] = { kind = "shop", level = true, i = e.i, need = e.n, max = e.max, recipe = e.recipe or nil, cv = e.cv,
			name = ns.Plain(e.name or "") .. (e.recipe and T(" (da imparare)", " (to learn)") or "") }
	end
	return lines, sets
end

-- What was added to a frame (for the self-test and the tests).
function A.Added(frame)
	return { written = written[frame], corner = corners[frame], number = numbers[frame], label = labels[frame], ceiling = ceilings[frame] }
end

function A.Line(itemID)
	if not itemID then return nil end
	for _, e in ipairs(A.Lines()) do
		if e.i == itemID then return e end
	end
	return nil
end

-- What a line to buy is for: "plan" (the day's plan: to earn), "path"
-- (the path to 300), "deal" (a bargain to sell again), "disenchant" (gear
-- to disenchant), "carry" (to sell at another auction house), "reset"
-- (the stock for the reset), "raid" (what your raid nights use), "favor"
-- (a crate to fill, a writ to hand in).
function A.Purpose(e)
	if type(e) ~= "table" then return nil end
	-- A line of one recipe's set (A.RecipeSet) says it.
	if e.purpose then return e.purpose end
	if e.kind == "deal" and e.de then return "disenchant" end
	if e.kind == "deal" then return "deal" end
	if e.kind == "carry" then return "carry" end
	if e.kind == "raid" or e.kind == "favor" then return e.kind end
	if e.level and not e.set then return "path" end
	-- A line of the plan's sets bought only for crafts of the stock for the
	-- reset.
	local d = ns.AppData()
	local reset = {}
	for _, l in ipairs(d and type(d.reset) == "table" and type(d.reset.lines) == "table" and d.reset.lines or {}) do
		if tonumber(l.spell) then reset[tonumber(l.spell)] = true end
	end
	local uses = type(e.uses) == "table" and e.uses or {}
	if #uses > 0 then
		local all = true
		for _, u in ipairs(uses) do
			local spell = type(u) == "table" and type(u.batch) == "table" and tonumber(u.batch.spell)
			if not (spell and reset[spell]) then all = false end
		end
		if all then return "reset" end
	end
	return "plan"
end

-- The purpose as a short coloured tag (the same words and colours as the
-- desktop app's).
A.PURPOSES = {
	plan = { "|cff66db80", "per guadagnare", "to earn" },
	path = { "|cffd9b866", "per salire", "to level" },
	deal = { "|cff6fb8ff", "occasione", "bargain" },
	disenchant = { "|cff4fd6c8", "disincanto", "disenchant" },
	carry = { "|cffc79bff", "tra case", "between houses" },
	reset = { "|cffff9030", "per il reset", "for the reset" },
	raid = { "|cffff8fb0", "per i tuoi raid", "for your raids" },
	favor = { "|cff7fd6c2", "casse e commesse", "crates and writs" },
}
function A.PurposeTag(e)
	local p = A.PURPOSES[A.Purpose(e) or ""]
	if not p then return "" end
	return p[1] .. T(p[2], p[3]) .. "|r"
end

function A.ChipText(e)
	local tag = A.PurposeTag(e)
	return string.format("%s ×%d max %s", tostring(e.name or ("#" .. tostring(e.i))), e.need, ns.Coins(e.max)) .. (tag ~= "" and (" · " .. tag) or "")
end

-- On the strip itself the purpose is a coloured dot (its word is in the
-- chip's tooltip and on the buy page): the words would leave room for two
-- chips only.
function A.ChipLabel(e)
	local p = A.PURPOSES[A.Purpose(e) or ""]
	local dot = p and (p[1] .. "•|r ") or ""
	return dot .. string.format("%s ×%d max %s", tostring(e.name or ("#" .. tostring(e.i))), e.need, ns.Coins(e.max))
end

-- The shopping list's lines in a tooltip: the first A.HOVER, then how many
-- more there are (47 of them covered the screen; /ac shop lists them all).
A.HOVER = 10
local function listLines(tt, lines)
	for k, e in ipairs(lines) do
		if k > A.HOVER then
			tt:AddLine(string.format(T("+%d altre", "+%d more"), #lines - A.HOVER) .. " · /ac shop", 0.6, 0.6, 0.6)
			break
		end
		tt:AddLine(A.ChipText(e), 1, 1, 1)
	end
end

local function chipTooltip(self)
	local e = self.entry
	-- A chip of its own (the way back, the remembered recipe, Auctionator's
	-- button) writes its own.
	if GameTooltip and tips[self] then
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		tips[self](GameTooltip)
		GameTooltip:Show()
		return
	end
	if not (GameTooltip and (e or self.rest)) then return end
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	if self.rest then
		GameTooltip:AddLine(T("Altre righe da comprare", "More lines to buy"), 0.85, 0.72, 0.4)
		listLines(GameTooltip, self.rest)
		GameTooltip:AddLine(T("Il tasto del Prossimo passo le cerca una dopo l'altra.", "The Next step key searches them one after another."), 0.6, 0.6, 0.6, true)
	else
		GameTooltip:AddLine(tostring(e.name), 0.85, 0.72, 0.4)
		local purpose = A.PurposeTag(e)
		if purpose ~= "" then GameTooltip:AddLine(purpose) end
		if e.set and ns.Sets then
			-- What it is for and the rest of the set; all of it on Shift.
			local shift = IsShiftKeyDown and IsShiftKeyDown() and true or false
			GameTooltip:AddLine(ns.Sets.BuyText(e, shift), 1, 1, 1, true)
			GameTooltip:AddLine(string.format(T("A non più di %s l'uno.", "At no more than %s each."), ns.Coins(e.max)), 0.75, 0.75, 0.75, true)
			local other = ns.Alts and ns.Alts.BuyHint(e)
			if other then GameTooltip:AddLine(other .. ".", AMBER[1], AMBER[2], AMBER[3], true) end
			if shift and A.sets then GameTooltip:AddLine(ns.Sets.GoldText(A.sets), 0.6, 0.6, 0.6, true) end
			GameTooltip:AddLine(T("Clic: la cerca. Sulla pagina del gioco la quantità è già scritta; compri col pulsante Compra.", "Click: searches it. On the game's page the quantity is already written; you buy with its Buy button."), 0.6, 0.6, 0.6, true)
			if ns.Never then GameTooltip:AddLine(ns.Never.Hint(), 0.6, 0.6, 0.6, true) end
			GameTooltip:Show()
			return
		end
		GameTooltip:AddLine(string.format(T("Ne mancano %d, a non più di %s l'uno.", "%d still to buy, at no more than %s each."), e.need, ns.Coins(e.max)), 1, 1, 1, true)
		-- Another of the player's characters holds it already (Alts.lua).
		local other = ns.Alts and ns.Alts.BuyHint(e)
		if other then GameTooltip:AddLine(other .. ".", AMBER[1], AMBER[2], AMBER[3], true) end
		-- An essence bought as the other one of its tier: what to do with it.
		local convert = ns.Sets and ns.Sets.ConvertText(e)
		if convert then GameTooltip:AddLine(convert, 0.85, 0.72, 0.4, true) end
		local why = (e.kind == "deal" and e.de and ns.Disenchant and string.format(T("Da disincantare: %s.", "To disenchant: %s."), (ns.Disenchant.AverageText(e))))
			or (e.kind == "deal" and T("Un'occasione: rivendila.", "A bargain: sell it again."))
			or (e.kind == "carry" and T("Da rivendere all'altra casa d'aste.", "To sell at the other auction house."))
			or ((e.kind == "raid" or e.kind == "favor") and e.why)
			or (e.level and T("Per salire di professione.", "To level the profession."))
			or T("Per il piano di oggi.", "For today's plan.")
		GameTooltip:AddLine(why, 0.75, 0.75, 0.75, true)
		-- Where its market price stands, and whether it lasts (Why.lua).
		for _, l in ipairs((e.kind == "deal" or e.kind == "carry") and ns.Why and ns.Why.Lines(e.i) or {}) do GameTooltip:AddLine(l, 0.75, 0.75, 0.75, true) end
		local crowd = e.kind == "deal" and ns.Why and ns.Why.Risk(e)
		if crowd then GameTooltip:AddLine(crowd, 0.85, 0.72, 0.4, true) end
		local proof = e.kind == "deal" and ns.Proof and ns.Proof.Text(e)
		if proof then GameTooltip:AddLine(proof, 0.75, 0.75, 0.75, true) end
		-- A line of the path: the step it is for; with Shift the longer
		-- horizons (the rank's cost, the rest of the path to 300).
		if e.level and A.horizon then
			GameTooltip:AddLine(tostring(A.why), 0.85, 0.72, 0.4, true)
			if IsShiftKeyDown and IsShiftKeyDown() then
				for _, l in ipairs(A.horizon) do GameTooltip:AddLine(l, 0.6, 0.6, 0.6, true) end
			end
		end
		GameTooltip:AddLine(T("Clic: la cerca. Sulla pagina del gioco la quantità è già scritta; compri col pulsante Compra.", "Click: searches it. On the game's page the quantity is already written; you buy with its Buy button."), 0.6, 0.6, 0.6, true)
	end
	if e and ns.Never then GameTooltip:AddLine(ns.Never.Hint(), 0.6, 0.6, 0.6, true) end
	GameTooltip:Show()
end

local function newChip(bar)
	local b = CreateFrame("Button", nil, bar, BackdropTemplateMixin and "BackdropTemplate" or nil)
	b:SetHeight(20)
	if b.SetBackdrop then
		b:SetBackdrop({ bgFile = WHITE8, edgeFile = WHITE8, edgeSize = 1 })
		b:SetBackdropColor(0.06, 0.05, 0.04, 0.92)
		b:SetBackdropBorderColor(0.85, 0.72, 0.4, 0.6)
	end
	b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.text:SetPoint("CENTER", b, "CENTER", 0, 0)
	-- A right click on a line's chip: the same as on its row in the
	-- terminal (its menu, with «Mai questo oggetto»; shift, its link).
	if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	b:SetScript("OnClick", function(self, button)
		local id = self.entry and tonumber(self.entry.i)
		local shift = IsShiftKeyDown and IsShiftKeyDown()
		if button == "RightButton" and not shift then
			if id and ns.Never then ns.Safe(ns.Never.Menu, id, self) end
		elseif id and shift and ns.Items and ns.Items.Click(id, nil, button) then
			return
		elseif self.entry then
			ns.Safe(A.Search, self.entry)
		elseif actions[self] then
			ns.Safe(actions[self])
		end
	end)
	b:SetScript("OnEnter", function(self) ns.Safe(chipTooltip, self) end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	return b
end

-- The strip: a child of the game's search bar (so it shows on the buy
-- pages only), along the top edge of the auction window.
function A.BuildStrip()
	if A.bar then return A.bar end
	local ah = AuctionHouseFrame
	local bar = CreateFrame("Frame", "AzerothCapitalShoppingChips", ah.SearchBar)
	bar:SetHeight(22)
	bar:SetPoint("BOTTOMLEFT", ah, "TOPLEFT", 58, 4)
	bar:SetPoint("BOTTOMRIGHT", ah, "TOPRIGHT", -6, 4)
	bar.label = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	bar.label:SetPoint("LEFT", bar, "LEFT", 0, 0)
	bar.label:SetText(T("Da comprare:", "To buy:"))
	bar.chips, bar.more = {}, false
	-- Why a planned craft offers nothing (no complete set), in one line:
	-- after the label when there are no chips, above them when there are.
	bar.why = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.why:SetTextColor(1, 0.76, 0.3)
	bar.why:Hide()
	-- Over the line, for its hover: the path's longer horizons (the rank's
	-- cost, the rest of the path to 300), said only there.
	bar.whyHover = CreateFrame("Button", nil, bar)
	bar.whyHover:SetAllPoints(bar.why)
	bar.whyHover:SetScript("OnEnter", function(self) ns.Safe(A.WhyTooltip, self) end)
	bar.whyHover:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	bar.whyHover:Hide()
	A.bar = bar
	return bar
end

-- The path's line over the strip: what the gold lacks when it does not pay
-- the next step (it decides what can be bought: Leveling.lua L.Capital),
-- else the next step alone («Prossimo: 42 × Pozione di Mana Minore, da 62
-- a 90»). Second value: the longer horizons for its hover. `sets`: the
-- buy list's (AuctionQueue.lua), whose `pathNote` says there is a path's
-- shopping on the list.
function A.PathLine(sets)
	local L = ns.Leveling
	local note = sets and sets.pathNote
	local slug = L and L.Sent and L.Sent()
	if not (note and slug and L.Current and L.NextText) then return note, nil end
	local cap = L.PathCapital and L.PathCapital(slug, sets)
	if cap and cap.short then return note, nil end
	local path, rows, skill = L.Current(slug)
	if not path then return note, nil end
	local text = L.NextText(L.NextRow(rows))
	if not text then return note, nil end
	return text, L.HorizonLines(rows, skill)
end

-- The hover of the path's line.
function A.WhyTooltip(owner)
	local lines = A.horizon
	if not (GameTooltip and type(lines) == "table" and #lines > 0) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	GameTooltip:AddLine(tostring(A.why or ""), 0.85, 0.72, 0.4, true)
	for _, l in ipairs(lines) do GameTooltip:AddLine(l, 1, 1, 1, true) end
	GameTooltip:Show()
end

local function width(fs, text)
	local w = fs and fs.GetStringWidth and tonumber((fs:GetStringWidth()))
	if w and w > 0 then return w end
	-- (Colour codes take no room.)
	return #(tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) * 6
end

-- The strip's chips of its own (the way back, the remembered recipe,
-- Auctionator's button), by key, each made once.
A.special = {}
local function special(bar, key)
	local b = A.special[key]
	if not b then
		b = newChip(bar)
		A.special[key] = b
	end
	b.entry, b.rest = false, false
	return b
end
local function hideSpecial(key)
	local b = A.special[key]
	if b then b:Hide() end
end

-- A chip with `text` laid at `x` on the strip. Returns where the next
-- one goes.
local function place(bar, b, text, x)
	b.text:SetText(text)
	local w = width(b.text, text) + 14
	b:SetWidth(w)
	b:ClearAllPoints()
	b:SetPoint("LEFT", bar, "LEFT", x, 0)
	b:Show()
	return x + w + 4
end

local GOLD = "|cffd9b866"

-- What a recipe's set is for, in a few words: «per 5 × Elixir of X», «per 3
-- ricette».
function A.RecipeFor(r)
	return string.format(T("per %s", "for %s"), ns.Sets.What(r))
end

-- The hover of a recipe's chip: the set's overview (NativeCraft.lua).
local function recipeTip(r, head)
	return function(tt)
		tt:AddLine(head, 0.85, 0.72, 0.4, true)
		local K = ns.NativeCraft
		for _, l in ipairs(K and K.Overview and K.Overview(r) or {}) do tt:AddLine(l[1], l[2], l[3], l[4], true) end
	end
end

-- The recipe the profession window's «Buy the materials» put on the strip,
-- or the one it remembered while the auction house was closed: with
-- Auctionator, its set searched in Auctionator's Shopping tab; without, the
-- strip on that recipe alone and its first reagent's buy page open.
function A.OpenRecipe(rec)
	if type(rec) ~= "table" then return nil end
	-- One recipe is served and forgotten; a list of several stays until it
	-- is bought in full, taken off, or a day old: bought in part, it is there
	-- at the next visit.
	local K = ns.NativeCraft
	if K and K.ForgetRemembered and not rec.recipes then K.ForgetRemembered() end
	-- (The list beside the window, on these materials alone: Basket.lua.)
	if ns.Basket and ns.Basket.On() and ns.Basket.Open(rec) then return "basket" end
	local Au = ns.Auctionator
	if Au and Au.CanShop() then
		local r = A.RecipeSet(rec)
		if not (r and #r.lines > 0) then return nil end
		local out = Au.Shop(r.lines, A.RecipeFor(r))
		-- (Refused: the strip on the recipe instead, to buy from.)
		if (out and out.ok) or Au.CanShop() then return "auctionator" end
	end
	return A.ShowRecipe(rec)
end

-- The strip on one recipe's set (nil: back to the whole list); its first
-- reagent's buy page opens with the quantity written.
function A.ShowRecipe(rec)
	A.recipe = type(rec) == "table" and rec or nil
	A.lastChip = nil
	A.RefreshChips()
	if not A.recipe then return "list" end
	local lines = A.Lines()
	if lines[1] then
		A.Search(lines[1])
		return "search"
	end
	return "recipe"
end

-- Today's list searched in Auctionator's Shopping tab (the strip's button,
-- the key's buy step once a visit, Today's step at the auction house).
-- The key's step counts as done once the search went through whole: a
-- line left out because the game had not loaded its name yet is searched
-- again at the next press; a search Auctionator refused brings the list
-- over the game's search back instead (Auctionator.lua A.CanShop).
function A.ShopToday(lines)
	local Au = ns.Auctionator
	if not (Au and Au.CanShop()) then return nil end
	lines = lines or A.AllLines()
	if #lines == 0 then return nil end
	local out = Au.Shop(lines, T("della lista di oggi", "of today's list"))
	A.shopped = (type(out) == "table" and out.ok and #(out.skipped or {}) == 0) or nil
	return out
end

-- Puts the lines on the strip, as many as fit, the rest behind "+N". With
-- Auctionator, one button instead of the chips; on one recipe, its set's
-- lines and a chip back to the whole list; the recipe remembered at the
-- profession window, first.
A.RefreshChips = ns.Steadily(function()
	-- The shopping list beside the window (Basket.lua) opens as soon as there
	-- is something to buy; while it is there the strip does not say it twice.
	local quiet = ns.Basket and ns.Basket.Offer() or false
	local bar = A.bar
	if not bar then return 0 end
	local lines, sets = A.Lines()
	local rec = A.recipe
	-- The recipe's set bought in full (what is left comes from a merchant),
	-- or no longer known: back to the whole list. One that cannot close
	-- stays, saying why.
	if rec and #lines == 0 and not (sets and sets.fit == 0) then
		A.recipe = nil
		-- (A list one of whose recipes does not fit stays: not all bought.)
		if rec.recipes and ns.NativeCraft and ns.NativeCraft.ForgetRemembered and not (sets and sets.batch.fit < sets.batch.left) then ns.NativeCraft.ForgetRemembered() end
		if sets then
			local left = {}
			for _, e in ipairs(sets.merchant or {}) do left[#left + 1] = string.format("%d %s", e.need, e.name) end
			ns.Flash(#left > 0 and string.format(T("%s: dal mercante restano %s.", "%s: left to buy from a merchant: %s."), ns.Sets.What(sets), table.concat(left, ", "))
				or string.format(T("Hai i materiali: %s.", "You have the materials: %s."), ns.Sets.What(sets)))
		end
		rec = nil
		lines, sets = A.AllLines()
	end
	A.shown, A.sets = lines, sets
	local room = tonumber(bar.GetWidth and bar:GetWidth()) or 0
	if room <= 0 then room = 700 end
	local Au = ns.Auctionator
	local auctionator = not rec and not quiet and Au and Au.CanShop() or false
	-- (What the strip draws of them.)
	local drawn = quiet and {} or lines
	bar.label:SetText(rec and sets and string.format(T("Per %s:", "For %s:"), ns.Sets.What(sets)) or T("Da comprare:", "To buy:"))
	local x = width(bar.label, bar.label:GetText()) + 8
	local shownChips = 0
	-- The recipe remembered at the profession window, first.
	local K, F = ns.NativeCraft, ns.Follow
	local mem = not rec and (F and F.Rec() or K and K.Remembered and K.Remembered()) or nil
	local memSet = mem and A.RecipeSet(mem) or nil
	-- The shopping list closed by the player: one chip opens it again.
	local basket = not quiet and not (rec and not (rec.follow or rec.followed)) and #lines > 0 and ns.Basket
	if basket then
		local b = special(bar, "basket")
		actions[b] = function() ns.Basket.Reopen() end
		tips[b] = function(tt)
			tt:AddLine(T("La tua spesa", "Your shopping"), 0.85, 0.72, 0.4)
			tt:AddLine(T("Clic: la lista completa col suo totale, da comprare con un pulsante solo.", "Click: the whole list with its total, bought with a single button."), 1, 1, 1, true)
		end
		x = place(bar, b, GOLD .. T("La tua spesa", "Your shopping") .. "|r", x)
		shownChips = shownChips + 1
	else
		hideSpecial("basket")
	end
	if quiet or (basket and ns.Basket.On() and memSet and memSet.fit > 0 and #memSet.lines > 0) then
		hideSpecial("remembered")
	elseif memSet and memSet.fit > 0 and #memSet.lines > 0 then
		local b = special(bar, "remembered")
		actions[b] = function() A.OpenRecipe(mem) end
		tips[b] = recipeTip(memSet, memSet.many and string.format(T("La tua lista della spesa: %s, i materiali tutti insieme", "Your shopping list: %s, the materials all together"), ns.Sets.What(memSet))
			or mem.follow and string.format(T("Per %s: il prossimo passo della professione che stai portando a 300", "For %s: the next step of the profession you are taking to 300"), ns.Sets.What(memSet))
			or string.format(T("Per %s: la ricetta che hai guardato nella finestra della professione", "For %s: the recipe you looked at in the profession window"), ns.Sets.What(memSet)))
		x = place(bar, b, GOLD .. string.format(T("Per %s", "For %s"), ns.Sets.What(memSet)) .. "|r", x)
		shownChips = shownChips + 1
	else
		hideSpecial("remembered")
		-- (The whole list bought, with Auctionator too: done.)
		if mem and mem.recipes and memSet and #memSet.lines == 0 and memSet.batch.fit >= memSet.batch.left then K.ForgetRemembered() end
	end
	-- The way back to the whole list, at the strip's end, or the search of
	-- the bargains there are now (Spots.lua): their room kept.
	local backText = T("Tutta la lista", "Whole list")
	local findText = not rec and ns.Spots and ns.Spots.Can() and ns.Spots.ButtonText() or nil
	local reserve = rec and (width(nil, backText) + 18) or findText and (width(nil, findText) + 18) or 0
	-- With Auctionator: one button for the whole list.
	if auctionator and #lines > 0 then
		local b = special(bar, "auctionator")
		actions[b] = function() A.ShopToday() end
		tips[b] = function(tt)
			tt:AddLine(T("Compra la lista di oggi con Auctionator", "Buy today's list with Auctionator"), 0.85, 0.72, 0.4)
			listLines(tt, lines)
			tt:AddLine(T("Clic: la scheda Shopping di Auctionator cerca queste righe, con la quantità e il prezzo massimo. Compri coi suoi pulsanti.", "Click: Auctionator's Shopping tab searches these lines, with the quantity and the most to pay. You buy with its buttons."), 0.6, 0.6, 0.6, true)
		end
		x = place(bar, b, T("Compra la lista di oggi con Auctionator", "Buy today's list with Auctionator"), x)
		shownChips = shownChips + 1
	else
		hideSpecial("auctionator")
	end
	local used = 0
	if not (auctionator and #lines > 0) then
		for i, e in ipairs(drawn) do
			local b = bar.chips[i] or newChip(bar)
			bar.chips[i] = b
			local text = A.ChipLabel(e)
			b.text:SetText(text)
			local w = width(b.text, text) + 14
			local last = i == #drawn
			if x + w > room - reserve - (last and 0 or 44) then break end
			b.entry, b.rest = e, false
			b:SetWidth(w)
			b:ClearAllPoints()
			b:SetPoint("LEFT", bar, "LEFT", x, 0)
			b:Show()
			x, used = x + w + 4, i
		end
	end
	shownChips = shownChips + used
	-- The lines that do not fit: one chip that lists them.
	local rest = {}
	if not (auctionator and #lines > 0) then
		for i = used + 1, #drawn do rest[#rest + 1] = drawn[i] end
	end
	local more = bar.more
	if #rest > 0 then
		more = more or newChip(bar)
		bar.more = more
		more.entry, more.rest = false, rest
		more.text:SetText("+" .. #rest)
		more:SetWidth(30)
		more:ClearAllPoints()
		more:SetPoint("LEFT", bar, "LEFT", x, 0)
		more:Show()
		x = x + 34
		shownChips = shownChips + 1
	elseif more then
		more:Hide()
	end
	for i = used + 1, #bar.chips do
		bar.chips[i].entry = false
		bar.chips[i]:Hide()
	end
	if rec and not quiet then
		local b = special(bar, "back")
		actions[b] = function() A.ShowRecipe(nil) end
		tips[b] = function(tt)
			tt:AddLine(T("Tutta la lista", "Whole list"), 0.85, 0.72, 0.4)
			tt:AddLine(T("Clic: torna a tutto quello che c'è da comprare oggi.", "Click: back to everything there is to buy today."), 1, 1, 1, true)
		end
		place(bar, b, backText, x)
		shownChips = shownChips + 1
	else
		hideSpecial("back")
	end
	if findText then
		local b = special(bar, "find")
		actions[b] = function() ns.Spots.Check() end
		tips[b] = ns.Spots.Tooltip
		if shownChips == 0 then
			bar.label:SetText("")
			x = 0
		end
		x = place(bar, b, GOLD .. findText .. "|r", x)
		shownChips = shownChips + 1
	else
		hideSpecial("find")
	end
	-- The item whose page is open, too dear for the gold now: one click
	-- makes it the goal (Want.lua).
	local want = A.page and ns.Want and ns.Want.Offer(A.page) and A.page or nil
	if want then
		local b = special(bar, "want")
		actions[b] = function()
			local done, why = ns.Want.Set(want)
			if done then
				ns.Flash(string.format(T("Il tuo obiettivo ora: %s", "Your goal now: %s"), ns.Goal.Name(ns.Goal.Get())))
			elseif why then
				ns.Flash(why)
			end
			A.RefreshChips()
		end
		tips[b] = function(tt)
			for i, l in ipairs(ns.Want.OfferLines(want)) do
				if i == 1 then tt:AddLine(l, 0.85, 0.72, 0.4) else tt:AddLine(l, 1, 1, 1, true) end
			end
		end
		-- (Nothing to buy: the chip alone, with no label before it.)
		if shownChips == 0 then
			bar.label:SetText("")
			x = 0
		end
		place(bar, b, GOLD .. T("Voglio questo", "I want this") .. "|r", x)
		shownChips = shownChips + 1
	else
		hideSpecial("want")
	end
	local Q = ns.Queue
	local why, horizon
	if rec then
		-- One recipe: why its set does not close (or closes for fewer
		-- crafts), else what is bought from a merchant.
		why = sets and ((sets.fit == 0 and sets.why[1]) or sets.note or (ns.Sets and ns.Sets.FitText(sets.batch))) or nil
		if not why and sets and #sets.merchant > 0 then
			local parts = {}
			for _, e in ipairs(sets.merchant) do parts[#parts + 1] = string.format("%d %s", e.need, e.name) end
			why = string.format(T("Dal mercante: %s", "From a merchant: %s"), table.concat(parts, ", "))
		end
	else
		why = sets and ns.Sets and Q and Q.HouseMatches and Q.HouseMatches() and ns.Sets.WhyLine(sets) or nil
		-- The path's line: the next step alone (the rank's cost and the
		-- path to 300 on its hover), or what to sell first when the gold
		-- does not pay a step.
		if not why and sets and sets.pathNote then why, horizon = A.PathLine(sets) end
		-- Nothing to buy only because the gold does not pay the bargains.
		if not why and sets and #lines == 0 then why = sets.dealNote end
	end
	-- (What it loses at the prices of now comes before anything else.)
	local loss = ns.Caution and ns.Caution.LossText(rec or mem)
	if loss then why, horizon = N.HEX.red .. loss .. "|r", nil end
	if quiet then why, horizon = nil, nil end
	A.why, A.horizon = why, horizon
	if bar.why then
		bar.why:ClearAllPoints()
		if why and shownChips == 0 then
			bar.why:SetPoint("LEFT", bar.label, "RIGHT", 6, 0)
		elseif why then
			bar.why:SetPoint("BOTTOMLEFT", bar, "TOPLEFT", 0, 2)
		end
		bar.why:SetText(why or "")
		if why then bar.why:Show() else bar.why:Hide() end
	end
	if bar.whyHover then
		if horizon and #horizon > 0 then bar.whyHover:Show() else bar.whyHover:Hide() end
	end
	if shownChips == 0 and not why then bar:Hide() else bar:Show() end
	A.used = used
	return #lines
end)

-- A chip's click (and the key): the game's own search for the line; its
-- buy page gets the quantity written.
function A.Search(e)
	if not e then return nil end
	ns.Trail.Add("searches item " .. tostring(e.i))
	A.lastChip = e.i
	A.opened = A.opened or {}
	A.opened[e.i] = true
	if not ns.WriteBoxes() then
		ns.Flash(string.format(T("Cerca «%s» nella casa d'aste (la scrittura nelle finestre del gioco è spenta).", "Search “%s” at the auction house (writing in the game's windows is off)."), ns.Plain(e.name or ("#" .. tostring(e.i)))))
		return nil
	end
	local how = ns.Items and ns.Items.ToAuction(e.i, e.name)
	if how == "page" then A.WriteBuyQuantity(e.i) end
	return how
end

-- ----------------------------------------------------- the game's buy page

local function buyPage()
	local ah = AuctionHouseFrame
	local f = type(ah) == "table" and ah.CommoditiesBuyFrame
	local d = type(f) == "table" and f.BuyDisplay
	if type(d) ~= "table" then return nil end
	return f, d
end

local function shownItem(f)
	if not (f and f.IsShown and f:IsShown() and type(f.GetItemID) == "function") then return nil end
	local ok, id = pcall(f.GetItemID, f)
	return ok and id or nil
end

-- Units others sell within the ceiling, from the search the client holds
-- (nil before it came). The player's other characters' are none to buy.
local function within(itemID, max)
	local Q = ns.Queue
	if not (Q and Q.CommodityRows and C_AuctionHouse and C_AuctionHouse.GetNumCommoditySearchResults) then return nil end
	if (C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0) == 0 then return nil end
	local n = 0
	for _, r in ipairs(Q.CommodityRows(itemID)) do
		if not r.own and not r.alt and r.unit <= max then n = n + r.qty end
	end
	return n
end

-- The item whose page the game shows, a commodity's or one bought an
-- auction at a time.
local function pageItem()
	local id = shownItem((buyPage()))
	if id then return id end
	local f = type(AuctionHouseFrame) == "table" and AuctionHouseFrame.ItemBuyFrame
	local on = type(f) == "table" and f.IsShown and f:IsShown() and type(f.itemKey) == "table"
	return on and f.itemKey.itemID or nil
end

-- A line of ours bought: the next one opens by itself, so that a list is
-- the game's two clicks a line and no others (opening a page buys
-- nothing). Only from a page our own chip or key opened, while it is still
-- on screen, and each line once a visit: what the player opens is left
-- alone. `fresh`: the search of the item came after the purchase; with
-- nothing left within the ceiling the rest waits, and the list goes on.
-- Returns "search" when it opened one, "done" with the whole list bought.
A.GO_ON = 0.5
A.HABIT = 3
local going
function A.GoOn(fresh)
	local g = going
	if not g then return nil end
	if not ns.WriteBoxes() or A.lastChip ~= g.i or pageItem() ~= g.i then
		going = nil
		return nil
	end
	local e = A.Line(g.i)
	if e and not fresh then return nil end
	going = nil
	if e and within(g.i, e.max) ~= 0 then return nil end
	-- One recipe's materials all bought: the strip said so, and the rest of
	-- the list is another thing.
	local lines = A.Lines()
	if g.recipe and (not A.recipe or #lines == 0) then return nil end
	for _, l in ipairs(lines) do
		if not (A.opened and A.opened[l.i]) and within(l.i, l.max) ~= 0 then
			A.byItself = { i = l.i, at = ns.Now() }
			A.Search(l)
			return "search"
		end
	end
	if #lines > 0 then return nil end
	ns.Flash(T("Hai comprato tutto quello che era nella lista.", "Everything on the list is bought."))
	return "done"
end

-- The units the game's own quantity box asks for.
local function asked(d)
	local box = d.QuantityInput
	if type(box) ~= "table" or type(box.GetQuantity) ~= "function" then return nil end
	local ok, n = pcall(box.GetQuantity, box)
	return ok and tonumber(n) or nil
end

-- The ceiling, under the game's Buy button: green while every unit asked for
-- is within it, red over it (the price the game shows is their average: the
-- dearest can be well over it).
function A.UpdateCeiling(unitPrice)
	local f, d = buyPage()
	if not d then return end
	local e = A.Line(shownItem(f))
	local text = ceilings[d]
	if not text then
		if not e then return end
		text = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		-- The buy page lays its rows out by itself, without this line
		-- (Native.lua, on the game's layouts). Its rows are 15 apart and 342
		-- wide, too little for a sentence; under the Buy button (196 wide, 110 from the rows' left) the page
		-- keeps 120 free.
		local button = type(d.BuyButton) == "table" and d.BuyButton or nil
		text:SetPoint("TOPLEFT", button or type(d.UnitPrice) == "table" and d.UnitPrice or d, "BOTTOMLEFT", button and -110 or 0, button and -10 or -1)
		text:SetWidth(342)
		text:SetJustifyH("LEFT")
		text:SetJustifyV("TOP")
		text:SetWordWrap(true)
		ceilings[d] = text
	end
	if not e then text:Hide() return end
	local price = tonumber(unitPrice)
	if not price and type(d.UnitPrice) == "table" and type(d.UnitPrice.GetAmount) == "function" then price = tonumber((d.UnitPrice:GetAmount())) end
	local n = within(shownItem(f), e.max)
	-- Another of the player's characters holds it already: said before the
	-- money is spent, on a line of its own.
	local held = ns.Alts and ns.Alts.BuyHint(e)
	held = held and ("\n" .. N.HEX.amber .. held .. "|r") or ""
	if n == 0 then
		-- Nothing to buy now: wait (a caution, not a loss).
		text:SetText(string.format(T("Nessuno vende sotto il tuo prezzo massimo di %s: non comprare ora.", "Nothing on sale within your most to pay of %s: do not buy now."), ns.Coins(e.max)) .. held)
		text:SetTextColor(AMBER[1], AMBER[2], AMBER[3])
	elseif n and (asked(d) or 0) > n then
		text:SetText(string.format(T("Oltre %d unità superi il tuo prezzo massimo di %s: comprane %d.", "Past %d units you go over your most to pay of %s: buy %d."), n, ns.Coins(e.max), math.min(n, e.need)))
		text:SetTextColor(RED[1], RED[2], RED[3])
	elseif price and price > e.max then
		text:SetText(string.format(T("Sopra il tuo prezzo massimo di %s: comprane meno o aspetta.", "Over your most to pay of %s: buy fewer or wait."), ns.Coins(e.max)))
		text:SetTextColor(RED[1], RED[2], RED[3])
	elseif e.set and ns.Sets then
		-- The craft it is for, and the rest of its set on the line below (an
		-- essence bought as the other one of its tier: what to do with it).
		local rest = ns.Sets.ConvertText(e) or ("(" .. ns.Sets.Also(e) .. ")")
		text:SetText(string.format(T("Prezzo massimo %s · %d %s", "Most to pay %s · %d %s"), ns.Coins(e.max), e.need, ns.Sets.For(e)) .. " · " .. A.PurposeTag(e) .. "\n" .. rest .. held)
		text:SetTextColor(GREEN[1], GREEN[2], GREEN[3])
	else
		local convert = ns.Sets and ns.Sets.ConvertText(e)
		text:SetText(string.format(T("Prezzo massimo %s · ne mancano %d", "Most to pay %s · %d to go"), ns.Coins(e.max), e.need) .. " · " .. A.PurposeTag(e) .. (convert and ("\n" .. convert) or "") .. held)
		text:SetTextColor(GREEN[1], GREEN[2], GREEN[3])
	end
	text:Show()
end

-- The server's final price of goods that stack, asked by the game's Buy
-- button, over the most to pay: said under the game's own question, where
-- the player looks before «Buy now» (that price can be higher than the
-- page's). Its rows leave no room inside. `total` nil hides it; the click
-- stays the player's.
function A.QuoteLine(total)
	local ah = AuctionHouseFrame
	local d = type(ah) == "table" and ah.BuyDialog
	if type(d) ~= "table" then return end
	local text = ceilings[d]
	local qty = tonumber(d.quantity) or 0
	local e = tonumber(total) and qty > 0 and d:IsShown() and A.Line(d.itemID)
	-- (No longer for sale at all: the game says so, there is nothing to buy.)
	local gone = type(d.OkayButton) == "table" and d.OkayButton:IsShown()
	if not (e and tonumber(e.max)) or gone or total <= e.max * qty then
		if text then text:Hide() text.back:Hide() end
		return
	end
	if not text then
		text = d:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		text:SetPoint("TOP", d, "BOTTOM", 0, -8)
		text:SetWidth(390)
		text:SetJustifyH("CENTER")
		text:SetWordWrap(true)
		text:SetTextColor(RED[1], RED[2], RED[3])
		-- (Dark behind it: what the window shows there is a list.)
		local back = d:CreateTexture(nil, "BACKGROUND")
		back:SetPoint("TOPLEFT", text, "TOPLEFT", -10, 6)
		back:SetPoint("BOTTOMRIGHT", text, "BOTTOMRIGHT", 10, -6)
		if back.SetColorTexture then back:SetColorTexture(0, 0, 0, 0.9) else back:SetTexture(WHITE8) back:SetVertexColor(0, 0, 0, 0.9) end
		text.back = back
		ceilings[d] = text
	end
	text:SetText(string.format(T("Il prezzo finale è %s l'uno, sopra il tuo prezzo massimo di %s: annulla, comprane meno o aspetta.", "The final price is %s each, over your most to pay of %s: cancel, then buy fewer or wait."),
		ns.Coins(math.ceil(total / qty)), ns.Coins(e.max)))
	text:Show()
	text.back:Show()
end

-- The same line on the page of an item that is bought one auction at a
-- time (gear, a recipe): in its header, bottom right. With an auction
-- picked, whether that one is within the ceiling; else whether any is.
function A.UpdateItemCeiling()
	local ah = AuctionHouseFrame
	local f = type(ah) == "table" and ah.ItemBuyFrame
	local d = type(f) == "table" and f.ItemDisplay
	if type(d) ~= "table" then return end
	local key = f.IsShown and f:IsShown() and type(f.itemKey) == "table" and f.itemKey or nil
	local e = key and A.Line(key.itemID)
	local text = ceilings[d]
	if not text then
		if not e then return end
		text = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		text:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", -14, 9)
		text:SetJustifyH("RIGHT")
		ceilings[d] = text
	end
	if not (e and tonumber(e.max)) then text:Hide() return end
	local rows = ns.Queue and ns.Queue.ItemRows and C_AuctionHouse and C_AuctionHouse.GetNumItemSearchResults and ns.Queue.ItemRows(key) or {}
	local others, inside = 0, 0
	for _, r in ipairs(rows) do
		if not r.own then
			others = others + 1
			if not r.alt and r.unit <= e.max then inside = inside + 1 end
		end
	end
	local list = f.ItemList
	local ok, row = false, nil
	if type(list) == "table" and type(list.GetSelectedEntry) == "function" then ok, row = pcall(list.GetSelectedEntry, list) end
	local buyout = ok and type(row) == "table" and tonumber(row.buyoutAmount) or 0
	local unit = buyout > 0 and ns.ItemRowUnit(key.itemID, buyout, row.quantity) or nil
	if unit and unit > e.max then
		text:SetText(string.format(T("Sopra il tuo prezzo massimo di %s: lascia questa.", "Over your most to pay of %s: leave this one."), ns.Coins(e.max)))
		text:SetTextColor(RED[1], RED[2], RED[3])
	elseif others > 0 and inside == 0 then
		text:SetText(string.format(T("Nessuno vende sotto il tuo prezzo massimo di %s: non comprare ora.", "Nothing on sale within your most to pay of %s: do not buy now."), ns.Coins(e.max)))
		text:SetTextColor(AMBER[1], AMBER[2], AMBER[3])
	else
		text:SetText(string.format(T("Prezzo massimo %s · ne mancano %d", "Most to pay %s · %d to go"), ns.Coins(e.max), e.need) .. " · " .. A.PurposeTag(e))
		text:SetTextColor(GREEN[1], GREEN[2], GREEN[3])
	end
	text:Show()
end

-- Writes what is left to buy (no more than is on sale within the ceiling,
-- once the search is in) in the game's quantity box, the way the box's own
-- typing does. A number the player typed stays. True when the box holds
-- the line's quantity.
function A.WriteBuyQuantity(itemID)
	if not ns.WriteBoxes() then return false end
	local f, d = buyPage()
	local shown = shownItem(f)
	if not shown or (itemID and shown ~= itemID) then return false end
	A.UpdateCeiling()
	local e = A.Line(shown)
	local input = d.QuantityInput
	if not (e and type(input) == "table" and type(input.GetQuantity) == "function") then return false end
	local qty = e.need
	local n = within(shown, e.max)
	-- Once the search is in, no more than is on sale within the ceiling;
	-- with nothing there, the game's least (1), never the plan's quantity:
	-- the line under the price says to wait.
	if n then qty = math.max(1, math.min(qty, n)) end
	local current = tonumber((input:GetQuantity())) or 0
	if current == qty then return true end
	-- The game's 1, or what it capped of ours, is replaced; the player's own number is not.
	if current > 1 and not (A.writtenItem == shown and current <= (A.written or 0)) then return false end
	local ah = AuctionHouseFrame
	local event = AuctionHouseFrameMixin and AuctionHouseFrameMixin.Event and AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged
	if event and type(ah.TriggerEvent) == "function" then
		ah:TriggerEvent(event, qty)
	elseif type(input.SetQuantity) == "function" then
		input:SetQuantity(qty)
	else
		return false
	end
	A.written, A.writtenItem = qty, shown
	A.UpdateCeiling()
	return true
end

-- ------------------------------------------------------- the sell window

local function sellFrames()
	local ah = AuctionHouseFrame
	if type(ah) ~= "table" then return {} end
	local out = {}
	for _, f in ipairs({ ah.CommoditiesSellFrame, ah.ItemSellFrame }) do
		if type(f) == "table" and type(f.PriceInput) == "table" and type(f.GetItem) == "function" then out[#out + 1] = f end
	end
	return out
end

local function call(f, method, ...)
	if type(f) ~= "table" or type(f[method]) ~= "function" then return nil end
	local ok, v = pcall(f[method], f, ...)
	if ok then return v end
	return nil
end

-- The game still posting several at once (its multisell).
local function multisell()
	local f = AuctionHouseMultisellProgressFrame
	return type(f) == "table" and type(f.IsShown) == "function" and f:IsShown() and true or false
end

-- For the key that posts (PostKey.lua): the game's sell windows, whether
-- it is still posting several, and the window in view with the item it
-- holds (nil: empty).
A.SellFrames, A.Multisell = sellFrames, multisell
function A.SellView()
	for _, f in ipairs(sellFrames()) do
		-- (Shown under a closed window is not in view.)
		local on = call(f, "IsVisible")
		if on == nil then on = call(f, "IsShown") end
		if on then
			local location = call(f, "GetItem")
			return f, ns.ItemAt(location)
		end
	end
	return nil
end

-- Units of each item sent to post that the game has not confirmed yet
-- (Auctions.lua A.Sending): the record of your auctions has them once it
-- does.
local function sending()
	local R = ns.Auctions
	return R and R.Sending and R.Sending() or {}
end

-- What is left to post of a line of the sell list: its units
-- (AuctionQueue.lua Q.PostList, the one count: the plan's quantity less
-- what was posted of it since the plan and confirmed, no more than the
-- bags hold), less the units sent and not confirmed yet (`away`,
-- sending()), taken off what the plan has left (`left`), never off the
-- bags, which may have given them up already.
local function leftOf(e, away)
	local n = math.floor(tonumber(e.need) or 0)
	local s = away[e.i]
	if s and tonumber(e.left) then n = math.min(n, math.floor(e.left - s)) end
	return n
end

-- How many units of an item the sell list still posts (leftOf). nil when it
-- is not on the list, or kept (A.Kept).
function A.PlanQuantity(itemID)
	local Q = ns.Queue
	if not (itemID and Q and Q.PostList) or A.Kept(itemID) then return nil end
	for _, e in ipairs((Q.PostList())) do
		if e.i == itemID then
			local n = leftOf(e, sending())
			return n >= 1 and n or nil
		end
	end
	return nil
end

-- The units one post of the sell list's `plan` takes from the bags: as many
-- as the game puts in one auction (every stack of them: its own «Max»), and
-- not only the stack that was put in the window. nil without a plan, and
-- where the client does not say its most and the plan asks for more than
-- the window holds.
local function inOnePost(frame, plan)
	if not plan then return nil end
	local most = tonumber(call(frame, "GetMaxQuantity")) or tonumber(call(frame, "GetQuantity"))
	return most and math.max(1, math.min(plan, most)) or nil
end

-- The number the game itself put in the window: the slot's whole stack, one
-- for what does not stack. Another one is the player's.
local function gamesOwn(frame, n)
	local location = call(frame, "GetItem")
	local stack = location and frame == AuctionHouseFrame.CommoditiesSellFrame and C_Item and C_Item.GetStackCount and tonumber(C_Item.GetStackCount(location)) or 1
	return n == stack
end

-- Writes a length in a game sell window: the advised one, else the
-- player's own back. The game keeps the length last chosen, for the next
-- item, the other sell window and the next visit, and takes ours for the
-- player's choice: his own is put back there, so an item without advice has
-- it (one he picks after ours is his own from then on).
local OWN_LENGTH = "auctionHouseDurationDropdown"
function A.WriteLength(frame, advised)
	local d = frame.Duration
	if not ns.WriteBoxes() or type(d) ~= "table" or type(d.SetDuration) ~= "function" then return end
	local own = type(GetCVar) == "function" and tonumber((GetCVar(OWN_LENGTH))) or nil
	local length = advised or own
	if not length or (not advised and tonumber(call(d, "GetDuration")) == own) then return end
	-- The window reads the length from that setting by itself when it has
	-- none and is shown: written there, it stays the game's own doing
	-- (Clean.lua). Its SetDuration, where that does not take.
	local taken = false
	if own and type(SetCVar) == "function" and ns.Clean and call(d, "IsVisible") and ns.Clean.Forget(d, "durationIndex") then
		if own ~= length then pcall(SetCVar, OWN_LENGTH, length) end
		call(d, "Hide")
		call(d, "Show")
		-- (Its own copy of it: GetDuration answers the setting when it has
		-- none, and the setting goes back to the player's just below.)
		taken = tonumber(d.durationIndex) == length
		if taken then call(frame, "UpdatePostState") end
	end
	if not taken then pcall(d.SetDuration, d, length) end
	if own and own ~= length and type(SetCVar) == "function" then pcall(SetCVar, OWN_LENGTH, own) end
	-- (The drop-down shows the new length only once its menu is made
	-- again; it opens nothing.)
	call(d.Dropdown, "GenerateMenu")
end

-- Writes a price (and, when `withDuration`, the length and the quantity)
-- in a game sell window, as the player would type it.
function A.WritePrice(frame, s, itemID, withDuration, plan)
	if not ns.WriteBoxes() then return false end
	ns.Trail.Add("writes the price of item " .. tostring(itemID))
	frame.PriceInput:SetAmount(s.price)
	if withDuration then A.WriteLength(frame, s.duration) end
	-- The quantity, written with the first price only: the sell list's
	-- (the game puts the slot's whole stack: a plan of 10 from a stack of
	-- 20 would post 20, one of 60 in three stacks would take three posts),
	-- and under a market reset that sells at its new level (Anomaly.lua) no
	-- more units than a quarter of a day's sales at it. Raised only over the
	-- game's own number: a smaller one of the player's stays, and so does
	-- one changed after.
	local input = frame.QuantityInput
	local qty = tonumber(s.qty)
	if withDuration then
		-- (`plan`: A.PlanQuantity already asked, false for none.)
		if plan == nil then plan = A.PlanQuantity(itemID) end
		local whole = inOnePost(frame, plan)
		-- (No more than the gold pays the deposit of: the game refuses the
		-- whole post.)
		local paid = whole and ns.Guard and ns.Guard.DepositsPaid({ { i = itemID, need = whole, normal = s.price } })[1]
		if paid then whole = paid.need end
		if whole and not (qty and qty <= whole) then qty = whole end
	end
	if withDuration and qty and qty >= 1 and type(input) == "table" and type(input.SetQuantity) == "function" then
		local current = tonumber(call(frame, "GetQuantity"))
		if current and (current > qty or plan and current < qty and gamesOwn(frame, current)) then
			pcall(input.SetQuantity, input, qty)
			call(frame, "OnQuantityChanged")
		end
	end
	call(frame, "UpdatePostState")
	written[frame] = { item = itemID, price = s.price }
	if ns.PostKey then ns.PostKey.PriceWritten(frame) end
	local G = ns.Guard
	local adapter = G and G.AdapterFor and G.AdapterFor(frame)
	if adapter then
		adapter.written = { item = itemID, price = s.price, under = s.under }
		adapter.key = nil
		ns.Safe(G.Update, adapter)
	end
end

-- What a step of the guide asks to post ({ i, n }), while A.PutToSell puts it
-- in the window.
local stepAsks

-- An item went in the game's sell window (by the bags' right-click, a drag
-- or the key): the guard's price, length and quantity are written, and
-- an item of the sell list gets «Non proporlo più» under the guard's line.
function A.OnSellItem(frame, location)
	local G = ns.Guard
	written[frame], setAt[frame] = nil, ns.Now()
	if ns.PostKey then ns.PostKey.ItemIn(frame, location) end
	A.ShowKeep(frame, nil)
	local adapter = G and G.AdapterFor and G.AdapterFor(frame)
	if adapter then adapter.written = nil end
	if not (G and G.Enabled() and location) then return end
	if type(location) == "table" and type(location.IsValid) == "function" and not location:IsValid() then return end
	-- The window may have refused the item (a sale of several under way).
	if call(frame, "GetItem") ~= location then return end
	local itemID = ns.ItemAt(location)
	if not itemID then return end
	A.HookGuardLine(frame)
	local link = C_Item.GetItemLink and C_Item.GetItemLink(location)
	local qty = tonumber(call(frame, "GetQuantity")) or 1
	-- (The length is advised for the units that will be posted: those the
	-- guide's step said, else the sell list's.)
	local listed = A.PlanQuantity(itemID)
	local plan = stepAsks and stepAsks.i == itemID and stepAsks.n or listed
	qty = inOnePost(frame, plan) or qty
	local s = G.SellPrice(itemID, qty, link)
	if s then A.WritePrice(frame, s, itemID, true, plan or false) else A.WriteLength(frame) end
	if listed then A.ShowKeep(frame, itemID) end
end

-- «Non proporlo più» / «Don't offer it again», under the guard's line
-- (Guard.lua) of a game sell window holding an item of the sell list: a
-- click keeps it (A.Keep). The window lays its rows out by itself: the
-- link stays out of it. `itemID` nil hides it. True when shown.
local keepLinks = weak()
local function keepTooltip(self)
	if not GameTooltip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(T("Non proporlo più", "Don't offer it again"), 0.85, 0.72, 0.4)
	GameTooltip:AddLine(T("Lo tieni: la lista di vendita, gli angoli verdi e il tasto Prossimo passo non lo propongono più. /ac keep elenca quelli che tieni, /ac unkeep lo ripropone.",
		"You keep it: the sell list, the green corners and the Next step key no longer offer it. /ac keep lists what you keep, /ac unkeep offers it again."), 1, 1, 1, true)
	GameTooltip:Show()
end
function A.ShowKeep(frame, itemID)
	local b = keepLinks[frame]
	if not itemID then
		if b then b:Hide() end
		return false
	end
	if not b then
		b = CreateFrame("Button", nil, frame)
		b:SetSize(330, 14)
		-- Right under the guard's line (46 high, its top 108 above the
		-- window's foot).
		b:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 14, 60)
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		b.text:SetPoint("LEFT", b, "LEFT", 0, 0)
		b.text:SetTextColor(0.62, 0.62, 0.62)
		b:SetScript("OnClick", function(self) ns.Safe(A.KeepFromLink, self) end)
		b:SetScript("OnEnter", function(self) ns.Safe(keepTooltip, self) end)
		b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		keepLinks[frame] = b
	end
	b.item = itemID
	b.text:SetText(T("Non proporlo più", "Don't offer it again"))
	b:Show()
	return true
end

-- The link's click: the item kept, said once.
function A.KeepFromLink(b)
	local id = b and b.item
	if not (id and A.Keep(id, true)) then return false end
	b:Hide()
	ns.Flash(string.format(T("«%s» resta nelle borse: non te lo propongo più. /ac unkeep lo ripropone.", "“%s” stays in your bags: no longer offered. /ac unkeep offers it again."), A.ItemName(id)))
	return true
end

-- What a link of the sell window shows (for the tests).
function A.KeepLink(frame) return keepLinks[frame] end

-- An item's name as the client has it, else its number.
function A.ItemName(itemID)
	return (ns.Items and ns.Items.Name(itemID)) or ("#" .. tostring(itemID))
end

-- --------------------------------------------- your last posts, on hover

-- Your last posts of an item at this house and how they ended, from the
-- record of your auctions (Auctions.lua, only read), the newest first:
-- { qty, price, at, outcome, sold }; outcome "sold", "expired",
-- "cancelled", "open" (on sale still, as far as the record knows) or
-- "unknown"; `sold`, the units the record saw sold of a post not sold
-- whole. `limit`: 3 by default.
function A.PastPosts(itemID, limit)
	local R = ns.Auctions
	local c = ns.Char and ns.Char()
	local out = {}
	if not (itemID and R and R.Posts and R.Ends and type(c) == "table") then return out end
	local house = (ns.CurrentHouse and ns.CurrentHouse() == "neutral") and "n" or "f"
	local ends = {}
	for _, e in ipairs(R.Ends(c)) do
		if e.id ~= 0 and e.item == itemID then
			local x = ends[e.id] or { sold = 0 }
			ends[e.id] = x
			if e.outcome == "s" then
				x.sold = x.sold + math.max(0, tonumber(e.qty) or 0)
				-- (Your auctions at the house mark an auction sold whole.)
				if e.source == "l" then x.whole = true end
			elseif e.outcome == "e" or e.outcome == "c" then
				x.over = e.outcome
			end
		end
	end
	local posts = {}
	for _, p in ipairs(R.Posts(c)) do
		if p.item == itemID and (p.house == nil or p.house == "" or p.house == house) then posts[#posts + 1] = p end
	end
	table.sort(posts, function(a, b) return a.at > b.at end)
	for _, p in ipairs(posts) do
		if #out >= (limit or 3) then break end
		local x = p.id ~= 0 and ends[p.id] or nil
		local sold = x and x.sold or 0
		local outcome
		if x and (x.whole or (p.qty > 0 and sold >= p.qty)) then
			outcome, sold = "sold", 0
		elseif x and x.over == "c" then
			outcome = "cancelled"
		elseif x and x.over == "e" then
			outcome = "expired"
		elseif p.at + (tonumber(p.hours) or 24) * 3600 > ns.Now() then
			outcome = "open"
		else
			outcome = "unknown"
		end
		out[#out + 1] = { qty = p.qty, price = p.price, at = p.at, outcome = outcome, sold = sold }
	end
	return out
end

local function ago(at)
	local m = math.floor((ns.Now() - (tonumber(at) or ns.Now())) / 60)
	if m < 1 then return T("adesso", "just now") end
	if m < 60 then return string.format(T("%d min fa", "%d min ago"), m) end
	if m < 48 * 60 then return string.format(T("%d h fa", "%d h ago"), math.floor(m / 60)) end
	return string.format(T("%d g fa", "%d d ago"), math.floor(m / 1440))
end

-- Those posts in a few lines, for the guard line's hover: «20 a 42s, 3 g
-- fa: venduto». None when the record has none.
function A.PastPostLines(itemID)
	local posts = A.PastPosts(itemID, 3)
	if #posts == 0 then return {} end
	local WORDS = {
		sold = T("venduto", "sold"), expired = T("scaduto", "expired"), cancelled = T("annullato", "cancelled"),
		open = T("in vendita", "on sale"), unknown = T("esito non noto", "outcome not known"),
	}
	local out = { T("Le tue ultime aste di questo oggetto:", "Your last posts here:") }
	for _, p in ipairs(posts) do
		local word = WORDS[p.outcome] or WORDS.unknown
		if p.sold > 0 then word = string.format(T("%s (venduti %d)", "%s (%d sold)"), word, p.sold) end
		out[#out + 1] = string.format(T("%d a %s, %s: %s", "%d at %s, %s: %s"), p.qty, ns.Coins(p.price or 0), ago(p.at), word)
	end
	return out
end

-- Under the guard line's own hover (Guard.lua), when the game's tooltip
-- is the line's: your last posts of the item in the sell window.
function A.PastPostsTooltip(owner, frame)
	local tt = GameTooltip
	if not (tt and tt.AddLine) then return false end
	if type(tt.IsShown) == "function" and not tt:IsShown() then return false end
	if type(tt.GetOwner) == "function" then
		local ok, o = pcall(tt.GetOwner, tt)
		if not ok or o ~= owner then return false end
	end
	local location = call(frame, "GetItem")
	local itemID = ns.ItemAt(location)
	local lines = A.PastPostLines(itemID)
	if #lines == 0 then return false end
	for k, l in ipairs(lines) do
		if k == 1 then tt:AddLine(l, 0.85, 0.72, 0.4) else tt:AddLine(l, 0.75, 0.75, 0.75, true) end
	end
	tt:Show()
	return true
end

-- The guard's line of a sell window, hooked once: after its own hover
-- script, never in place of it.
local hookedLines = weak()
function A.HookGuardLine(frame)
	local G = ns.Guard
	local adapter = G and G.AdapterFor and G.AdapterFor(frame)
	local line = adapter and adapter.line
	if not (type(line) == "table" and not hookedLines[line] and type(line.HookScript) == "function") then return false end
	hookedLines[line] = true
	line:HookScript("OnEnter", function(self) ns.Safe(A.PastPostsTooltip, self, frame) end)
	return true
end

-- The window's own search came back: the price follows it, unless the
-- player typed another one.
function A.OnSellResults(itemID)
	if ns.PostKey then ns.PostKey.Answered(itemID) end
	local G = ns.Guard
	if not (G and G.Enabled()) then return end
	for _, frame in ipairs(sellFrames()) do
		local location = frame:IsShown() and call(frame, "GetItem")
		local id = location and ns.ItemAt(location)
		if id and id == itemID then
			local w = written[frame]
			local current = tonumber(call(frame.PriceInput, "GetAmount"))
			local ours = (w and w.item == itemID and current == w.price) or (not w and setAt[frame] and ns.Now() - setAt[frame] <= 10)
			if ours then
				local s = G.SellPrice(itemID, tonumber(call(frame, "GetQuantity")) or 1, C_Item.GetItemLink and C_Item.GetItemLink(location))
				if s and s.price ~= current then A.WritePrice(frame, s, itemID, not w) end
			end
		end
	end
end

-- ------------------------------------------------------------------- bags

-- What the player keeps: never offered for sale (the sell list, the green
-- corners, the Next step key, the step after a post, Today's sale from the
-- bags, the terminal's stock). Kept per character, `keep` = { [itemID] =
-- true }: «Non proporlo più» under the guard's line, /ac keep, /ac unkeep.
local function keptOf(create)
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return nil end
	if type(c.keep) ~= "table" then
		if not create then return nil end
		c.keep = {}
	end
	return c.keep
end

function A.Kept(itemID)
	local k = keptOf(false)
	itemID = tonumber(itemID)
	return (k and itemID and k[itemID]) and true or (ns.Never ~= nil and ns.Never.Is(itemID))
end

-- The items kept, by number.
function A.KeptItems()
	local out = {}
	for id, on in pairs(keptOf(false) or {}) do
		if on and tonumber(id) then out[#out + 1] = tonumber(id) end
	end
	table.sort(out)
	return out
end

-- What there is to post from the bags, the most gold first: the plan's
-- posts and today's lot of the stock for the reset (AuctionQueue.lua's
-- list, less what was sent and not confirmed yet: leftOf), each with
-- `net`, what its units are expected to bring after the cut and the
-- deposits expected to be lost (Guard.lua G.Outlet, at the price the list
-- posts at; G.Counted: on the first days no more than the starting price).
-- Never a material or recipe a profession never read may need
-- (Native.lua N.UnreadFor), nor what the player keeps (A.Kept); without
-- the app, only what the one valuation sends to the auction house, as the
-- tooltip says. (Asked several times by one draw of Today: worked out
-- once for it. Read only.)
local function toPost()
	local Q, G, N2 = ns.Queue, ns.Guard, ns.Native
	local out = {}
	local alone = not ns.AppData()
	local kept = keptOf(false) or {}
	local away = sending()
	for _, e in ipairs(Q and Q.PostList and (Q.PostList()) or {}) do
		e.need = leftOf(e, away)
		if e.need >= 1 and not (kept[e.i] or (N2 and N2.UnreadFor and N2.UnreadFor(e.i))) then
			local n = e.need
			local ask = tonumber(e.market) or tonumber(e.normal)
			local v = G and G.Outlet and G.Outlet(e.i, { qty = n, ask = ask })
			if not (alone and v and v.outlet ~= "auction") then
				local counted = v and G.Counted(e.i, ask)
				if counted and counted < ask then v = G.Outlet(e.i, { qty = n, ask = counted }) end
				e.net = (v and v.auction) or 0
				out[#out + 1] = e
			end
		end
	end
	table.sort(out, function(a, b)
		if a.net ~= b.net then return a.net > b.net end
		return a.i < b.i
	end)
	return out
end
function A.Posts() return ns.Once("posts", toPost) end
-- Of them, those the gold pays the deposits of, and what the first asks
-- when it pays for none (Guard.lua G.DepositsPaid). Read only.
function A.PostsPaid()
	local r = ns.Once("paid", function() return { ns.Guard.DepositsPaid(A.Posts()) } end)
	return r[1], r[2]
end

-- The green corners mark this many items at most: the ones worth selling
-- most. Marking all that could sell covered the bags (9 slots of 10).
A.CORNERS = 5

-- The items to mark in the bags: the first A.CORNERS of A.Posts, each
-- with its place in that order (1 to A.CORNERS), the order the Next step
-- key and the step after a post put them in the sell window:
-- { [itemID] = place }.
function A.SellNow()
	local set = {}
	for k, e in ipairs(A.Posts()) do
		if k > A.CORNERS then break end
		set[e.i] = set[e.i] or k
	end
	return set
end

-- A green corner with its place in the order written on it, small, in
-- the game's font (dark on the green); `place` nil hides it.
local function corner(button, place)
	local c = corners[button]
	if place and not c then
		c = button:CreateTexture(nil, "OVERLAY")
		-- Green: selling earns (the tooltip's «Vendi a» is green too).
		if c.SetColorTexture then c:SetColorTexture(GREEN[1], GREEN[2], GREEN[3], 0.95) else c:SetTexture(WHITE8) c:SetVertexColor(GREEN[1], GREEN[2], GREEN[3], 0.95) end
		c:SetSize(12, 12)
		c:SetPoint("TOPRIGHT", button, "TOPRIGHT", -1, -1)
		corners[button] = c
		local n = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		n:SetPoint("CENTER", c, "CENTER", 0, 0)
		n:SetTextColor(0.05, 0.05, 0.05)
		if n.SetDrawLayer then n:SetDrawLayer("OVERLAY", 7) end
		numbers[button] = n
	end
	local n = numbers[button]
	if c then
		if place then c:Show() else c:Hide() end
	end
	if n then
		n:SetText(place and tostring(place) or "")
		if place then n:Show() else n:Hide() end
	end
end

-- Paints the green corners while the house is open, takes them away when
-- it closes. Returns how many slots are marked. Only the windows on screen
-- are asked for their slots: the game works out the size of one never
-- opened there and then, and it would count as the addon's (Clean.lua).
function A.PaintBags()
	local frames = ns.Clean and ns.Clean.BagFrames()
	if not frames then return 0 end
	if not (ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen()) then
		for button in pairs(corners) do corner(button, nil) end
		A.marked = 0
		return 0
	end
	local sell = A.SellNow()
	local marked, seen = 0, {}
	for _, frame in ipairs(frames) do
		if type(frame.EnumerateValidItems) == "function" and frame:IsShown() then
			for _, button in frame:EnumerateValidItems() do
				local place
				if type(button) == "table" and type(button.GetBagID) == "function" then
					local info = C_Container.GetContainerItemInfo(button:GetBagID(), button:GetID())
					place = (info and not info.isBound and ns.VariantFromLink(info.hyperlink) == "") and sell[info.itemID] or nil
				end
				if type(button) == "table" then
					corner(button, place)
					seen[button] = true
				end
				if place then marked = marked + 1 end
			end
		end
	end
	for button in pairs(corners) do
		if not seen[button] then corner(button, nil) end
	end
	A.marked = marked
	return marked
end

local function paintBagsSoon() soon("bagcorners", A.PaintBags, 0.1) end

-- What is offered changed (A.Keep, Never.lua): the strip and the corners
-- follow, while the house is open.
A.Refresh = ns.Steadily(function()
	if not (ns.Items and ns.Items.AuctionOpen()) then return end
	soon("chips", A.RefreshChips, 0.1)
	paintBagsSoon()
end)

-- Keeps an item (`on`), or offers it again: the corners follow at once.
-- False for no item (or no character yet).
function A.Keep(itemID, on)
	itemID = tonumber(itemID)
	if not itemID then return false end
	local k = keptOf(on and true or false)
	if on then
		if not k then return false end
		k[itemID] = true
	elseif k then
		k[itemID] = nil
		if next(k) == nil then
			local c = ns.Char and ns.Char()
			if type(c) == "table" then c.keep = nil end
		end
	end
	if ns.Touch then ns.Touch() end
	A.Refresh()
	return true
end

-- --------------------------------------------------------------- undercut

-- Who sold under your auctions of an item, as last seen this session:
-- [itemID] = { name, at }, for the terminal's lines.
A.under = {}

-- A search a whole check of your auctions made this visit, a few minutes
-- ago (AuctionQueue.lua Q.CheckFresh): it stands as long as the check
-- does, so the Auctions tab opened again shows what it found without
-- searching again (A.CheckOwned).
local function checkStands(at)
	local Q = ns.Queue
	if not (at and Q and Q.CheckFresh) then return false end
	local fresh, since = Q.CheckFresh()
	return fresh and at >= since or false
end

-- What an auction of yours is judged on: the search a moment ago (the
-- game's or the addon's; one the last whole check made, while it stands:
-- checkStands), else your scan of this house under two hours old when it
-- is newer than that search (one older than the last search says less
-- than it). A piece of gear with a random suffix: its own
-- variant's book only (Guard.lua G.liveVariants; Scan.lua S.VariantPrice:
-- the scan's variant levels, or the last search of the variant when it is
-- newer, up to two hours old, as Guard.lua G.VariantBook takes it), no
-- other suffix. Returns "live" and the search's book ({ levels, at }),
-- "scan" and the scan (the item's row in it), "variant" and the variant's
-- levels ({ flat }), or nil when nothing tells.
local function judgedOn(info)
	local id = info.itemKey.itemID
	local G, S = ns.Guard, ns.Scan
	local variant = ns.VariantFromLink and ns.VariantFromLink(info.itemLink) or ""
	local live
	if variant ~= "" then
		live = G and G.liveVariants and G.liveVariants[id] and G.liveVariants[id][variant]
	else
		live = G and G.live and G.live[id]
	end
	local liveAt = live and tonumber(live.at) or nil
	if liveAt and (ns.Now() - liveAt <= 180 or checkStands(liveAt)) then return "live", live end
	if not S then return nil end
	if variant ~= "" then
		if not S.VariantPrice then return nil end
		local min, _, qty, flat, from, at = S.VariantPrice(id, variant)
		at = tonumber(at)
		if not (min and at and ns.Now() - at <= 2 * 3600) then return nil end
		-- (The scan that price comes from, and the searches of its house:
		-- this house's only.)
		local s = S.Current() or S.ForHouse(S.Market())
		if from == "search" then
			if ((s and s.market) or S.Market()) ~= S.Market() then return nil end
			-- That search's own levels while they are at hand (or a newer
			-- search's, that may have seen none under yours), else its
			-- lowest price and units as one level.
			if liveAt and liveAt >= at then return "live", live end
			return "variant", { flat = { min, math.max(1, math.floor(tonumber(qty) or 1)) } }
		end
		if from ~= "scan" or (liveAt and at <= liveAt) then return nil end
		if not (s and s.market == S.Market()) then return nil end
		return "variant", { flat = (type(flat) == "table" and #flat > 0) and flat or { min, 1 } }
	end
	local s = S.ForHouse(S.Market())
	local p = s and s.items and s.items[id]
	if not (type(p) == "table" and ns.Now() - (tonumber(s.at) or 0) <= 2 * 3600) then return nil end
	if liveAt and (tonumber(s.at) or 0) <= liveAt then return nil end
	return "scan", s
end

-- The cheapest price others ask for the item of one of your auctions, when
-- it is under yours, and who asks it (nil when nothing names them), from
-- what it is judged on (judgedOn). Your other characters' listings are
-- left out (the search's rows and the scan both tell them). nil when it
-- is not undercut or nothing tells. An undercut with a name is remembered
-- (Rivals.lua).
-- Third value: how many units others sell under yours (what is ahead of
-- your auction), as far as the search or the scan tells.
function A.Undercut(info)
	if type(info) ~= "table" or info.status == 1 or not info.buyoutAmount or not info.itemKey then return nil end
	local id = info.itemKey.itemID
	local mine = ns.OwnUnitPrice(info.buyoutAmount, info.quantity or 1)
	local cheapest, seller
	local ahead = 0
	local kind, from = judgedOn(info)
	if kind == "live" then
		local l = from.levels and from.levels[1]
		if l then cheapest, seller = l[1], l[3] end
		-- (The search's levels leave your characters' units out.)
		for _, x in ipairs(from.levels or {}) do
			if tonumber(x[1]) and x[1] < mine then ahead = ahead + (tonumber(x[2]) or 0) end
		end
	elseif kind == "variant" then
		-- (The scan's variant levels leave your characters' units out; they
		-- name no seller.)
		local flat = from.flat
		cheapest = tonumber(flat[1])
		for k = 1, #flat - 1, 2 do
			local unit, units = tonumber(flat[k]), tonumber(flat[k + 1]) or 0
			if unit and unit < mine then ahead = ahead + units end
		end
	elseif kind == "scan" then
		local S, s = ns.Scan, from
		local p = s.items[id]
		cheapest, seller = S.Under(s, id, mine)
		-- The scan's cheapest levels, less those only your characters sell.
		local who = S.Sellers(s, id)
		local flat = type(p[5]) == "table" and p[5] or { p[1], p[2] }
		for k = 1, #flat - 1, 2 do
			local unit, units = tonumber(flat[k]), tonumber(flat[k + 1]) or 0
			local own = who and who.levels[(k + 1) / 2] == false
			if unit and unit < mine and not own then ahead = ahead + units end
		end
	end
	if not (cheapest and cheapest < mine) then return nil end
	if seller then
		A.under[id] = { name = seller, at = ns.Now() }
		if ns.Rivals then ns.Rivals.Saw(seller, id, cheapest) end
	end
	return cheapest, seller, ahead
end

-- One of your auctions of goods that stack, at the lowest price, with
-- units listed after it at the same price: those sell first (Auctions.lua
-- A.TiedAtPost). { behind (at least how many), mine, sold (a day, when
-- known) }, or nil: undercut, alone, or nothing tells how many were there
-- when it was posted.
function A.Behind(info)
	if type(info) ~= "table" or info.status == 1 or not info.buyoutAmount or not info.itemKey then return nil end
	local before = ns.Auctions and ns.Auctions.TiedAtPost and ns.Auctions.TiedAtPost(info.auctionID)
	if not before then return nil end
	local id = info.itemKey.itemID
	local mine = ns.OwnUnitPrice(info.buyoutAmount, info.quantity or 1)
	local kind, from = judgedOn(info)
	local now = 0
	if kind == "live" then
		for _, x in ipairs(from.levels or {}) do
			if tonumber(x[1]) and x[1] < mine then return nil end
			if x[1] == mine then now = now + (tonumber(x[2]) or 0) end
		end
	elseif kind == "scan" then
		local flat = ns.Scan.ToBuy(from, id)
		for k = 1, #flat - 1, 2 do
			local unit = tonumber(flat[k])
			if unit and unit < mine then return nil end
			if unit == mine then now = now + (tonumber(flat[k + 1]) or 0) end
		end
	end
	if now <= before then return nil end
	local sold = select(3, ns.GetPrice(id))
	if ns.Guard and ns.Guard.ForeignHouse and ns.Guard.ForeignHouse() then sold = ns.Guard.SoldHere(id) end
	sold = tonumber(sold)
	return { behind = now - before, mine = mine, sold = sold and sold > 0 and sold or nil }
end

-- Why, for the row's hover.
function A.BehindLines(b)
	local hours = b.sold and b.behind / b.sold * 24
	local out = {
		{ T("A pari prezzo vende prima chi mette per ultimo", "At the same price the last one listed sells first"), AMBER },
		{ string.format(T("Almeno %d unità messe al tuo prezzo (%s) dopo la tua.", "At least %d units listed at your price (%s) after yours."), b.behind, ns.Coins(b.mine)) },
	}
	if hours and hours > 24 then
		out[3] = { string.format(T("Più di quante se ne vendono in un giorno (%s). Annullata e rimessa allo stesso prezzo torna davanti; annullando perdi il deposito.", "More than sell in a day (%s). Cancelled and posted again at the same price, it is first again; cancelling loses the deposit."), ns.Count and ns.Count(b.sold) or tostring(b.sold)) }
	elseif hours then
		out[3] = { string.format(T("Circa %d ore di vendite, poi tocca alla tua.", "About %d hours of sales, then yours."), math.max(1, math.ceil(hours - 0.05))) }
	end
	return out
end

-- What to do with one of your auctions that is undercut: { cheapest,
-- seller, ahead, mine, hold (AuctionQueue.lua Q.Hold: nil when a cancel and
-- a new post pay, else "floor", "dip", "cost" or "soon"), floor (the usual
-- price for "dip", the break-even for "cost"), sold }. nil when it is not undercut or nothing tells.
function A.Verdict(info)
	local cheapest, seller, ahead = A.Undercut(info)
	if not cheapest then return nil end
	local id = info.itemKey.itemID
	local v = { cheapest = cheapest, seller = seller, ahead = ahead or 0, mine = ns.OwnUnitPrice(info.buyoutAmount, info.quantity or 1) }
	local Q = ns.Queue
	local variant = ns.VariantFromLink and ns.VariantFromLink(info.itemLink) or ""
	if Q and Q.Hold then v.hold, v.floor, v.sold = Q.Hold(id, cheapest, v.ahead, info.quantity or 1, variant ~= "" and variant or nil) end
	return v
end

-- Why, for the row's hover: what to do and the reason, in a few lines.
function A.VerdictLines(v)
	local who = v.seller and (ns.Rivals and ns.Rivals.Short(v.seller) or v.seller) or nil
	local out = {}
	local under = string.format(T("%d in vendita sotto il tuo prezzo di %s, il più basso a %s", "%d on sale under your price of %s, the cheapest at %s"), v.ahead, ns.Coins(v.mine), ns.Coins(v.cheapest))
		.. (who and (" (" .. who .. ")") or "") .. "."
	if v.hold == "floor" then
		out[1] = { T("Aspetta: annullarla non conviene", "Wait: a cancel does not pay"), AMBER }
		out[2] = { under }
		out[3] = { string.format(T("Per passarle davanti scenderesti a %s, sotto il tuo minimo di %s.", "Getting ahead would take you to %s, under your minimum of %s."), ns.Coins(math.max(1, v.cheapest - 1)), ns.Coins(v.floor or 0)) }
	elseif v.hold == "dip" then
		out[1] = { T("Aspetta: c'è chi svende", "Wait: someone is selling low"), AMBER }
		out[2] = { under }
		out[3] = { string.format(T("Di solito si vende a %s: meglio aspettare che queste finiscano.", "It usually sells at %s: better wait until these are gone."), ns.Coins(v.floor or 0)) }
	elseif v.hold == "cost" then
		out[1] = { T("Aspetta: annullarla non conviene", "Wait: a cancel does not pay"), AMBER }
		out[2] = { under }
		out[3] = { string.format(T("Oggi si vende sotto il tuo costo: rimessa andrebbe a %s, il tuo pareggio, non sotto la più bassa.", "Today's price is under your cost: posted again it would go at %s, your break-even, not under the cheapest."), ns.Coins(v.floor or 0)) }
	elseif v.hold == "soon" then
		out[1] = { T("Aspetta: annullarla non conviene", "Wait: a cancel does not pay"), AMBER }
		out[2] = { under }
		out[3] = { string.format(T("Sono meno di un quarto di quanti se ne vendono in un giorno (%s): si vendono presto, poi tocca alla tua.", "They are under a quarter of a day's sales (%s): they sell soon, then yours does."), ns.Count and ns.Count(v.sold or 0) or tostring(v.sold)) }
	else
		out[1] = { T("Annullala e rimettila", "Cancel it and post again"), RED }
		out[2] = { under }
		out[3] = { v.floor and string.format(T("Rimetterla a %s resta sopra il tuo minimo di %s; annullando perdi il deposito.", "Posting again at %s stays above your minimum of %s; cancelling loses the deposit."), ns.Coins(math.max(1, v.cheapest - 1)), ns.Coins(v.floor))
			or T("Nessun minimo noto per questo oggetto; annullando perdi il deposito.", "No minimum known for this item; cancelling loses the deposit.") }
	end
	out[#out + 1] = { v.hold and T("Annulli col pulsante Annulla del gioco.", "You cancel with the game's Cancel button.")
		or T("Annulli col pulsante qui sotto che la nomina, o con quello del gioco.", "You cancel with the button below that names it, or the game's own."), { 0.6, 0.6, 0.6 } }
	return out
end

-- The game builds a row's tooltip again every moment it stays under the
-- mouse (its UpdateTooltip: Blizzard_AuctionHouseUtil.lua
-- LineOnEnterCallback), without the reasons: each build of an item's
-- tooltip passes through TooltipDataProcessor's post call, where they are
-- put back (A.OnItemTooltip). Once a build: `tipFor[tooltip]` is the row
-- whose reasons it holds, forgotten with its lines (OnTooltipCleared); a
-- tooltip whose clearing cannot be watched gets them on the hover only.
local tipFor, clearWatched = weak(), weak()
local function watchClear(tt)
	local known = clearWatched[tt]
	if known ~= nil then return known end
	local ok = type(tt.HookScript) == "function" and pcall(tt.HookScript, tt, "OnTooltipCleared", function(self) tipFor[self] = nil end)
	clearWatched[tt] = ok and true or false
	return clearWatched[tt]
end

local function addReasons(tt, row)
	for k, l in ipairs(reasons[row]) do
		local c = l[2] or { 1, 1, 1 }
		tt:AddLine(l[1], c[1], c[2], c[3], k > 1)
	end
	if watchClear(tt) then tipFor[tt] = row end
end

local function labelled(row)
	local label = row and labels[row]
	return reasons[row] ~= nil and label ~= nil and label:IsShown() and true or false
end

-- The hover of a row with a label: the game's tooltip, if it shows one for
-- the row, gets the reason under it; else the reason alone.
function A.RowTooltip(row)
	local tt = GameTooltip
	if not (labelled(row) and tt and tt.AddLine) then return false end
	if not (type(tt.IsShown) == "function" and tt:IsShown()) then
		tt:SetOwner(row, "ANCHOR_RIGHT")
		A.tipOwner = row
	end
	-- (Already under the game's own lines: its build put them there.)
	if tipFor[tt] ~= row then addReasons(tt, row) end
	tt:Show()
	return true
end

-- An item's tooltip built (TooltipDataProcessor's post call): when it is
-- the game's tooltip of a labelled row, at its first showing or one of its
-- refreshes, the reasons go under it again.
function A.OnItemTooltip(tt)
	if tt ~= GameTooltip or type(tt.GetOwner) ~= "function" or not tt.AddLine then return false end
	local ok, owner = pcall(tt.GetOwner, tt)
	if not (ok and labelled(owner)) then return false end
	if not watchClear(tt) or tipFor[tt] == owner then return false end
	addReasons(tt, owner)
	return true
end

local function hookHover(frame)
	if hovered[frame] or type(frame.HookScript) ~= "function" then return end
	hovered[frame] = true
	-- Added after the game's own hover script, never in place of it.
	ns.HookScript(frame, "OnEnter", function(self) ns.Safe(A.RowTooltip, self) end)
	ns.HookScript(frame, "OnLeave", function(self)
		if A.tipOwner == self and GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
		A.tipOwner = nil
	end)
end

-- Whether the auction house's own answers about an auction of yours are
-- at hand (judgedOn): a search a moment ago, your scan of this house
-- that noted who sells the item, or its variant's levels in it (your own
-- listings left out there).
local function knows(info)
	local kind, from = judgedOn(info)
	if kind == "scan" then return ns.Scan.Sellers(from, info.itemKey.itemID) ~= nil end
	return kind ~= nil
end

-- Who sells under your auctions of an item, for the app's undercut
-- notices: from your auctions the client lists, else who did lately (this
-- session, six hours; else the record, a day). nil when nothing names
-- them; false when the auction house's answers at hand say none of your
-- auctions of it the client lists is under anyone but your own
-- characters (the app, which knows no names, counts them as undercut).
function A.UndercutBy(itemID)
	if not itemID then return nil end
	local listed, known = false, true
	for _, a in ipairs(C_AuctionHouse and C_AuctionHouse.GetOwnedAuctions and C_AuctionHouse.GetOwnedAuctions() or {}) do
		if type(a) == "table" and a.itemKey and a.itemKey.itemID == itemID and a.status ~= 1 then
			listed = true
			local c, who = A.Undercut(a)
			if c then return who end
			if not knows(a) then known = false end
		end
	end
	if listed and known then return false end
	local seen = A.under[itemID]
	if seen and ns.Now() - seen.at <= 6 * 3600 then return seen.name end
	return ns.Rivals and ns.Rivals.LastOn(itemID, 86400) or nil
end

local function rowInfo(frame, elementData)
	local row = rawget(frame, "rowData")
	if type(row) == "table" then return row end
	local data = elementData
	if data == nil and type(frame.GetElementData) == "function" then
		local ok, v = pcall(frame.GetElementData, frame)
		data = ok and v or nil
	end
	-- The Auctions tab's rows hold an index into your auctions; one the
	-- list has just dropped reads as nothing.
	if type(data) == "number" and C_AuctionHouse and C_AuctionHouse.GetOwnedAuctionInfo then
		local ok, info = pcall(C_AuctionHouse.GetOwnedAuctionInfo, data)
		return ok and type(info) == "table" and info or nil
	end
	return type(data) == "table" and data or nil
end

function A.PaintRow(frame, elementData)
	if type(frame) ~= "table" then return false end
	local info = rowInfo(frame, elementData)
	local v = A.Verdict(info)
	local b = not v and A.Behind(info) or nil
	local label = labels[frame]
	if (v or b) and not label then
		-- In the bid column, which buyout-only auctions leave empty: as
		-- wide as the column and on one line, so a long price is cut short
		-- inside it rather than written over the item's name (0.10.0 ran
		-- «c'è chi vende a 24s 75c» over a long name).
		label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		local w = tonumber(PRICE_DISPLAY_WIDTH) or 120
		label:SetPoint("RIGHT", frame, "RIGHT", -(50 + 10 + w + 10 + 4), 0)
		label:SetWidth(w)
		if label.SetWordWrap then label:SetWordWrap(false) end
		if label.SetMaxLines then label:SetMaxLines(1) end
		label:SetJustifyH("RIGHT")
		label:SetTextColor(RED[1], RED[2], RED[3])
		labels[frame] = label
	end
	if not label then return false end
	if v then
		-- «Annulla · sotto: 24s 75c · Nome» in red when a cancel and a new
		-- post pay, «Aspetta · …» in amber when they do not: what to do
		-- first, so the column cuts the name short rather than the verb.
		local who = v.seller and (ns.Rivals and ns.Rivals.Short(v.seller) or v.seller) or nil
		local verb = v.hold and T("Aspetta", "Wait") or T("Annulla", "Cancel")
		local color = v.hold and AMBER or RED
		label:SetText(verb .. " · " .. string.format(T("sotto: %s", "undercut: %s"), ns.Coins(v.cheapest)) .. (who and (" · " .. who) or ""))
		label:SetTextColor(color[1], color[2], color[3])
		label:Show()
		reasons[frame] = A.VerdictLines(v)
		hookHover(frame)
		return true
	end
	if b then
		-- (Not undercut: what stands before it, and no count of it.)
		label:SetText(string.format(T("a pari prezzo, %d prima", "same price, %d first"), b.behind))
		label:SetTextColor(AMBER[1], AMBER[2], AMBER[3])
		label:Show()
		reasons[frame] = A.BehindLines(b)
		hookHover(frame)
		return false
	end
	reasons[frame] = nil
	label:Hide()
	return false
end

local function auctionsList()
	local ah = AuctionHouseFrame
	local f = type(ah) == "table" and ah.AuctionsFrame
	local list = type(f) == "table" and f.AllAuctionsList
	return f, list, type(list) == "table" and list.ScrollBox or nil
end

function A.PaintAuctions()
	local _, _, box = auctionsList()
	local n = 0
	if not N.EachRow(box, function(frame, elementData)
		if A.PaintRow(frame, elementData) then n = n + 1 end
	end) then return 0 end
	A.undercutShown = n
	return n
end

local function paintAuctionsSoon() soon("undercutlabels", A.PaintAuctions, 0.1) end

-- What the check found, in one line beside the game's Cancel button, and
-- the next auction to cancel, one click each (Cancel.lua).
function A.ShowCheckLine()
	return ns.Cancel ~= nil and ns.Cancel.Show()
end

-- The Auctions tab opened: your auctions are searched quietly (searching
-- needs no click), so the labels say what is undercut now. A whole check
-- of this visit that ended less than five minutes ago (AuctionQueue.lua
-- Q.CheckFresh) stands: its result is shown, nothing searched again; one
-- that ended incomplete is made again.
function A.CheckOwned()
	local Q = ns.Queue
	if not Q or Q.Searching() then return false end
	if Q.CheckFresh and Q.CheckFresh() then
		A.ShowCheckLine()
		return false
	end
	Q.BuildCancel()
	A.checking = true
	local ok = #Q.entries > 0 and Q.CheckAll() or false
	A.ShowCheckLine()
	return ok
end

-- A check ended: the labels and the line say what it found.
-- (The line a moment later: the seller's guard keeps the last answer, that
-- both read, just after the check has.)
ns.OnCheckEnded = function()
	A.PaintAuctions()
	soon("checkline", A.ShowCheckLine, 0.1)
end

function A.HasUndercut()
	for _, a in ipairs(C_AuctionHouse and C_AuctionHouse.GetOwnedAuctions and C_AuctionHouse.GetOwnedAuctions() or {}) do
		if A.Undercut(a) then return true end
	end
	return false
end

-- --------------------------------------------------------------- the key

-- What the game's sell window holds (the item's id, the window), nil with
-- nothing in it.
local function sellItem()
	for _, f in ipairs(sellFrames()) do
		local location = f:IsShown() and call(f, "GetItem")
		local id = location and ns.ItemAt(location)
		if id then return id, f end
	end
	return nil
end

-- Why the game would not take an item of the bags in its sell window, in
-- one plain line; nil when it would. The checks of the game's own
-- SetPostItem (Blizzard_AuctionHouseFrame.lua): a sale of several still
-- under way, an item whose data the client has not loaded yet, one the
-- auction house does not take (C_AuctionHouse.IsSellItemValid, asked
-- without the game's own error message).
function A.SellRefusal(location, itemID)
	local CA = C_AuctionHouse
	if multisell() then
		return T("Il gioco sta ancora mettendo in vendita gli altri: aspetta che finisca.", "The game is still posting the others: wait for it to finish.")
	end
	if not (type(CA) == "table" and location) then return nil end
	local Status = Enum and Enum.ItemCommodityStatus
	if type(CA.GetItemCommodityStatus) == "function" and type(Status) == "table" and Status.Unknown ~= nil then
		local ok, status = pcall(CA.GetItemCommodityStatus, location)
		if ok and status == Status.Unknown then
			return string.format(T("Il gioco non ha ancora caricato «%s»: riprova tra un attimo.", "The game has not loaded “%s” yet: try again in a moment."), A.ItemName(itemID))
		end
	end
	if type(CA.IsSellItemValid) == "function" then
		local ok, valid = pcall(CA.IsSellItemValid, location, false)
		if ok and valid == false then
			return string.format(T("La casa d'aste non accetta «%s»: resta nelle borse.", "The auction house does not take “%s”: it stays in your bags."), A.ItemName(itemID))
		end
	end
	return nil
end

-- One item of the bags put in the game's sell window, as the key does with
-- the next thing to sell (the welcome's first opportunity: Welcome.lua).
-- Its price is written by the sell window's own hook; posting stays the
-- game's button. True when the sell window holds it; else false and why,
-- said in one line (A.SellRefusal, or the window left empty). `n`: how many
-- units the step says, where it is not the sell list's number.
function A.PutToSell(itemID, n)
	if not (itemID and ns.Items and ns.Items.AuctionOpen() and ns.WriteBoxes()) then return false end
	local ah, Q = AuctionHouseFrame, ns.Queue
	if not (Q and Q.FindInBags and type(ah.SetPostItem) == "function" and ItemLocation) then return false end
	local slot = Q.FindInBags(itemID)
	if not slot then return false end
	A.lastSell = itemID
	local location = ItemLocation:CreateFromBagAndSlot(slot.bag, slot.slot)
	local why = A.SellRefusal(location, itemID)
	if not why then
		n = math.floor(tonumber(n) or 0)
		stepAsks = n >= 1 and { i = itemID, n = n } or nil
		pcall(ah.SetPostItem, ah, location)
		stepAsks = nil
		if sellItem() == itemID then return true end
		why = string.format(T("Il gioco non ha messo «%s» nella finestra di vendita: mettilo tu, col clic destro nella borsa.", "The game did not put “%s” in the sell window: put it there yourself, with a right-click in your bags."), A.ItemName(itemID))
	end
	ns.Flash(why)
	return false, why
end

-- The button of a step that sells `itemID` at the auction house: it goes in
-- the game's sell window; with it there already only the game's own button
-- is left, and its name is what is said. With no `itemID` the step is the
-- sell list's (what the key puts in: A.Next), and anything of it there will
-- do.
function A.SellButton(itemID, n)
	local now, frame = sellItem()
	if now and (now == itemID or not itemID and A.PlanQuantity(now)) and A.Side() == "sell" then
		local own = call(frame.PostButton, "GetText")
		own = type(own) == "string" and own ~= "" and own or T("Crea asta", "Create Auction")
		return { kind = "action", label = string.format(T("Ora premi «%s»", "Now press \"%s\""), own), short = own, enabled = false }
	end
	return { kind = itemID and "action" or "key", label = T("Mettilo nella finestra di vendita", "Put it in the sell window"), short = T("Vendi", "Sell"), enabled = true,
		run = itemID and function() return (A.PutToSell(itemID, n)) end or nil }
end

-- The sell page opened with nothing in it: the first thing to sell goes in
-- by itself, once a visit, as the next one does after each post; posting
-- stays the game's button. True when it did.
function A.FirstSale()
	if A.soldFirst or A.Side() ~= "sell" or A.AuctionatorTab() or not ns.WriteBoxes() or sellItem() then return false end
	local ah, Q = AuctionHouseFrame, ns.Queue
	if not (Q and Q.FindInBags and ItemLocation and type(ah.SetPostItem) == "function") then return false end
	for _, e in ipairs(A.Posts()) do
		local slot = not A.posted[e.i] and Q.FindInBags(e.i)
		if slot and not A.SellRefusal(ItemLocation:CreateFromBagAndSlot(slot.bag, slot.slot), e.i) then
			A.soldFirst = true
			return (A.PutToSell(e.i))
		end
	end
	return false
end

-- Which side of the game's window shows: "sell" (a sell view), "auctions"
-- (your auctions), "buy" (the search, its results, a buy page, or a
-- window of another addon over it). The game's display mode where the
-- client tells it, else the sell views shown.
function A.Side()
	local ah = AuctionHouseFrame
	if type(ah) ~= "table" then return nil end
	local M = AuctionHouseFrameDisplayMode
	if type(ah.GetDisplayMode) == "function" and type(M) == "table" then
		local ok, mode = pcall(ah.GetDisplayMode, ah)
		if ok and mode ~= nil then
			if mode == M.CommoditiesSell or mode == M.ItemSell or (M.WoWTokenSell ~= nil and mode == M.WoWTokenSell) then return "sell" end
			if mode == M.Auctions then return "auctions" end
			if mode == M.Buy or mode == M.CommoditiesBuy or mode == M.ItemBuy then return "buy" end
		end
	end
	for _, f in ipairs(sellFrames()) do
		if type(f.IsShown) == "function" and f:IsShown() then return "sell" end
	end
	local auctions = ah.AuctionsFrame
	if type(auctions) == "table" and type(auctions.IsShown) == "function" and auctions:IsShown() then return "auctions" end
	return "buy"
end

-- Which of Auctionator's tabs shows over the game's window: "selling",
-- "cancelling", "shopping", or nil (none of them, or no Auctionator).
-- Auctionator names the frame of each tab (AuctionatorSellingFrame,
-- AuctionatorCancellingFrame, AuctionatorShoppingFrame, in its tab list
-- for this client); a release that names them otherwise reads as nil, and
-- the key serves the game's window as before. Its tabs leave the game
-- without a display mode, which A.Side reads as the buy side.
local AUCTIONATOR_TABS = { { "selling", "AuctionatorSellingFrame" }, { "cancelling", "AuctionatorCancellingFrame" }, { "shopping", "AuctionatorShoppingFrame" } }
function A.AuctionatorTab()
	for _, t in ipairs(AUCTIONATOR_TABS) do
		local f = _G[t[2]]
		if type(f) == "table" and type(f.IsVisible) == "function" then
			local ok, on = pcall(f.IsVisible, f)
			if ok and on then return t[1] end
		end
	end
	return nil
end

-- The item in Auctionator's sale box, when its Selling tab holds one of
-- the bags (the same fields the guard reads beside it: Guard.lua).
local function auctionatorSaleItem()
	local tab = AuctionatorSellingFrame
	local box = type(tab) == "table" and tab.SaleItemFrame
	local info = type(box) == "table" and box.itemInfo
	if type(info) ~= "table" then return nil end
	if type(info.itemKey) == "table" and tonumber(info.itemKey.itemID) then return tonumber(info.itemKey.itemID) end
	return type(info.itemLink) == "string" and tonumber(info.itemLink:match("item:(%d+)")) or nil
end

-- The key's buy step: with Auctionator, the whole list searched in its
-- Shopping tab once a visit (then the key moves on); without, the next
-- line of the strip searched in the game's window.
local function buyStep(lines)
	if #lines == 0 then return nil end
	local Au = ns.Auctionator
	if not A.recipe and Au and Au.CanShop() then
		-- What is followed first (Follow.lua), its own search once a visit.
		local rec = not A.followed and ns.Follow and ns.Follow.Rec()
		if rec then
			A.followed = true
			local did = A.OpenRecipe(rec)
			if did then return did end
		end
		if A.shopped then return nil end
		A.ShopToday(lines)
		return "auctionator"
	end
	local onPage = pageItem()
	-- The line that opened by itself a moment ago is the one this press was
	-- for.
	local own = A.byItself
	A.byItself = nil
	if own and own.i == onPage and A.lastChip == onPage and ns.Now() - own.at < A.HABIT and A.Line(onPage) then return "search" end
	local current = (onPage and A.Line(onPage)) and onPage or A.lastChip
	local pick = lines[1]
	for i, e in ipairs(lines) do
		if e.i == current then pick = lines[i % #lines + 1] end
	end
	A.Search(pick)
	return "search"
end

-- The key's sell step: the posts as the green corners rank them (the most
-- gold first, none a profession never read may need), the next one put in
-- the game's sell window. One the game does not take is said, not
-- counted ("said"): the next press goes on to the one after it.
local function sellStep()
	local ah, Q = AuctionHouseFrame, ns.Queue
	local posts = A.Posts()
	if not (#posts > 0 and Q and type(ah.SetPostItem) == "function" and ItemLocation) then return nil end
	local now = sellItem()
	local pick = posts[1]
	for i, e in ipairs(posts) do
		if e.i == (now or A.lastSell) then pick = posts[i % #posts + 1] end
	end
	if not Q.FindInBags(pick.i) then return nil end
	local ok, why = A.PutToSell(pick.i)
	if ok then return "sell" end
	return why and "said" or nil
end

-- The key on Auctionator's Selling or Cancelling tab: it stays there and
-- says the next item to sell (the corners' order: what is left to post,
-- the one after what Auctionator's sale box holds), how many and at what
-- price, and how it goes in Auctionator's sale box: an Alt-click in the
-- bags, its own shortcut (the Selling tab also takes a click in its bag
-- list, or a drag). Auctionator's Post button posts. Always "said".
local function auctionatorSellStep()
	local posts = {}
	for _, e in ipairs(A.Posts()) do
		if not A.posted[e.i] then posts[#posts + 1] = e end
	end
	if #posts == 0 then
		ns.Flash(T("Niente da vendere dalle borse oggi: in Auctionator scegli tu cosa mettere in vendita.", "Nothing to sell from your bags today: in Auctionator you pick what to post."))
		return "said"
	end
	local held = auctionatorSaleItem()
	local pick = posts[1]
	for i, e in ipairs(posts) do
		if e.i == (held or A.lastSaid) then pick = posts[i % #posts + 1] end
	end
	A.lastSaid = pick.i
	local n = A.PlanQuantity(pick.i) or math.max(1, math.floor(tonumber(pick.need) or 1))
	local G = ns.Guard
	local s = G and G.SellPrice and G.SellPrice(pick.i, n)
	local place = A.SellNow()[pick.i]
	-- (The client's own name: the one the bags show.)
	local name = (ns.Items and ns.Items.Name(pick.i, pick.name)) or ("#" .. tostring(pick.i))
	local what = (s and s.price) and string.format(T("%d × %s a %s l'uno", "%d × %s at %s each"), n, ns.Plain(name), ns.Coins(s.price))
		or string.format("%d × %s", n, ns.Plain(name))
	local corner = place and string.format(T(" (angolo verde %d)", " (green corner %d)"), place) or ""
	ns.Flash(string.format(T("Prossimo: %s. Alt+clic nella borsa%s e lo metti in vendita con Auctionator.", "Next: %s. Alt+click it in your bags%s and post it with Auctionator."), what, corner))
	return "said"
end

-- The Next step key at the auction house, on the game's window: the buy
-- page's quantity, then the side you are on first (the sell views: the
-- next thing to sell put in the game's sell window; else the next line of
-- the list searched, or with Auctionator today's list in its Shopping tab
-- once), then the other side, else the Auctions tab for undercuts. On
-- Auctionator's Selling or Cancelling tab it switches nothing: it says
-- the next thing to sell. nil away from the auction house. `want`: "sell"
-- when the one action is a sale (Session.lua S.KeySide): that side first.
function A.Next(want)
	if not (ns.Items and ns.Items.AuctionOpen()) then return nil end
	local tab = A.AuctionatorTab()
	if tab == "selling" or tab == "cancelling" then return auctionatorSellStep() end
	local side = A.Side()
	-- The shopping list beside the window: its next line (Basket.lua).
	if ns.Basket and not (side == "sell" or want == "sell") then
		local did = ns.Basket.Next()
		if did then return did end
	end
	-- Writing in the game's windows off: the step is said, not done.
	if not ns.WriteBoxes() then
		local lines = A.Lines()
		local posts = (side == "sell" or #lines == 0) and A.Posts() or {}
		local sell = posts[1] and (side == "sell" or #lines == 0)
		local name = sell and posts[1].name or (lines[1] and lines[1].name)
		ns.Flash(name and string.format(sell and T("Prossimo: metti in vendita «%s».", "Next: sell “%s”.") or T("Prossimo: cerca «%s».", "Next: search “%s”."), ns.Plain(name))
			or T("La scrittura nelle finestre del gioco è spenta: lo riaccendi in Opzioni › Avanzate.", "Writing in the game's windows is off: turn it back on in Options › Advanced."))
		return "off"
	end
	local f, d = buyPage()
	local onPage = shownItem(f)
	if onPage and A.Line(onPage) and type(d.QuantityInput) == "table" then
		local before = d.QuantityInput:GetQuantity()
		A.WriteBuyQuantity(onPage)
		if d.QuantityInput:GetQuantity() ~= before then return "quantity" end
	end
	local lines, sets = A.Lines()
	-- The goods just made of a recipe followed: put in the sell window.
	local made = want == "sell" and ns.Follow and ns.Follow.ToSell()
	if made and sellItem() ~= made and A.PutToSell(made) then return "sell" end
	local first, second = function() return buyStep(lines) end, sellStep
	if side == "sell" or want == "sell" then first, second = sellStep, function() return buyStep(lines) end end
	local did = first() or second()
	if did then return did end
	if A.HasUndercut() and ns.Items.Page("Auctions") then return "auctions" end
	-- Nothing left to do: the bargains there are now (Spots.lua).
	if not A.recipe and #lines == 0 and ns.Spots and ns.Spots.Due() and ns.Spots.Check() then return "bargains" end
	-- Today's list already in Auctionator's Shopping tab: bought there. A
	-- planned craft held back (no complete set) says why; the path, its
	-- next step or what the gold lacks.
	local why = (A.shopped and #lines > 0 and not A.recipe) and T("La lista di oggi è nella scheda Shopping di Auctionator: compri coi suoi pulsanti.", "Today's list is in Auctionator's Shopping tab: you buy with its buttons.") or nil
	why = why or (sets and ((ns.Sets and ns.Sets.WhyLine(sets)) or (not A.recipe and A.PathLine(sets))))
	ns.Flash(why or T("Niente da comprare, vendere o annullare qui.", "Nothing to buy, sell or cancel here."))
	return "idle"
end

-- ----------------------------------------------------------- after a post

-- When the game says an auction was created (AUCTION_HOUSE_AUCTION_CREATED:
-- the server took the post), the next item of the sell order, the green
-- corners' order, goes in the game's sell window with its price written
-- (the sell window's own hook writes it): only the game's Post click is
-- left. It never posts. The game's SetPostItem is its own Lua
-- (Blizzard_AuctionHouseFrame.lua); the client's API marks none of the
-- functions it calls as wanting a click (only posting, buying and
-- cancelling do), and the Next step key already calls it. Should the game
-- ever block it, the writing in its windows turns itself off (ns.Blocked)
-- and this step with it.

-- The items a post of this visit left nothing of on the sell list (never
-- put in again by this step), the post the player just made, as the
-- game's post functions were called, and whether one of them was put in
-- by the addon (`served`).
A.posted = {}
A.lastPost, A.served = nil, nil

-- The next item to put in after a post: the first of the sell order
-- (A.Posts, the corners' order: what is left to post) that the bags hold.
function A.NextPost()
	local Q = ns.Queue
	if not (Q and Q.FindInBags) then return nil end
	for _, e in ipairs(A.Posts()) do
		if not A.posted[e.i] and Q.FindInBags(e.i) then return e end
	end
	return nil
end

-- The step after a post. Returns "next" and the line put in, or nil and
-- why not: "off" (writing in the game's windows off), "closed", "side"
-- (the window is not on a sell view: the player moved on, or another
-- addon's tab), "busy" (the game still posts several), "held" (the sell
-- window holds an item: units left to post, or the player's own pick),
-- "done" (nothing left to post this visit), "refused".
function A.AfterPost()
	if not ns.WriteBoxes() then return nil, "off" end
	if not (ns.Items and ns.Items.AuctionOpen()) then return nil, "closed" end
	if A.Side() ~= "sell" then return nil, "side" end
	if multisell() then return nil, "busy" end
	if sellItem() then return nil, "held" end
	local e = A.NextPost()
	if not e then
		-- The last of the order the addon put in is posted: said once.
		if A.served then
			A.served = nil
			-- (And what comes now.)
			ns.Home.Soon("posted", function()
				local after = ns.Session.Onward()
				ns.Flash(T("Tutto quello da vendere oggi è in vendita.", "Everything to sell today is up for sale.") .. (after and " " .. string.format(T("Adesso: %s", "Now: %s"), after.title) .. "." or ""))
			end)
		end
		return nil, "done"
	end
	if not A.PutToSell(e.i) then return nil, "refused" end
	return "next", e
end

-- A moment after the game confirmed a post (it empties its sell window
-- first): the post is in the record of your auctions by then, whichever
-- handler of the event ran first (Auctions.lua), so the sell list counts
-- it. The item is done for this visit when nothing of it is left to post;
-- a post of fewer units than that (the player's own number, or a client
-- that takes one stack a post) leaves the rest, and it goes in again. Counted by the sell
-- list alone: the same post confirmed twice, or several auctions of one
-- post (the game's multisell), take nothing more off.
local function afterCreated()
	local p = A.lastPost
	if p and not A.PlanQuantity(p.i) then A.posted[p.i] = true end
	if ns.PostKey then ns.PostKey.Confirmed() end
	A.AfterPost()
end

-- The game confirmed a post: the step after it follows a moment later.
function A.OnAuctionCreated()
	local p = A.lastPost
	if not (p and ns.Now() - p.at <= 30) then return end
	-- An item the addon put in the sell window (this step or the key).
	if p.i == A.lastSell then A.served = true end
	soon("afterpost", afterCreated, 0.3)
end

-- Which item the player posts, from the game's post functions (watched
-- after they run: hooksecurefunc taints nothing), whichever window called
-- them.
if hooksecurefunc and C_AuctionHouse then
	local function posting(location)
		local id = ns.ItemAt(location)
		if id then A.lastPost = { i = id, at = ns.Now() } end
	end
	for _, name in ipairs({ "PostCommodity", "PostItem" }) do
		if type(C_AuctionHouse[name]) == "function" then
			ns.HookGame(C_AuctionHouse, name, function(location) ns.Safe(posting, location) end)
		end
	end
end

-- ---------------------------------------------------------------- attach

function A.Attach()
	N.Try("auction:chips", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "AuctionHouseFrame.SearchBar", "table" } })
		if missing then return false, missing end
		if N.Missing({ { "AuctionHouseFrame.SelectBrowseResult", "function" } }) and N.Missing({ { "AuctionHouseFrame.SetSearchText", "function" }, { "AuctionHouseFrame.SearchBar.StartSearch", "function" } }) then
			return false, "AuctionHouseFrame.SelectBrowseResult"
		end
		A.BuildStrip()
		return true
	end)
	N.Try("auction:buy", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "AuctionHouseFrame.SelectBrowseResult", "function" }, { "AuctionHouseFrame.CommoditiesBuyFrame.GetItemID", "function" },
			{ "AuctionHouseFrame.CommoditiesBuyFrame.BuyDisplay.QuantityInput.GetQuantity", "function" } })
		if missing then return false, missing end
		if N.Missing({ { "AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged", "string" }, { "AuctionHouseFrame.TriggerEvent", "function" } })
			and N.Missing({ { "AuctionHouseFrame.CommoditiesBuyFrame.BuyDisplay.QuantityInput.SetQuantity", "function" } }) then
			return false, "AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged"
		end
		local ah = AuctionHouseFrame
		N.Hook(ah, "SelectBrowseResult", function(_, result)
			local key = type(result) == "table" and result.itemKey
			local id = type(key) == "table" and key.itemID or nil
			A.WriteBuyQuantity(id)
			if A.page ~= id then
				A.page = id
				soon("chips", A.RefreshChips, 0.2)
			end
		end)
		-- Back to the list: no item's page is open.
		if type(ah.SetDisplayMode) == "function" then
			N.Hook(ah, "SetDisplayMode", function(_, mode)
				if A.page and AuctionHouseFrameDisplayMode and mode == AuctionHouseFrameDisplayMode.Buy then
					A.page = nil
					soon("chips", A.RefreshChips, 0.2)
				end
				soon("firstsale", A.FirstSale, 0.1)
			end)
		end
		N.Hook(ah.CommoditiesBuyFrame.BuyDisplay, "SetPrice", function(_, unitPrice) A.UpdateCeiling(unitPrice) end)
		-- A new question, its price not known yet.
		N.Hook(ah.BuyDialog, "SetItemID", function() A.QuoteLine() end)
		return true
	end)
	N.Try("auction:itembuy", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "AuctionHouseFrame.ItemBuyFrame.SetItemKey", "function" }, { "AuctionHouseFrame.ItemBuyFrame.SetAuction", "function" }, { "AuctionHouseFrame.ItemBuyFrame.ItemDisplay", "table" } })
		if missing then return false, missing end
		local f = AuctionHouseFrame.ItemBuyFrame
		local function draw() soon("itemceiling", A.UpdateItemCeiling, 0.05) end
		for _, name in ipairs({ "SetItemKey", "SetAuction", "ResetPrice" }) do
			if type(f[name]) == "function" then N.Hook(f, name, draw) end
		end
		return true
	end)
	N.Try("auction:sell", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local frames = sellFrames()
		if #frames == 0 then return false, "AuctionHouseFrame.CommoditiesSellFrame.PriceInput" end
		local hooked = 0
		for _, f in ipairs(frames) do
			if type(f.PriceInput.SetAmount) == "function" and N.Hook(f, "SetItem", function(self, location) A.OnSellItem(self, location) end) then hooked = hooked + 1 end
		end
		if hooked == 0 then return false, "AuctionHouseFrame.CommoditiesSellFrame.SetItem" end
		if ns.Guard and ns.Guard.Attach then ns.Guard.Attach() end
		return true
	end)
	N.Try("auction:undercut", function()
		local wait = notLoaded()
		if wait then return "wait", wait end
		local missing = N.Missing({ { "AuctionHouseFrame.AuctionsFrame.AllAuctionsList.ScrollBox.ForEachFrame", "function" } })
		if missing then return false, missing end
		local f, _, box = auctionsList()
		if ScrollUtil and type(ScrollUtil.AddInitializedFrameCallback) == "function" then
			ScrollUtil.AddInitializedFrameCallback(box, function() paintAuctionsSoon() end, A)
		end
		-- The rows' reasons back on each build of their tooltip.
		if not A.tipHooked and TooltipDataProcessor and type(TooltipDataProcessor.AddTooltipPostCall) == "function" and Enum and Enum.TooltipDataType then
			A.tipHooked = true
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt) ns.Safe(A.OnItemTooltip, tt) end)
		end
		if type(f.HookScript) == "function" then
			ns.HookScript(f, "OnShow", function()
				ns.Safe(A.CheckOwned)
				paintAuctionsSoon()
			end)
		end
		return true
	end)
	if ns.PostKey then ns.PostKey.Attach() end
end

local function attachBags()
	N.Try("auction:bags", function()
		if not (ns.Clean and ns.Clean.BagFrames()) then return false, "ContainerFrameContainer.ContainerFrames" end
		-- Bags opened while the house is open are painted too.
		if type(ContainerFrame_GenerateFrame) == "function" and hooksecurefunc then
			ns.HookGame("ContainerFrame_GenerateFrame", function() paintBagsSoon() end)
		end
		return true
	end)
end

-- -------------------------------------------------------------- events

ns.On("PLAYER_LOGIN", function() attachBags() end)
ns.On("ADDON_LOADED", function(_, name)
	if name == "Blizzard_AuctionHouseUI" then A.Attach() end
end)
ns.On("AUCTION_HOUSE_SHOW", function()
	A.Attach()
	attachBags()
	A.lastChip, A.written, A.writtenItem = nil, nil, nil
	A.opened, A.byItself, going = nil, nil, nil
	-- A new visit: the whole list, and the key's search in Auctionator's
	-- Shopping tab still to do; nothing posted yet.
	A.recipe, A.shopped, A.followed = nil, nil, nil
	A.posted, A.lastPost, A.served, A.lastSaid, A.soldFirst = {}, nil, nil, nil, nil
	-- The path's next step joins the buy list (Leveling.lua), so the strip
	-- has its shopping too.
	if ns.Leveling and ns.Leveling.AutoSend then ns.Safe(ns.Leveling.AutoSend) end
	-- What the player follows (Follow.lua): the strip on its materials alone,
	-- «Tutta la lista» one click away.
	local Au = ns.Auctionator
	if ns.Follow and not (Au and Au.CanShop()) then
		A.recipe = ns.Follow.Rec()
		-- (One recipe remembered for here and followed: it is on the strip.)
		local K = ns.NativeCraft
		local mem = A.recipe and not A.recipe.follow and K and K.Remembered and K.Remembered()
		if mem and not mem.recipes and ns.Follow.Left(mem.spell) then K.ForgetRemembered() end
	end
	A.RefreshChips()
	later(A.PaintBags, 0.3)
	-- The self-test the app reads says how this visit attached.
	if ns.Selftest then
		later(function()
			if ns.Later then ns.Later("selftest", function(pause) ns.Selftest(true, pause) end) else ns.Selftest(true) end
		end, 1)
	end
end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	A.checking, A.recipe, A.shopped, A.followed = nil, nil, nil, nil
	going = nil
	if (A.marked or 0) > 0 then A.PaintBags() end
end)
ns.On("BAG_UPDATE_DELAYED", function()
	if ns.Items and ns.Items.AuctionOpen() then
		paintBagsSoon()
		soon("chips", A.RefreshChips, 0.2)
	end
end)
-- A purchase from any window: the line leaves the strip, and on the buy
-- page the rest of it goes back in the quantity box (the game resets it
-- to 1 after a purchase).
-- The last line of a profession's step bought: the next profession's step
-- takes its place at once, without closing the window.
local function bought()
	if ns.Leveling and ns.Leveling.AutoSend then ns.Safe(ns.Leveling.AutoSend) end
	A.RefreshChips()
end
-- (The game's own dialog closes, its page searches the item again and the
-- list is worked out anew first: the next line opens a moment later,
-- A.GoOn.)
local function goOnFrom()
	local id = pageItem()
	local g = id and id == A.lastChip and { i = id, recipe = A.recipe ~= nil } or nil
	going = g
	if not g then return end
	later(function()
		g.ready = true
		if going == g then A.GoOn(g.fresh) end
	end, A.GO_ON)
end
ns.On("COMMODITY_PURCHASE_SUCCEEDED", function()
	later(function()
		bought()
		A.WriteBuyQuantity()
	end, 0.2)
	goOnFrom()
end)
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function()
	later(function()
		bought()
		A.UpdateItemCeiling()
	end, 0.2)
	goOnFrom()
end)
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
	later(function()
		A.OnSellResults(itemID)
		-- What the search found decides which sets can be completed (once
		-- for answers that come together: the quiet check of your
		-- auctions, a page's own updates).
		if A.bar and ns.Items and ns.Items.AuctionOpen() then soon("chips", A.RefreshChips, 0.2) end
		A.WriteBuyQuantity(itemID)
		if going and going.i == itemID then
			going.fresh = true
			if going.ready then A.GoOn(true) end
		end
		paintAuctionsSoon()
	end, 0.05)
end)
-- A search of the game's own may show a bargain, or that one is gone
-- (Spots.lua).
for _, event in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" }) do
	ns.On(event, function() if A.bar and ns.Items and ns.Items.AuctionOpen() then soon("chips", A.RefreshChips, 0.2) end end)
end
-- The gold of the moment pays the sets: the chips follow it.
ns.On("PLAYER_MONEY", function()
	if ns.Items and ns.Items.AuctionOpen() then soon("chips", A.RefreshChips, 0.2) end
end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	later(function()
		if type(itemKey) == "table" then A.OnSellResults(itemKey.itemID) end
		A.UpdateItemCeiling()
		paintAuctionsSoon()
	end, 0.05)
end)
-- (A moment later: the game's own question has the price by then.)
ns.On("COMMODITY_PRICE_UPDATED", function(_, _, total) later(function() A.QuoteLine(total) end) end)
for _, event in ipairs({ "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_FAILED" }) do
	ns.On(event, function() A.QuoteLine() end)
end
ns.On("OWNED_AUCTIONS_UPDATED", function() paintAuctionsSoon() end)
-- A post confirmed: the next item to sell goes in the sell window. Several
-- posted at once (the game's multisell): once the last is created.
ns.On("AUCTION_HOUSE_AUCTION_CREATED", function() A.OnAuctionCreated() end)
ns.On("AUCTION_MULTISELL_UPDATE", function(_, created, total)
	if tonumber(created) and created == total then soon("afterpost", afterCreated, 0.3) end
end)
-- Your auctions arrived after the Auctions tab opened: they are searched now.
ns.OnOwnedArrived = function()
	local Q = ns.Queue
	if A.checking and Q and Q.mode == "cancel" and #Q.entries > 0 and not Q.Searching() then
		local untouched = true
		for _, e in ipairs(Q.entries) do if e.results then untouched = false end end
		if untouched then Q.CheckAll() end
	end
end
