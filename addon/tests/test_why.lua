-- Tests of where a price stands and whether it lasts (Why.lua), with Lua
-- 5.1: from the player's own scans and from the app's data, in the
-- tooltip, on the terminal's item page and in Today's rows. The rule
-- itself is checked beside the engine's in test_parity.lua.
--
--   cd addon/tests && lua5.1 test_why.lua

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end
local function joined(lines) return table.concat(lines or {}, " / ") end

local HERB = 990201
mock.itemInfo[HERB] = { "Prova di Bosco", 1, 30, 0, 20, 5, 7, 9, 0 }
mock.cachedItems[HERB] = true
GetProfessions = function() end -- none: no advice about using it
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local W = ns.Why
local DAY, ALLIANCE = 86400, "eu/normal/alliance"
local day = math.floor(mock.now / DAY)

-- The house as the addon alone knows it: five days of scans at 1g with 250
-- on sale, twelve gone a day, then today's.
local function alone(value, units, versions)
	AzerothCapitalAppData = nil
	local days = {}
	for d = 5, 1, -1 do days[#days + 1] = string.format("%d:10000:9900:250:12", day - d) end
	days[#days + 1] = string.format("%d:%d:%d:%d:12", day, value, value, units)
	local hours = {}
	for d = 0, 5 do hours[day - d] = 24 end
	AzerothCapitalDB.history = { [ALLIANCE] = { day = day, hours = hours, weight = nil, items = { [HERB] = table.concat(days, ";") }, variants = versions } }
	AzerothCapitalDB.scan = { at = mock.now - 60, market = ALLIANCE, listings = 1, items = { [HERB] = { value, units, 20, value, { value, units } } } }
	ns.Stamp()
end
local function tooltip(id, shift)
	local before = IsShiftKeyDown
	IsShiftKeyDown = function() return shift == true end
	local t = mock.newTooltip(mock.link(id))
	mock.tooltipHooks[1](t, { id = id })
	IsShiftKeyDown = before
	return joined(t.lines)
end

-- ------------------------------------------------- from the own scans
do
	alone(14000, 480)
	local m = W.Of(HERB)
	check(m and m.away and m.usual == 10000 and m.usually == 250 and m.offer == "more" and m.back == 8, "a rise beside twice the units: " .. tostring(m and m.back))
	local lines = W.Lines(HERB)
	check(#lines == 2 and lines[1] == "40% sopra il prezzo solito (" .. ns.Coins(10000) .. ") · in vendita 480, di solito 250", "how far, and what is on sale: " .. joined(lines))
	check(lines[2] == "Rialzi così: 8 su 10 rientrano almeno a metà in due giorni.", "whether it lasts: " .. tostring(lines[2]))
	-- The price alone in the tooltip: how far beside it, the rest on Shift.
	local plain, all = tooltip(HERB), tooltip(HERB, true)
	check(has(plain, lines[1]) and not has(plain, lines[2]), "one line without Shift: " .. plain)
	check(has(all, lines[1]) and has(all, lines[2]), "both with Shift: " .. all)
	-- The terminal's item page.
	local notes = joined(ns.Terminal.Item(HERB).notes)
	check(has(notes, lines[1]) and has(notes, lines[2]), "on the item's page: " .. notes)
	ns.SetLanguage("en")
	check(W.Lines(HERB)[2] == "Rises like this: 8 in 10 are at least half way back in two days.", "in English")
	ns.SetLanguage("it")
	-- As many on sale as usual, four times the price, few on sale.
	alone(16000, 250)
	check(has(W.Lines(HERB)[1], "in vendita 250, come al solito"), "as many as usual: " .. joined(W.Lines(HERB)))
	alone(6500, 90)
	check(has(W.Lines(HERB)[1], "35% sotto il prezzo solito") and W.Lines(HERB)[2] == "Cali così: 5 su 10 risalgono almeno a metà in due giorni.", "a fall beside few units: " .. joined(W.Lines(HERB)))
	-- At its usual price nothing is said, on the tooltip either.
	alone(10500, 480)
	check(#W.Lines(HERB) == 0 and not has(tooltip(HERB, true), "prezzo solito"), "at its usual price: nothing")
	-- Its page answers all the same: who opens it asks whether it is dear.
	local notes = joined(ns.Terminal.Item(HERB).notes)
	check(has(notes, "Prezzo nella norma: di solito " .. ns.Coins(W.Of(HERB).usual) .. "."), "its page says the price is a normal one: " .. notes)
	alone(16000, 250)
	check(has(joined(ns.Terminal.Item(HERB).notes), "sopra il prezzo solito") and not has(joined(ns.Terminal.Item(HERB).notes), "nella norma"), "away from it: how far, as before")
	alone(10500, 480)
	-- Gear sold in versions has no price of its own to compare.
	alone(14000, 480, { [HERB] = { ["1"] = day .. ":1:1:1:1" } })
	check(W.Of(HERB) == nil, "versions: nothing")
	check(W.Of(nil) == nil and #W.Lines(990999) == 0, "nothing known: nothing said")
end

-- A market reset says why on its own line: nothing beside it.
do
	alone(14000, 480)
	local at = ns.Anomaly.At
	ns.Anomaly.At = function() return { state = "asked" } end
	check(W.Of(HERB) == nil, "a market reset has its own line")
	ns.Anomaly.At = at
end

-- -------------------------------------------------- from the app's data
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan = nil, nil
	AzerothCapitalAppData = { version = 3, generated = mock.now - 3600, market = ALLIANCE, prices = { [HERB] = { 7500, 7600, 1200 } }, usual = { [HERB] = 10000 },
		moves = { [HERB] = { s = 480, u = 250, k = -12 } } }
	local lines = W.Lines(HERB)
	check(#lines == 3 and has(lines[1], "24% sotto il prezzo solito") and has(lines[1], "in vendita 480, di solito 250"), "the app's figures: " .. joined(lines))
	check(lines[2] == "Cali così: 3 su 10 risalgono almeno a metà in due giorni." and lines[3] == "Si muove tutta la sua categoria: -12%.", "and its kind: " .. joined(lines))
	AzerothCapitalAppData.moves[HERB].k = 2
	check(W.Lines(HERB)[3] == "Si muove da solo: il resto della sua categoria è fermo.", "its kind stands still")
	AzerothCapitalAppData.moves[HERB].k = 9
	check(W.Lines(HERB)[3] == "Il resto della sua categoria va dall'altra parte: +9%.", "its kind the other way")
	-- An app from before the figures: how far alone.
	AzerothCapitalAppData.moves = nil
	check(#W.Lines(HERB) == 1 and not has(W.Lines(HERB)[1], "in vendita"), "without the units: how far alone: " .. joined(W.Lines(HERB)))
	AzerothCapitalAppData.moves = "broken"
	check(#W.Lines(HERB) == 1, "a broken table is nothing")
	-- A scan of today newer than the app's: its price and units, the usual
	-- units from the app when the addon has no days of its own.
	AzerothCapitalAppData.moves = { [HERB] = { s = 480, u = 250 } }
	AzerothCapitalDB.scan = { at = mock.now - 60, market = ALLIANCE, listings = 1, items = { [HERB] = { 14000, 100, 9, 14000, { 14000, 100 } } } }
	local m = W.Of(HERB)
	check(m and m.now == 14000 and m.onSale == 100 and m.usually == 250 and m.back == 6, "the newest scan's price and units")
end

-- ------------------------------- a bargain with much more on sale than usual
do
	local deal = { i = HERB, n = 3, need = 3, max = 7000, sell = 10000, sold = 12, name = "Prova di Bosco" }
	local said = "In vendita ce n'è molto più del solito: di 100 affari così 12 non hanno reso, contro 4 degli altri."
	alone(10000, 480)
	check(#W.Lines(HERB) == 0 and W.Crowded(deal) and W.CrowdText(deal) == said, "said at the usual price too: " .. tostring(W.CrowdText(deal)))
	local v = ns.Native.DealVerdict(deal)
	check(has(v.context, "in vendita ce n'è molto più del solito") and v.crowd == said, "in the tooltip's head: " .. tostring(v.context))
	-- To disenchant, for a merchant or for the other house it does not count.
	for _, k in ipairs({ "de", "vendor" }) do check(not W.Crowded({ i = HERB, [k] = true, crowd = true }), k) end
	check(not W.Crowded({ i = HERB, kind = "carry", crowd = true }) and not W.Crowded(nil), "another line")
	-- The own scan's word wins over the app's older one.
	alone(10000, 260)
	check(W.CrowdText(deal) == nil and ns.Native.DealVerdict(deal).crowd == nil, "as many as usual")
	deal.crowd = true
	check(W.CrowdText(deal) == nil, "the scan is newer than the app's line")
	-- Without scans, the app's.
	AzerothCapitalDB.history, AzerothCapitalDB.scan = nil, nil
	ns.Stamp()
	check(W.CrowdText(deal) == said, "the app's line")
	deal.crowd = nil
	check(W.CrowdText(deal) == nil, "an app from before")
	local tip = ns.Home.Tip({ what = "x", gold = 100, minutes = 1, rate = 6000, crowd = "tanti", proof = "prova" })
	check(tip[#tip - 1] == "tanti" and tip[#tip] == "prova", "in Today's row, before the proof: " .. joined(tip))
end

-- ------------------------------------ a bargain that counts on the days ahead
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan = nil, nil
	ns.Stamp()
	local deal = { i = HERB, n = 3, need = 3, max = 7000, sell = 10000, sold = 12, back = true, name = "Prova di Bosco" }
	local whole, few = W.Risk(deal)
	check(whole == "Il prezzo è sceso soprattutto qui, non nelle altre case d'aste. Cali così di solito si recuperano in tre giorni, e l'affare conta su questo: di 10 così, 8 hanno reso.", tostring(whole))
	check(few == "sceso solo qui: conta che risalga entro tre giorni", tostring(few))
	local v = ns.Native.DealVerdict(deal)
	check(has(v.context, few) and v.crowd == whole and v.proof == nil, "in the tooltip's head, without the others' results: " .. tostring(v.context))
	check(ns.Proof.Text(deal) == nil and ns.Proof.Short(deal) == nil, "the proof is of the other kind")
	deal.crowd = true
	whole, few = W.Risk(deal)
	check(has(whole, "di 10 così, 8 hanno reso. In vendita ce n'è molto più del solito") and has(few, " · in vendita ce n'è"), "both, when both are so: " .. tostring(whole))
	deal.back, deal.crowd, deal.up = nil, nil, true
	check(has(W.Risk(deal), "Di 10 affari così, 9 hanno reso."), "on a rise staying up: " .. tostring(W.Risk(deal)))
	for _, k in ipairs({ "de", "vendor" }) do check(W.Risk({ i = HERB, [k] = true, back = true }) == nil, k) end
	check(W.Risk({ i = HERB, n = 1 }) == nil and W.Risk(nil) == nil, "any other: nothing")
end

-- ------------------------------------------- what would change an advice
do
	check(W.Change(120, 150) == "Cosa lo cambierebbe: pagarlo più di " .. ns.Coins(120) .. " l'uno, o rivenderlo sotto " .. ns.Coins(150) .. ".", "a purchase")
	check(W.Change(nil, 150) == "Cosa lo cambierebbe: venderlo sotto " .. ns.Coins(150) .. " l'uno.", "a craft")
	check(W.Change(120, nil) == nil and W.Change() == nil, "nothing to say")
	local tip = ns.Home.Tip({ what = "x", gold = 100, minutes = 1, rate = 6000, change = "cambia", proof = "prova" })
	check(tip[#tip - 1] == "cambia" and tip[#tip] == "prova", "in a row's words, before the proof: " .. joined(tip))
end

print(string.format("why tests: %d passed, %d failed", passed, failures))
os.exit(failures == 0 and 0 or 1)
