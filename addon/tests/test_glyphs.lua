-- No glyph the game's fonts lack in any text the addon can show: every
-- string literal of every .lua file of the addon (its own files, Data and
-- the compiled catalogues in Locales), read outside comments, is checked
-- against the characters the game's fonts draw as a box. Comments may
-- keep them: the client never shows a comment. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_glyphs.lua

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end

-- The characters the game's fonts lack (FRIZQT__, ARIALN, the chat's):
-- drawn as an empty box. Words or plain ASCII say the same ("da 62 a 75",
-- "max 12s", "v" for a sort).
local FORBIDDEN = { "≤", "≥", "−", "→", "←", "✓", "✔", "▲", "▼", "★", "☆" }

local DIR = "../AzerothCapital"

local function read(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local s = f:read("*a")
	f:close()
	return s
end

local function lines(s)
	local _, n = s:gsub("\n", "")
	return n
end

-- A literal's bytes as the client reads them: a decimal escape (\226)
-- becomes its byte, so a glyph written in escapes is caught too.
local function decode(raw)
	return (raw:gsub("\\(%d%d?%d?)", function(d)
		local b = tonumber(d)
		return b and b < 256 and string.char(b) or nil
	end))
end

-- Every string literal of a Lua source outside comments: { line, text }.
-- Short strings ("…", '…') with their escapes, long strings ([[…]],
-- [==[…]==]); a comment (-- to the line's end, --[[…]], --[==[…]==]) is
-- skipped whole.
local function literals(src)
	local out = {}
	local i, n, line = 1, #src, 1
	while true do
		local at = src:find("[\n%-%[\"']", i)
		if not at then break end
		local c = src:sub(at, at)
		if c == "\n" then
			line = line + 1
			i = at + 1
		elseif c == "-" then
			if src:sub(at + 1, at + 1) == "-" then
				local eq = src:match("^%[(=*)%[", at + 2)
				if eq then
					local _, e = src:find("]" .. eq .. "]", at + 4 + #eq, true)
					e = e or n
					line = line + lines(src:sub(at, e))
					i = e + 1
				else
					-- To the line's end; the newline is counted on the next turn.
					i = src:find("\n", at, true) or (n + 1)
				end
			else
				i = at + 1
			end
		elseif c == "[" then
			local eq = src:match("^%[(=*)%[", at)
			if eq then
				local open = at + #eq + 2
				local s, e = src:find("]" .. eq .. "]", open, true)
				s, e = s or (n + 1), e or n
				out[#out + 1] = { line, src:sub(open, s - 1) }
				line = line + lines(src:sub(at, e))
				i = e + 1
			else
				i = at + 1
			end
		else
			-- A short string: to the same quote not escaped.
			local j, first = at + 1, line
			local buf = {}
			while j <= n do
				local d = src:sub(j, j)
				if d == "\\" then
					local nxt = src:sub(j + 1, j + 1)
					if nxt == "\n" then line = line + 1 end
					buf[#buf + 1] = src:sub(j, j + 1)
					j = j + 2
				elseif d == c or d == "\n" then
					break
				else
					buf[#buf + 1] = d
					j = j + 1
				end
			end
			out[#out + 1] = { first, decode(table.concat(buf)) }
			i = j + 1
		end
	end
	return out
end

-- What a source shows that the fonts lack: { "file:line: glyph in «text»" }.
local function offences(name, src)
	local bad = {}
	for _, lit in ipairs(literals(src)) do
		for _, g in ipairs(FORBIDDEN) do
			if lit[2]:find(g, 1, true) then
				bad[#bad + 1] = string.format("%s:%d: %s in «%s»", name, lit[1], g, lit[2])
			end
		end
	end
	return bad
end

-- ---------------------------------------------------------- the reader itself
do
	local src = table.concat({
		'-- a comment with → is fine',
		'--[[ a long comment',
		'with ▲ on its second line ]]',
		'--[==[ ≤ ]] still a comment ]==]',
		'local a = "da 62 a 75" -- and → after the code',
		'local b = "62 → 75"',
		"local c = 'max ≤ 12s'",
		'local d = [[a long',
		'string with ✓]]',
		'local e = "\\226\\134\\146 in escapes"',
		'local f = "an \\"escaped\\" quote, then ★"',
		'local g = t[ "≥" ]',
		'local h = "-- not a comment: ☆"',
	}, "\n")
	local bad = offences("sample.lua", src)
	local joined = table.concat(bad, " | ")
	check(#bad == 7, "the reader finds the seven literals with a glyph and none of the comments: " .. joined)
	check(joined:find("sample.lua:6: →", 1, true) ~= nil, "a short string, with its line: " .. joined)
	check(joined:find("sample.lua:7: ≤", 1, true) ~= nil, "a string in single quotes")
	check(joined:find("sample.lua:8: ✓", 1, true) ~= nil, "a long string, at the line it starts on")
	check(joined:find("sample.lua:10: →", 1, true) ~= nil, "a glyph written in decimal escapes")
	check(joined:find("sample.lua:11: ★", 1, true) ~= nil, "after an escaped quote")
	check(joined:find("sample.lua:12: ≥", 1, true) ~= nil, "a key in brackets")
	check(joined:find("sample.lua:13: ☆", 1, true) ~= nil, "two dashes inside a string are no comment")
	check(not joined:find("sample.lua:1:", 1, true) and not joined:find("sample.lua:2:", 1, true) and not joined:find("sample.lua:3:", 1, true)
		and not joined:find("sample.lua:4:", 1, true) and not joined:find("sample.lua:5:", 1, true), "comments, short and long, are skipped")
end

-- ------------------------------------------------------------- the addon
do
	-- The files on disk, and those the .toc loads (one missing from the
	-- disk is no glyph, test_native.lua checks the .toc).
	local files, seen = {}, {}
	local function add(name)
		if not seen[name] then
			seen[name] = true
			files[#files + 1] = name
		end
	end
	local ls = io.popen("ls " .. DIR .. "/*.lua " .. DIR .. "/Data/*.lua " .. DIR .. "/Locales/*.lua 2>/dev/null")
	if ls then
		for path in ls:lines() do add((path:gsub("^" .. DIR:gsub("%p", "%%%0") .. "/", ""))) end
		ls:close()
	end
	for line in (read(DIR .. "/AzerothCapital.toc") or ""):gmatch("[^\r\n]+") do
		if line:match("%.lua$") and not line:match("^#") then add((line:gsub("\\", "/"))) end
	end
	table.sort(files)
	local bad, read_ = {}, 0
	local strings = 0
	for _, name in ipairs(files) do
		local src = read(DIR .. "/" .. name)
		if src then
			read_ = read_ + 1
			strings = strings + #literals(src)
			for _, b in ipairs(offences(name, src)) do bad[#bad + 1] = b end
		end
	end
	check(read_ > 60 and seen["Home.lua"] and seen["VendorUI.lua"] and seen["Terminal.lua"] and seen["Locales/de.lua"],
		"every file read, the catalogues too: " .. read_ .. " files")
	check(strings > 10000, "and their strings: " .. strings)
	check(#bad == 0, "no glyph the game's fonts lack (" .. table.concat(FORBIDDEN, " ") .. ") in a string outside comments:\n  " .. table.concat(bad, "\n  "))
end

io.write(string.format("glyph tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
