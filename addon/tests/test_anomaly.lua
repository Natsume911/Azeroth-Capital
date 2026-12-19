-- Tests of the market resets (Anomaly.lua): an item whose whole offer was
-- bought out and listed again far above its usual price, found on the
-- addon's own scans, said in its tooltip, and the seller's guard under it
-- (the usual price's ceiling and why while nobody buys at the new level;
-- just under the wall, for a capped quantity, once it sells). The rule
-- itself is checked against the engine's on fixtures/parity.lua
-- (test_parity.lua). Lua 5.1:
--
--   cd addon/tests && lua5.1 test_anomaly.lua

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalAppData = nil
ns.SetLanguage("it")
local A, G, S = ns.Anomaly, ns.Guard, ns.Scan
local HOUR, DAY = 3600, 86400
local MARKET = "eu/normal/alliance"
local FIRE_OIL, RARE = 6371, 7078

-- Fire Oil in stacks of 20, known to the client.
mock.itemInfo[FIRE_OIL] = { "Fire Oil", 1, 15, 15, 20, 7, 0, 8, 0 }
mock.cachedItems[FIRE_OIL] = true
mock.itemInfo[RARE] = { "Essence of Fire", 2, 55, 45, 1, 300, 7, 10, 0 }
mock.cachedItems[RARE] = true

-- A week at 29c at this house (the addon's record: day:mv:min:qty:gone).
local today = math.floor(mock.now / DAY)
mock.now = today * DAY + 2 * 60 -- 00:02
do
	local fire, rare = {}, {}
	for d = today - 6, today - 1 do
		fire[#fire + 1] = string.format("%d:29:27:360:0", d)
		rare[#rare + 1] = string.format("%d:5000:4800:2:0", d)
	end
	AzerothCapitalDB.history = { [MARKET] = { day = today - 1, hours = {}, items = { [FIRE_OIL] = table.concat(fire, ";"), [RARE] = table.concat(rare, ";") } } }
end

mock.fire("AUCTION_HOUSE_SHOW")
local function scan(listings)
	S.requested = nil
	mock.replicate = listings
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(ns.db.scan and ns.db.scan.at == mock.now, "the scan is read")
end
local function oil(count, unit) return { itemID = FIRE_OIL, count = count, buyout = count * unit } end

-- The tooltip's lines for an item, as one text.
local function tooltip(id)
	local t = mock.newTooltip()
	ns.TooltipLines(t, id, nil, nil)
	local out = {}
	for _, l in ipairs(t.lines) do out[#out + 1] = tostring(l) end
	return table.concat(out, "\n")
end

-- ----------------------------------------------------------- the old market
scan({ oil(200, 29), oil(37, 29), { itemID = RARE, count = 1, buyout = 90000 } })
check(A.At(FIRE_OIL) == nil, "237 at 29c: the usual market")
check(A.At(RARE) == nil and ns.db.resets == nil, "a rare item's one listing far above its usual price: no reset")

-- --------------------------------------- an hour later: the whole book moved
mock.now = mock.now + HOUR
local wall = { oil(80, 1811), oil(24, 1811), oil(8, 1811), oil(187, 1911), oil(30, 1999), oil(56, 2000), { itemID = RARE, count = 1, buyout = 95000 } }
scan(wall)
local r = A.At(FIRE_OIL)
check(r and r.state == "asked" and r.wall == 1811 and r.usual == 29 and r.units == 385 and r.since == mock.now, "the whole book from 18s 11c: a reset, asked only")
check(ns.db.resets[MARKET][FIRE_OIL] and ns.db.resets[MARKET][RARE] == nil, "kept with when it was first seen")
local tip = tooltip(FIRE_OIL)
check(has(tip, "Mercato ripreso: tutta l'offerta da 18s 11c, di solito 29c. Nessuna vendita vista al nuovo prezzo."), "the tooltip says it: " .. tip)

-- The guard keeps the usual price's ceiling, and says why.
local s = G.SellPrice(FIRE_OIL, 20)
check(s and s.price == 43 and s.qty == nil and s.reset and s.reset.state == "asked", "asked only: the ceiling's price, no quantity: " .. tostring(s and s.price))
local a = G.Evaluate(FIRE_OIL, 43, 20, { commodity = true })
check(a and a.lines[1].level == "warn" and a.lines[1].text == "Il muro è a 18s 11c ma nessuno ha ancora comprato a quel prezzo: a 43c le compra chi ha ripreso il mercato.",
	"one line says why the price is far under the wall: " .. tostring(a and a.lines[1].text))
local said = false
for _, l in ipairs(a and a.lines or {}) do said = said or has(l.text, "esca") or has(l.text, "basso") end
check(not said and a.suggest == nil, "no bait or low-price warning pushing toward the wall")
a = G.Evaluate(FIRE_OIL, 1810, 20, { commodity = true })
check(a and a.suggest == 43 and has(G.LineText(a, 20), "Clic: usa 43c"), "at the wall: the guard's own price offered back")
ns.SetLanguage("en")
check(has(G.Evaluate(FIRE_OIL, 43, 20, {}).lines[1].text, "The wall is at 18s 11c but nobody has bought at that price yet: at 43c they go to whoever reset the market."), "in English too")
check(has(tooltip(FIRE_OIL), "Market reset: the whole offer from 18s 11c, usually 29c. No sale seen at the new price."), "the tooltip in English")
ns.SetLanguage("it")

-- ------------------------------------------- 24 bought at the new price
mock.now = mock.now + HOUR
local rest = {}
for _, l in ipairs(wall) do
	if not (l.itemID == FIRE_OIL and l.count == 24) then rest[#rest + 1] = l end
end
scan(rest)
r = A.At(FIRE_OIL)
check(r and r.state == "selling" and r.sold == 24 and r.secs == HOUR and r.cap == 6 and r.since == mock.now - HOUR, "24 gone from the wall in an hour: it sells, 6 at a time")
check(has(tooltip(FIRE_OIL), "Venduti 24 al nuovo prezzo in 1 h."), "the tooltip says what sold")
s = G.SellPrice(FIRE_OIL, 50)
check(s and s.price == 1810 and s.qty == 6, "just under the wall, for 6 at most: " .. tostring(s and s.price) .. " " .. tostring(s and s.qty))
a = G.Evaluate(FIRE_OIL, 1810, 50, { commodity = true })
check(a and a.level == "warn" and has(a.lines[1].text, "ne metti 50: al massimo 6 alla volta"), "more than a quarter of a day's sales: said: " .. tostring(a and a.lines[1].text))
a = G.Evaluate(FIRE_OIL, 1810, 5, { commodity = true })
check(a and has(a.lines[1].text, "al nuovo prezzo si vende: 24 in 1 h. Al massimo 6 alla volta."), "within it: said as fine: " .. tostring(a and a.lines[1].text))

-- The game's sell window gets the quantity with the first price only.
do
	local frame = { qty = 50, updates = 0, PriceInput = {}, QuantityInput = {} }
	function frame.PriceInput:SetAmount(v) self.amount = v end
	function frame.QuantityInput:SetQuantity(n) frame.qty = n end
	function frame:GetQuantity() return self.qty end
	function frame:UpdatePostState() self.updates = self.updates + 1 end
	ns.NativeAuction.WritePrice(frame, s, FIRE_OIL, true)
	check(frame.PriceInput.amount == 1810 and frame.qty == 6, "the window: 18s 10c, 6 of the 50")
	frame.qty = 12
	ns.NativeAuction.WritePrice(frame, s, FIRE_OIL, false)
	check(frame.qty == 12, "a quantity the player changed after stays")
	frame.qty = 3
	ns.NativeAuction.WritePrice(frame, s, FIRE_OIL, true)
	check(frame.qty == 3, "a smaller lot stays")
end

-- What the player's own sales of it realised.
do
	local c = ns.Char()
	c.invoices = c.invoices or {}
	c.invoices[#c.invoices + 1] = { kind = "sale", item = "Fire Oil", itemId = FIRE_OIL, n = 87, amount = 87 * 42, cut = 87 * 2, at = mock.now - 20 * DAY }
	local units, net = A.OwnSales(FIRE_OIL)
	check(units == 87 and net == 42, "87 sold at 42c net each")
	check(has(A.TooltipLine(FIRE_OIL), "Le tue vendite: 87 a 42c nette l'una."), "beside the reset: " .. tostring(A.TooltipLine(FIRE_OIL)))
end

-- -------------------------------------------- the cheap market back
mock.now = mock.now + HOUR
scan({ oil(300, 30) })
check(A.At(FIRE_OIL) == nil and ns.db.resets == nil, "the wall broken: no reset, nothing kept")
s = G.SellPrice(FIRE_OIL, 20)
check(s and s.reset == nil and s.price == 29, "the guard as before: " .. tostring(s and s.price))

-- ------------------------- a wall nobody saw coming is not said to be new
mock.now = mock.now + 3 * DAY
scan({ oil(385, 1811) })
check(A.At(FIRE_OIL) == nil, "the scan before three days old, no record of yesterday: nothing says it is new")

io.write(string.format("anomaly tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
