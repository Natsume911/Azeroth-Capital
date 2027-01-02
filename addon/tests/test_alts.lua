-- What the player's other characters hold (Alts.lua): who counts, and
-- where it is said, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_alts.lua

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local W = dofile("sets_world.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local X, A, S = ns.Alts, ns.NativeAuction, ns.Session
local me = ns.Char()
local chars = AzerothCapitalDB.characters
local D = 86400

local function other(guid, name, o)
	local c = { guid = guid, name = name, region = me.region, ruleset = me.ruleset, faction = me.faction, realm = me.realm, seen = { bags = ns.Now(), bank = ns.Now() - 2 * D, mail = ns.Now() } }
	for k, v in pairs(o or {}) do c[k] = v end
	chars[guid] = c
	X.Reset()
	return c
end
local function clear()
	for guid, c in pairs(chars) do if c ~= me then chars[guid] = nil end end
	X.Reset()
	ns.Touch()
end

-- --------------------------------------------------------------- who counts
do
	W.state(mock, ns, {})
	check(not X.Any() and X.Line(W.FIREBLOOM) == nil and X.Hint(W.FIREBLOOM) == nil and S.OtherLines()[1] == nil, "alone: nothing to say")
	-- The one logged in is not another.
	me.bags, me.seen.bags = { { i = W.FIREBLOOM, n = 7 } }, ns.Now()
	X.Reset()
	check(not X.Any(), "the character played does not count")
	other("Player-1-A", "Bram", { bank = { { i = W.FIREBLOOM, n = 20 }, { i = W.FIREBLOOM, n = 10 }, { i = W.FIRE_OIL, n = 5, b = true } }, bags = { { i = W.FIREBLOOM, n = 4 } }, mail = { { i = W.GROMSBLOOD, n = 3 } } })
	other("Player-1-B", "Mirella", { bags = { { i = W.FIREBLOOM, n = 6 } } })
	other("Player-1-C", "Odric", { bags = { { i = W.FIREBLOOM, n = 1 } } })
	local list, n = X.Held(W.FIREBLOOM)
	check(#list == 3 and n == 41 and list[1].name == "Bram" and list[1].n == 34 and list[1].bank == 30 and list[1].bags == 4, "by character, the most first: " .. n)
	check(X.Line(W.FIREBLOOM) == "Bram ne ha 30 in banca, 4 nelle borse · Mirella ne ha 6 nelle borse · …", "in a line: " .. tostring(X.Line(W.FIREBLOOM)))
	check(X.Line(W.FIRE_OIL) == nil, "bound units cannot be mailed")
	check(X.Hint(W.GROMSBLOOD) == "Bram ne ha 3 alla cassetta: spediscili qui invece di comprarli", "beside something to buy: " .. tostring(X.Hint(W.GROMSBLOOD)))
	clear()
	-- Another side, another house, another realm, seen too long ago.
	local bags = { { i = W.FIREBLOOM, n = 9 } }
	other("Player-1-D", "Varek", { faction = me.faction == "Horde" and "Alliance" or "Horde", bags = bags })
	other("Player-1-E", "Sable", { ruleset = "another", bags = bags })
	other("Player-1-F", "Ilvane", { region = "another", bags = bags })
	other("Player-1-G", "Dusk", { seen = { bags = ns.Now() - 31 * D }, bags = bags })
	check((me.region or ns.Now()) and select(2, X.Held(W.FIREBLOOM)) == 0, "the other side, another house, a stock a month old: none counts: " .. select(2, X.Held(W.FIREBLOOM)))
	clear()
	local realm = me.realm
	me.realm = "Homerealm"
	other("Player-1-H", "Thorn", { realm = "Farrealm", bags = bags })
	check(ns.Char().realm ~= "Homerealm" or select(2, X.Held(W.FIREBLOOM)) == 0, "a realm not connected: no")
	local realms = GetAutoCompleteRealms
	GetAutoCompleteRealms = function() return { me.realm, "Farrealm" } end
	X.Reset()
	check(select(2, X.Held(W.FIREBLOOM)) == 9, "a connected one: yes")
	GetAutoCompleteRealms = realms
	me.realm = realm
	clear()
end

-- ------------------------------------------------- where something is bought
do
	W.state(mock, ns, {})
	other("Player-1-A", "Bram", { bank = { { i = W.FIREBLOOM, n = 30 } }, bags = { { i = W.GOGGLES, n = 2 } } })
	ns.Touch()
	local lines = A.AllLines()
	local bloom, deal
	for _, e in ipairs(lines) do
		if e.i == W.FIREBLOOM then bloom = e elseif e.i == W.GOGGLES then deal = e end
	end
	check(bloom and has(X.BuyHint(bloom), "Bram ne ha 30 in banca"), "a material on the list")
	check(deal and X.BuyHint(deal) == nil, "a bargain is bought to sell: what another holds is no reason not to")
	check(bloom.need == 80, "the list keeps the units until they are here: " .. bloom.need)
	-- The step.
	local buy
	for _, t in ipairs(S.Tasks()) do if t.key == "buy" then buy = t end end
	check(buy and has(buy.detail, "Circa ") and has(buy.detail, "Firebloom: Bram ne ha 30 in banca"), "the step says it beside the cost: " .. tostring(buy and buy.detail))
	other("Player-1-B", "Mirella", { bags = { { i = W.FIRE_OIL, n = 6 } } })
	check(X.StepText(lines) == "Firebloom: Bram ne ha 30 in banca · e altri 1", "and how many more: " .. tostring(X.StepText(lines)))
	-- The chip's hover and the materials of a recipe.
	local ah = mock.installBlizzardFrames()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	GameTooltip = mock.newTooltip()
	GameTooltip.SetOwner = function() end
	-- The list that opens by itself (Basket.lua): under it before the first
	-- press, and on the line.
	local B = ns.Basket
	check(B.Shown() and has(B.frame.note:GetText(), "Firebloom: Bram ne ha 30 in banca"), "the shopping list: " .. tostring(B.frame and B.frame.note:GetText()))
	for _, r in ipairs(B.frame.list) do if r.line and r.line.i == W.FIREBLOOM then rawget(r, "OnEnter")(r) end end
	check(has(table.concat(GameTooltip.lines, "\n"), "Bram ne ha 30 in banca: spediscili qui invece di comprarli"), "its line's hover: " .. table.concat(GameTooltip.lines, "\n"))
	-- Closed: the strip over the search.
	B.Close()
	B.Hidden()
	A.RefreshChips()
	GameTooltip.lines = {}
	local chip
	for _, c in ipairs(A.bar and A.bar.chips or {}) do if c.entry and c.entry.i == W.FIREBLOOM then chip = c end end
	if chip then rawget(chip, "OnEnter")(chip) end
	local tip = table.concat(GameTooltip.lines, "\n")
	check(has(tip, "Bram ne ha 30 in banca: spediscili qui invece di comprarli."), "the chip's hover: " .. tip)
	local over = {}
	for _, l in ipairs(ns.NativeCraft.Overview(ns.Sets.ForRecipe(W.ELIXIR, 2))) do over[#over + 1] = l[1] end
	check(has(table.concat(over, "\n"), "Bram ne ha 30 in banca: spediscili"), "a recipe's materials: " .. table.concat(over, " / "))
	-- The game's own buy page.
	if chip then chip:Click() end
	local text = A.Added(ah.CommoditiesBuyFrame.BuyDisplay).ceiling
	text = text and text:GetText()
	check(has(text, "Prezzo massimo 1s 10c · 80 per ") and has(text, "servono anche") and has(text, "\n|cffffc24dBram ne ha 30 in banca: spediscili"), "on the game's buy page: " .. tostring(text))
	-- The material's row of a planned craft.
	text = ns.Terminal.LacksText({ i = W.FIREBLOOM, name = "Firebloom", need = 60, have = 0, bank = 0, buy = 110 })
	check(has(text, "nella lista d'acquisto") and has(text, ". Bram ne ha 30 in banca"), "a material's row: " .. text)
	check(not has(ns.Terminal.LacksText({ i = W.FIREBLOOM, name = "Firebloom", need = 60, have = 0, bank = 60 }), "Bram"), "not when the bank has it all")
	clear()
end

-- ------------------------------------------------------------ the way back
do
	W.state(mock, ns, {})
	mock.fire("PLAYER_LOGOUT")
	local list = me.toBuy
	local by = {}
	for _, e in ipairs(list or {}) do by[e.i] = e.n end
	check(list and list.at == ns.Now() and by[W.FIREBLOOM] == 80 and by[W.FIRE_OIL] == 60 and by[W.GOGGLES] == nil, "what is left to buy is kept at the logout, the bargains apart")
	-- Seen by the character that holds some of it.
	me.toBuy = nil
	AzerothCapitalAppData = nil
	ns.Touch()
	C_Item.GetItemCount = function(id) return id == W.FIREBLOOM and 50 or id == W.GROMSBLOOD and 8 or 0 end
	me.bags = { { i = W.GROMSBLOOD, n = 8, b = true } }
	local spare = ns.Native.Spare
	ns.Native.Spare = function(id, n) return id == W.FIREBLOOM and n - 5 or n end
	other("Player-1-A", "Varek", { toBuy = { at = ns.Now() - D, { i = W.FIREBLOOM, n = 40, s = "Firebloom" }, { i = W.GROMSBLOOD, n = 4 }, { i = W.FIRE_OIL, n = 9 } } })
	other("Player-1-B", "Zora", { toBuy = { at = ns.Now() - D, { i = W.FIREBLOOM, n = 40 } } })
	local w = X.Wanted()
	check(#w == 2 and w[1].name == "Varek" and #w[1].items == 1 and w[1].items[1].n == 40 and w[2].items[1].n == 5, "what this one can spare, once: not the bound ones, nor what it lacks")
	local said = S.OtherLines()
	check(said[1] and has(said[1], "Varek: deve comprare, e tu ne hai: 40 × "), "the login's line: " .. tostring(said[1]))
	chars["Player-1-A"].toBuy.at = ns.Now() - 8 * D
	check(#X.Wanted() == 1, "a list a week old is not said")
	-- One line for each character, with what else waits on it.
	chars["Player-1-B"].seen = { mail = ns.Now() - 3 * D }
	chars["Player-1-B"].mailSales = { n = 2, gold = 120000 }
	said = S.OtherLines()
	check(#said == 1 and has(said[1], "Zora: 2 aste vendute, 12g · deve comprare"), "in one line: " .. tostring(said[1]))
	ns.SetLanguage("en")
	check(has(S.OtherLines()[1], "has to buy, and you hold: 40 × "), "in English: " .. tostring(S.OtherLines()[1]))
	ns.SetLanguage("it")
	me.toBuy = { at = ns.Now(), { i = W.FIREBLOOM, n = 3 } }
	check(#X.Wanted() == 0, "nor what this one has to buy too")
	ns.Native.Spare = spare
	clear()
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 500, [W.FIRE_OIL] = 500, [W.GROMSBLOOD] = 500, [W.VIAL] = 500 } })
	mock.fire("PLAYER_LOGOUT")
	check(me.toBuy == nil, "nothing left to buy: no list")
end

io.write(string.format("test_alts: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
