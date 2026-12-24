-- Azeroth Capital — "Never this item": what the player never wants offered,
-- to buy, to sell or to craft.
--
-- Chosen with a right click on a row of Today or of the terminal's lists
-- (N.Menu) or with /ac never <item>; taken back from the list the options
-- open (N.ShowList). One list with the app's own (Today, "Never this item"):
-- each choice is saved with its time, `never` = { [itemID] = when } for the
-- account, the time negative once the item is allowed again; the app reads
-- it at its next import and says in its data when it last took each item
-- in (`excludedAt`), so of the two choices on an item the latest one holds.
--
-- An item on the list leaves Today, the terminal's lists, the shopping, the
-- list to post, the tooltip's advice and the path to 300 (no recipe that
-- makes it or asks for it) at once.

local _, ns = ...
local N = {}
ns.Never = N

-- The most items the list holds; one more is not taken, and said (N.Choose):
-- what the player chose is never dropped behind his back. Only a choice
-- that holds no more goes, the oldest first, to make room (one taken back
-- is kept for the app to read).
local MAX_KEPT = 300
N.MAX = MAX_KEPT

local function num(v) return tonumber(v) or 0 end
local function T(it, en) return ns.T(it, en) end

-- ---------------------------------------------------------------- the list

local kept = { version = 0 }

local function choices(create)
	local db = ns.db
	if type(db) ~= "table" then return nil end
	if type(db.never) ~= "table" then
		if not create then return nil end
		db.never = {}
	end
	return db.never
end

-- The items never to offer now: the app's list, and over it each choice
-- made in game after the app last took that item in. { [itemID] = true };
-- shared, read only.
function N.Items()
	local mine, d = choices(), ns.AppData and ns.AppData() or nil
	if kept.set and kept.mine == mine and kept.d == d then return kept.set end
	local set = {}
	local app = d and type(d.excluded) == "table" and d.excluded or {}
	local at = d and type(d.excludedAt) == "table" and d.excludedAt or {}
	for id, on in pairs(app) do if on and tonumber(id) then set[tonumber(id)] = true end end
	for id, when in pairs(mine or {}) do
		id, when = tonumber(id), tonumber(when)
		if id and when and when ~= 0 and math.abs(when) > num(at[id]) then set[id] = when > 0 or nil end
	end
	kept.mine, kept.d, kept.set = mine, d, set
	kept.version = kept.version + 1
	return set
end

function N.Is(itemID)
	itemID = tonumber(itemID)
	return itemID ~= nil and N.Items()[itemID] == true
end

-- Changes with the list: for what is kept by a key of its own.
function N.Stamp()
	N.Items()
	return kept.version
end

-- Never the item (`on`), or offered again. Every list follows at once.
-- Second value: how many the list holds now; false and "full" when it
-- cannot take another.
function N.Set(itemID, on)
	itemID = tonumber(itemID)
	local all = itemID and choices(true)
	if not all then return false end
	-- The others: how many hold, and those that do not (taken back, here or
	-- in the app since).
	local set, count, back = N.Items(), 0, {}
	for id, when in pairs(all) do
		if id ~= itemID then
			if num(when) > 0 and set[id] then count = count + 1 else back[#back + 1] = { id, math.abs(num(when)) } end
		end
	end
	if on and count >= MAX_KEPT then return false, "full" end
	-- (Later than the app's own choice on it, whatever the two clocks say.)
	local d = ns.AppData and ns.AppData()
	local app = d and type(d.excludedAt) == "table" and num(d.excludedAt[itemID]) or 0
	local at = math.max(ns.Now(), app + 1)
	all[itemID] = on and at or -at
	local over = count + #back + 1 - MAX_KEPT
	if over > 0 then
		table.sort(back, function(a, b) return a[2] < b[2] end)
		for i = 1, math.min(over, #back) do all[back[i][1]] = nil end
	end
	if on then count = count + 1 end
	kept.set = nil
	ns.Touch()
	if ns.Vendor and ns.Vendor.Rebuild then ns.Safe(ns.Vendor.Rebuild) end
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
	if ns.Hud and ns.Hud.Refresh then ns.Safe(ns.Hud.Refresh) end
	if ns.NativeAuction then ns.Safe(ns.NativeAuction.Refresh) end
	if N.frame and N.frame:IsShown() then N.FillList() end
	if ns.Options and ns.Options.Refresh then ns.Safe(ns.Options.Refresh) end
	return true, count
end

function N.Name(itemID)
	return (ns.Items and ns.Items.Name(itemID)) or ("#" .. tostring(itemID))
end

-- The items never offered, by name.
function N.List()
	local out = {}
	for id in pairs(N.Items()) do out[#out + 1] = { i = id, name = N.Name(id) } end
	table.sort(out, function(a, b)
		if a.name ~= b.name then return a.name < b.name end
		return a.i < b.i
	end)
	return out
end

-- -------------------------------------------------- out of the app's lists

-- The rows of `list` whose item (`i`) may be offered: `list` itself while
-- nothing of it is left out.
function N.Without(list)
	local set = N.Items()
	if type(list) ~= "table" or next(set) == nil then return list end
	local out, cut = {}, false
	for _, l in ipairs(list) do
		if type(l) == "table" and set[tonumber(l.i) or 0] then cut = true else out[#out + 1] = l end
	end
	return cut and out or list
end

-- Whether a recipe makes the item or asks for it: { out, r } of its
-- schematic.
function N.InRecipe(rec)
	local set = N.Items()
	if type(rec) ~= "table" or next(set) == nil then return false end
	if set[tonumber(rec.out) or 0] then return true end
	for _, g in ipairs(type(rec.r) == "table" and rec.r or {}) do
		if type(g) == "table" and set[tonumber(g[1]) or 0] then return true end
	end
	return false
end

-- A character's lists from the app without what is never to be offered:
-- its lines, the crafts that make it or ask for it (their other
-- materials go with them: Sets.lua buys by craft), and the first step of
-- the day's plan when it is one of these. The same table while nothing is
-- left out; worked out once a list and a choice.
local LISTS = { "shopping", "posts", "deals", "carry", "resales" }
local filtered = {}
local function schematic(spell)
	local known = ns.db and type(ns.db.schematics) == "table" and ns.db.schematics or {}
	return known[tonumber(spell) or 0]
end
function N.Filter(lists)
	local set = N.Items()
	if type(lists) ~= "table" or next(set) == nil then return lists end
	if filtered.of == lists and filtered.set == set then return filtered.out end
	local out = {}
	for k, v in pairs(lists) do out[k] = v end
	for _, k in ipairs(LISTS) do out[k] = N.Without(lists[k]) end
	if type(lists.crafts) == "table" then
		local uses, crafts = {}, {}
		for _, l in ipairs(type(lists.shopping) == "table" and lists.shopping or {}) do
			if type(l) == "table" and set[tonumber(l.i) or 0] then
				for _, u in ipairs(type(l.u) == "table" and l.u or {}) do
					if type(u) == "table" and tonumber(u.s) then uses[tonumber(u.s)] = true end
				end
			end
		end
		for _, k in ipairs(lists.crafts) do
			local spell = type(k) == "table" and tonumber(k.spell)
			if not (spell and (uses[spell] or N.InRecipe(schematic(spell)))) then crafts[#crafts + 1] = k end
		end
		out.crafts = crafts
	end
	local first = type(lists.today) == "table" and lists.today.first
	if type(first) == "table" and (set[tonumber(first.i) or 0] or N.InRecipe(schematic(first.s))) then
		out.today = {}
		for k, v in pairs(lists.today) do if k ~= "first" then out.today[k] = v end end
	end
	filtered.of, filtered.set, filtered.out = lists, set, out
	return out
end

-- The app's stock for the weekly reset, without what is never to be
-- offered: its rows of the item, and those whose recipe asks for it. nil
-- without one.
function N.ResetLines()
	local d = ns.AppData and ns.AppData()
	local lines = d and type(d.reset) == "table" and type(d.reset.lines) == "table" and d.reset.lines or nil
	if not lines or next(N.Items()) == nil then return lines end
	local out = {}
	for _, l in ipairs(N.Without(lines)) do
		if type(l) == "table" and not N.InRecipe(schematic(l.spell)) then out[#out + 1] = l end
	end
	return out
end

-- ------------------------------------------------------------- the words

-- Never the item, said; or offered again. The list full, that is said in
-- its place: with the last one it takes, and with each it does not.
function N.Choose(itemID, on)
	local ok, count = N.Set(itemID, on)
	local name = N.Name(itemID)
	if not ok then
		if count == "full" then
			ns.Print(string.format(T("«%s»: non aggiunto. L'elenco è pieno (%d oggetti): riproponine prima uno, da Opzioni, Avanzate, o /ac never.", "“%s”: not added. The list is full (%d items): offer one of them again first, from Options, Advanced, or /ac never."), name, MAX_KEPT))
		end
		return false
	end
	ns.Print(string.format(on and T("«%s»: non te lo propongo più, né da comprare né da vendere né da creare. Per cambiare idea: Opzioni, Avanzate, o /ac never.", "“%s”: never offered again, to buy, to sell or to craft. To change your mind: Options, Advanced, or /ac never.")
		or T("«%s»: di nuovo proposto, quando conviene.", "“%s”: offered again, when it pays."), name))
	if on and count >= MAX_KEPT then
		ns.Print(string.format(T("Con questo l'elenco è pieno: %d oggetti. Per aggiungerne un altro, prima riproponine uno.", "With this one the list is full: %d items. To add another, offer one of them again first."), MAX_KEPT))
	end
	return true
end

-- The line a row's tooltip ends with.
function N.Hint()
	if ns.Items and ns.Items.AuctionOpen() then
		return T("Clic destro: la sua pagina all'asta, o mai più questo oggetto · Maiusc-clic: in chat", "Right-click: its auction page, or never this item · Shift-click: into the chat")
	end
	return T("Clic destro: copia il nome, o mai più questo oggetto · Maiusc-clic: in chat", "Right-click: copy its name, or never this item · Shift-click: into the chat")
end

-- --------------------------------------------------------------- the menu

local BACKDROP = BackdropTemplateMixin and "BackdropTemplate" or nil
local menu

local function surface(f)
	local Th = ns.Theme
	if Th and Th.Surface then Th.Surface(f, "window") end
end

local function button(parent, width)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	if ns.Theme then ns.Theme.Button(b) end
	b:SetSize(width, 22)
	return b
end

local function buildMenu()
	local f = CreateFrame("Frame", "AzerothCapitalItemMenu", UIParent, BACKDROP)
	surface(f)
	f:SetSize(236, 108)
	f:SetFrameStrata("DIALOG")
	if f.SetClampedToScreen then f:SetClampedToScreen(true) end
	f:EnableMouse(true)
	if ns.Windows and ns.Windows.Escape then ns.Windows.Escape("AzerothCapitalItemMenu") end
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -9)
	f.title:SetWidth(216)
	f.title:SetJustifyH("LEFT")
	if f.title.SetWordWrap then f.title:SetWordWrap(false) end
	f.later, f.back, f.page, f.never, f.close = button(f, 216), button(f, 216), button(f, 216), button(f, 216), button(f, 216)
	f.later:SetScript("OnClick", function()
		local hero = f.hero
		f:Hide()
		ns.Safe(ns.NotNow.Put, hero)
	end)
	f.back:SetScript("OnClick", function()
		f:Hide()
		ns.Safe(ns.NotNow.Clear)
	end)
	f.page:SetScript("OnClick", function()
		local id = f.item
		f:Hide()
		if ns.Items then ns.Safe(ns.Items.Click, id, nil, "RightButton") end
	end)
	f.never:SetScript("OnClick", function()
		local id, on = f.item, not N.Is(f.item)
		f:Hide()
		ns.Safe(N.Choose, id, on)
	end)
	f.close:SetScript("OnClick", function() f:Hide() end)
	f:Hide()
	return f
end

-- An item's menu beside `anchor` (the row right-clicked): its page at the
-- auction house or its name to copy, and never this item. `hero`: the one
-- action right-clicked (Home.lua H.Hero): not now, first, and what was put
-- off shown again (NotNow.lua); it may have no item.
function N.Menu(itemID, anchor, hero)
	itemID = tonumber(itemID)
	local L = hero and ns.NotNow
	local later = L and L.KeysOf(hero) ~= nil
	local off = L and L.Count() or 0
	if not (itemID or later or off > 0) then return nil end
	menu = menu or buildMenu()
	menu.item, menu.hero = itemID, hero
	menu.title:SetText(itemID and N.Name(itemID) or hero.title or "")
	menu.later:SetText(T("Non adesso", "Not now"))
	menu.back:SetText(string.format(T("Riproponi quello rimandato (%d)", "Show what you put off (%d)"), off))
	if itemID then
		menu.page:SetText(ns.Items and ns.Items.AuctionOpen() and T("La sua pagina all'asta", "Its auction page") or T("Copia il nome", "Copy the name"))
		menu.never:SetText(N.Is(itemID) and T("Proponilo di nuovo", "Offer it again") or T("Mai questo oggetto", "Never this item"))
	end
	menu.close:SetText(T("Chiudi", "Close"))
	-- One under the other, those there are.
	local y = -26
	for _, x in ipairs({ { menu.later, later }, { menu.back, off > 0 }, { menu.page, itemID }, { menu.never, itemID }, { menu.close, true } }) do
		local b, on = x[1], x[2]
		if on then
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", menu, "TOPLEFT", 10, y)
			b:Show()
			y = y - 25
		else
			b:Hide()
		end
	end
	menu:SetHeight(7 - y)
	menu:ClearAllPoints()
	if anchor then menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 24, 2) else menu:SetPoint("CENTER", UIParent, "CENTER", 0, 0) end
	if GameTooltip then GameTooltip:Hide() end
	menu:Show()
	return menu
end

function N.CloseMenu() if menu then menu:Hide() end end

-- --------------------------------------------- the list, to take one back

local ROWS = 10

local function buildList()
	local f = CreateFrame("Frame", "AzerothCapitalNever", UIParent, BACKDROP)
	surface(f)
	f:SetSize(380, 92 + ROWS * 24)
	f:SetFrameStrata("DIALOG")
	if ns.Windows and ns.Windows.Attach then ns.Windows.Attach(f, "never") end
	if ns.Windows and ns.Windows.Escape then ns.Windows.Escape("AzerothCapitalNever") end
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -12)
	f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
	f.close:SetScript("OnClick", function() f:Hide() end)
	f.note = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.note:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -32)
	f.note:SetWidth(350)
	f.note:SetJustifyH("LEFT")
	f.rows = {}
	for i = 1, ROWS do
		local r = CreateFrame("Frame", nil, f)
		r:SetSize(352, 22)
		r:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -62 - (i - 1) * 24)
		r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.name:SetPoint("LEFT", r, "LEFT", 0, 0)
		r.name:SetWidth(200)
		r.name:SetJustifyH("LEFT")
		r.back = button(r, 146)
		r.back:SetPoint("RIGHT", r, "RIGHT", 0, 0)
		r.back:SetScript("OnClick", function() if r.item then ns.Safe(N.Choose, r.item, false) end end)
		f.rows[i] = r
	end
	f.more = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.more:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 10)
	f.offset = 0
	if f.EnableMouseWheel then
		f:EnableMouseWheel(true)
		f:SetScript("OnMouseWheel", function(_, delta)
			f.offset = f.offset - delta
			N.FillList()
		end)
	end
	f:Hide()
	return f
end

function N.FillList()
	local f = N.frame
	if not f then return end
	local list = N.List()
	f.offset = math.max(0, math.min(f.offset, #list - ROWS))
	f.title:SetText(T("Oggetti che non ti propongo", "Items never offered"))
	f.note:SetText(#list > 0 and T("Né da comprare né da vendere né da creare. Lo stesso elenco vale nell'app.", "Not to buy, to sell or to craft. The app has the same list.")
		or T("Nessuno. Clic destro su una riga di Oggi o delle liste, poi «Mai questo oggetto».", "None. Right-click a row of Today or of the lists, then “Never this item”."))
	for i, r in ipairs(f.rows) do
		local e = list[i + f.offset]
		r.item = e and e.i or nil
		if e then
			r.name:SetText(e.name)
			r.back:SetText(T("Proponilo di nuovo", "Offer it again"))
			r:Show()
		else
			r:Hide()
		end
	end
	f.more:SetText(#list > ROWS and string.format(T("%d-%d di %d: scorri con la rotella", "%d-%d of %d: scroll with the wheel"), f.offset + 1, f.offset + ROWS, #list) or "")
end

function N.ShowList()
	N.frame = N.frame or buildList()
	N.FillList()
	if ns.Windows and ns.Windows.Place then ns.Windows.Place("never") end
	N.frame:Show()
	return N.frame
end

-- /ac never [item]: never the item; the same again offers it back; with no
-- item, the list.
function N.Command(arg)
	if not (arg and arg ~= "") then return N.ShowList() end
	local id = ns.Terminal and ns.Terminal.Find and ns.Terminal.Find(arg) or nil
	if not id then
		ns.Print(string.format(T("Non trovo «%s»: scrivi il nome come nel gioco, il suo link o il suo ID.", "“%s” not found: type its name as the game writes it, its link or its ID."), ns.Plain(arg)))
		return nil
	end
	return N.Choose(id, not N.Is(id))
end
