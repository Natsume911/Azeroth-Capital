-- The game's coins in the figures drawn (Core.lua ns.Coined):
--
--   cd addon/tests && lua5.1 test_coins.lua

local failures, passed = 0, 0
local function eq(got, want, msg)
	if got == want then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write(string.format("FAIL: %s\n  got  %s\n  want %s\n", msg, tostring(got), tostring(want)))
	end
end

local mock = dofile("wow_mock.lua")
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")

-- A client that writes no coins: the letters stay.
eq(ns.Coined("+3g 20s"), "+3g 20s", "no coins from the client: letters")
eq(ns.Coined(nil), nil, "nothing: nothing")

local function art(kind) return "|TInterface\\MoneyFrame\\UI-" .. kind .. "Icon:0:0:2:0|t" end
local G, S, C = art("Gold"), art("Silver"), art("Copper")
local client = function(c)
	local function coin(kind) return "|TInterface\\MoneyFrame\\UI-" .. kind .. "Icon:14:14:2:0|t" end
	return math.floor(c / 10000) .. coin("Gold") .. " " .. math.floor(c / 100) % 100 .. coin("Silver") .. " " .. c % 100 .. coin("Copper")
end

-- The same addon in a client that does.
C_CurrencyInfo.GetCoinTextureString = client
ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
eq(ns.Coined("3g 20s"), "3" .. G .. " 20" .. S, "gold and silver, as high as the letters")
eq(ns.Coined("4s 25c"), "4" .. S .. " 25" .. C, "silver and copper")
eq(ns.Coined("|cff40bf80+14g 80s|r 12 pronti"), "|cff40bf80+14" .. G .. " 80" .. S .. "|r 12 pronti", "inside a colour, the words left alone")
eq(ns.Coined("61g/ora"), "61" .. G .. "/ora", "gold an hour")
eq(ns.Coined("2.596g"), "2.596" .. G, "thousands")
eq(ns.Coined("|cff12345c+5s|r"), "|cff12345c+5" .. S .. "|r", "a colour's code that ends in a figure and a c is a colour")
eq(ns.Coined("|cff12345c 7c|r"), "|cff12345c 7" .. C .. "|r", "and with a space after it")
eq(ns.Coined("60/60"), "60/60", "a count")
eq(ns.Coined("3 h fa"), "3 h fa", "an age")
eq(ns.Coined("12giorni 5sì 3copie"), "12giorni 5sì 3copie", "words that begin like a coin")
eq(ns.Coined("—"), "—", "no figure")
ns.SetLanguage("de")
eq(ns.Coined(ns.Coins(425)), "4" .. S .. " 25" .. C, "the coins' letters of the language: " .. ns.Coins(425))
ns.SetLanguage("es")
eq(ns.Coined(ns.Coins(32000)), "3" .. G .. " 20" .. S, "in Spanish: " .. ns.Coins(32000))
ns.SetLanguage("en")
eq(ns.Coins(32000), "3g 20s", "sentences, chat and copies keep the letters")
GetCVar = function(name) return name == "colorblindMode" and "1" or nil end
eq(ns.Coined("3g 20s"), "3g 20s", "the game's colourblind mode: letters, as the game does")

io.write(string.format("coins tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
