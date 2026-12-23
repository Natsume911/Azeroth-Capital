-- The files the .toc files name, with Lua 5.1: each one is there (the game
-- says "Error loading" of one that is not), the world pack's data apart
-- (generated at release, scripts/package-addon.sh looks for it), and the
-- addon's self-test (Selftest.lua) knows each one, so that whoever updated
-- with the game open is told which files wait for a restart.
--
--   cd addon/tests && lua5.1 test_toc.lua

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end

local function read(path)
	local f = io.open(path, "r")
	if not f then return nil end
	local text = f:read("*a")
	f:close()
	return text
end

local function files(toc)
	local out = {}
	for line in (read(toc) or ""):gmatch("[^\r\n]+") do
		if not line:match("^#") and line:match("%S") then out[#out + 1] = line:match("^%s*(.-)%s*$") end
	end
	return out
end

-- One data file in the catalogue's folder, the same since its first
-- version: the prices are in it.
local world = files("../AzerothCapital_World/AzerothCapital_World.toc")
check(#world == 1 and world[1] == "WorldData.lua", "the world pack is one file: " .. table.concat(world, ", "))

local selftest = read("../AzerothCapital/Selftest.lua")
local known = {}
for name in selftest:gmatch('{ "(%w+%.lua)", "%w+" }') do known[name] = true end
-- (Core.lua is what the others are written on, Selftest.lua the one that
-- says it; the data and the languages have a fallback.)
local apart = { ["Core.lua"] = true, ["Selftest.lua"] = true }
local list = files("../AzerothCapital/AzerothCapital.toc")
check(#list > 60, "the addon's files are read")
for _, name in ipairs(list) do
	local path = name:gsub("\\", "/")
	check(read("../AzerothCapital/" .. path), "AzerothCapital.toc names " .. name .. ", which is not there")
	if not path:find("/", 1, true) and path:match("%.lua$") and not apart[path] then
		check(known[path], "Selftest.lua's MODULES does not know " .. path)
	end
end

io.write(string.format("toc: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
