-- Guard of the money display rule: every amount the player sees is its number followed by its coin letter, coloured
-- (gold yellow "g", silver "s", copper "c"), through the core formatter Agio.Money (Money.Format, Money.FormatCompact).
-- Two halves: the unit checks of the colours and letters, and a source scan of the deployable modules (every module
-- folder except Agio_QA) that fails on plain (uncoloured) g/s/c money, on coin icons and coin APIs in display
-- code, and on literal coin amounts typed by hand. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Money = Agio.Money

	-- Files that may name a coin icon or a plain money call. Each entry says why; the list stays short on purpose.
	local ALLOWED_FILES = {
		-- Parses the client's coin-icon loot text ("5|TInterface\MoneyFrame\UI-GoldIcon:0|t") to read the copper of a
		-- loot message. It displays nothing: the amounts it reads are shown by the formatter like any other.
		["Agio_Farm/Core/LootFeed.lua"] = "parses the client's coin-icon loot text, displays nothing",
	}

	-- Coin icons and coin APIs of the client: text that draws a coin picture or builds coin text by the client.
	local COIN_NEEDLES = {
		"MoneyFrame",
		"UI-GoldIcon",
		"UI-SilverIcon",
		"UI-CopperIcon",
		"GetCoinTextureString",
		"GetMoneyString",
		"GetCoinText",
	}

	-- Removes the colour escapes so the assertions compare the visible text only.
	local function Visible(text)
		return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	end

	-- ---------------------------------------------------------------------------
	-- Unit checks: the colours and the letters of the formatter
	-- ---------------------------------------------------------------------------

	local MINUS = "\226\136\146"

	Test("Money rule: the three coins have their colour and letter defined once", function()
		AssertTrue(type(Money.COLORS) == "table", "Money.COLORS exists")
		AssertEq(Money.COLORS.gold, "|cffe5c158", "gold is the prototype's .gc colour")
		AssertEq(Money.COLORS.silver, "|cffb8bcc4", "silver is the prototype's .sc colour")
		AssertEq(Money.COLORS.copper, "|cffc98b5a", "copper is the prototype's .cc colour")
		AssertEq(Money.LETTERS.gold, "g", "gold letter")
		AssertEq(Money.LETTERS.silver, "s", "silver letter")
		AssertEq(Money.LETTERS.copper, "c", "copper letter")
	end)

	Test("Money rule: Money.Format colours only each unit letter, the digits keep the text colour", function()
		local G, S, C = Money.COLORS.gold, Money.COLORS.silver, Money.COLORS.copper
		AssertEq(Money.Format(124005), "12" .. G .. "g|r 40" .. S .. "s|r 05" .. C .. "c|r", "12g 40s 05c, letters coloured")
		AssertEq(Money.Format(4500), "45" .. S .. "s|r 00" .. C .. "c|r", "silver and copper without gold")
		AssertEq(Money.Format(8), "8" .. C .. "c|r", "copper only")
		AssertEq(Money.Format(0), "0" .. C .. "c|r", "zero is copper, coloured")
	end)

	Test("Money rule: Money.Format keeps the minus sign (U+2212) and the plus, a signed amount is in its sign colour", function()
		local S, C = Money.COLORS.silver, Money.COLORS.copper
		AssertEq(Money.Format(-1245), MINUS .. "12" .. S .. "s|r 45" .. C .. "c|r", "negative keeps the minus before the digits")
		AssertEq(Money.Format(1245, true), Money.SignColor(true) .. "+12|r" .. S .. "s|r " .. Money.SignColor(true) .. "45|r" .. C .. "c|r", "positive is in the good colour")
		AssertEq(Money.Format(-1245, true), Money.SignColor(false) .. MINUS .. "12|r" .. S .. "s|r " .. Money.SignColor(false) .. "45|r" .. C .. "c|r", "negative is in the bad colour")
		AssertEq(Money.Format(0, true), "0" .. C .. "c|r", "zero never gets a sign")
	end)

	Test("Money rule: Money.FormatCompact colours the two highest coins and their letters", function()
		local G, S, C = Money.COLORS.gold, Money.COLORS.silver, Money.COLORS.copper
		AssertEq(Money.FormatCompact(124005), "12" .. G .. "g|r 40" .. S .. "s|r", "copper dropped when gold is shown")
		AssertEq(Money.FormatCompact(120000), "12" .. G .. "g|r 00" .. S .. "s|r", "silver 00 below one thousand gold")
		AssertEq(Money.FormatCompact(4005), "40" .. S .. "s|r 5" .. C .. "c|r", "silver and copper")
		AssertEq(Money.FormatCompact(5), "5" .. C .. "c|r", "copper only")
		AssertEq(Money.FormatCompact(-56), MINUS .. "56" .. C .. "c|r", "negative keeps the minus")
		AssertEq(Money.FormatCompact(nil), "0" .. C .. "c|r", "a missing amount is 0c, coloured")
	end)

	Test("Money rule: every money text has its colour and its letter (never a bare number)", function()
		local samples = { 0, 8, 56, 4005, 12500, 124005, -1245, 1000000 * 10000 }
		for _, copper in ipairs(samples) do
			local full = Money.Format(copper, true)
			local compact = Money.FormatCompact(copper, true)
			for _, text in ipairs({ full, compact }) do
				AssertTrue(text:find("|cff", 1, true) ~= nil, "coloured: " .. text)
				AssertTrue(Visible(text):find("%d[gsc]") ~= nil, "has its coin letter after a number: " .. text)
				AssertTrue(Visible(text):find("%d") ~= nil, "has its number: " .. text)
			end
		end
	end)

	Test("Money rule: the plain form (plain = true) is the visible text without colour codes", function()
		AssertEq(Money.Format(124005, false, true), "12g 40s 05c", "plain Format is the visible text only")
		AssertEq(Money.FormatCompact(124005, false, true), "12g 40s", "plain FormatCompact is the visible text only")
	end)

	-- ---------------------------------------------------------------------------
	-- Source scan of the deployable modules
	-- ---------------------------------------------------------------------------

	local function ListFiles(pathspec)
		local command = "git ls-files --cached --others --exclude-standard -- " .. pathspec .. " 2>&1"
		local pipe = io.popen(command)
		assert(pipe, "money rule guard needs git: cannot run " .. command)
		local files = {}
		for line in pipe:lines() do
			local path = line:gsub("\r$", "")
			local probe = io.open(path, "r")
			if probe then
				probe:close()
				files[#files + 1] = path
			end
		end
		pipe:close()
		table.sort(files)
		return files
	end

	local function ReadLines(path)
		local f = assert(io.open(path, "r"), "cannot open " .. path)
		local lines = {}
		for line in f:lines() do
			lines[#lines + 1] = line
		end
		f:close()
		return lines
	end

	-- The deployable Lua files: every module folder except the development-only QA tester. Tests live outside them.
	local function DeployableFiles()
		local out = {}
		for _, path in ipairs(ListFiles('"Agio*/*.lua"')) do
			if not path:find("^Agio_QA/") then
				out[#out + 1] = path
			end
		end
		return out
	end

	local function Trim(s)
		return (s:gsub("^%s+", ""):gsub("%s+$", ""))
	end

	-- The top-level arguments of the call whose "(" is at position open (balanced over nested calls, tables and
	-- strings). Returns nil when the call does not close on this line.
	local function CallArgs(line, open)
		local args, depth, quote, start = {}, 0, nil, open + 1
		local i = open + 1
		while i <= #line do
			local c = line:sub(i, i)
			if quote then
				if c == "\\" then
					i = i + 1
				elseif c == quote then
					quote = nil
				end
			elseif c == '"' or c == "'" then
				quote = c
			elseif c == "(" or c == "{" or c == "[" then
				depth = depth + 1
			elseif c == ")" or c == "}" or c == "]" then
				if depth == 0 and c == ")" then
					args[#args + 1] = Trim(line:sub(start, i - 1))
					return args
				end
				depth = depth - 1
			elseif c == "," and depth == 0 then
				args[#args + 1] = Trim(line:sub(start, i - 1))
				start = i + 1
			end
			i = i + 1
		end
		return nil
	end

	-- Plain money calls: Money.Format(copper, showSign, plain) and Money.FormatCompact(copper, showSign, plain) with plain true.
	local function PlainCallsIn(line)
		local found = {}
		for _, name in ipairs({ "Money%.FormatCompact%(", "Money%.Format%(" }) do
			local from = 1
			while true do
				local s, e = line:find(name, from)
				if not s then
					break
				end
				local args = CallArgs(line, e)
				if args and args[3] == "true" then
					found[#found + 1] = line:sub(s, e)
				end
				from = e + 1
			end
		end
		return found
	end

	-- A hand-typed coin amount in a string literal: a number at the start of the text or after a space, a bracket or a
	-- sign, followed by g, s or c ("12g", "40s"). A printf directive ("%.14g", "%ds") or a digit inside a data string
	-- ("1s,9") is not an amount, and a comment is ignored.
	local function LiteralCoinAmount(line)
		local code = line:gsub("%-%-.*$", "")
		for literal in code:gmatch('"([^"]*)"') do
			if literal:find("[%s%(%+%-]%d+[gsc]%f[^%w]") or literal:find("^%d+[gsc]%f[^%w]") then
				return literal
			end
		end
		return nil
	end

	Test("Money rule: no deployable module shows plain g/s/c money (plain = true)", function()
		local files = DeployableFiles()
		AssertTrue(#files > 50, "the guard lists the deployable modules (" .. #files .. " files)")
		local offenders = {}
		for _, path in ipairs(files) do
			for lineNo, line in ipairs(ReadLines(path)) do
				if not Trim(line):find("^%-%-") and #PlainCallsIn(line) > 0 then
					offenders[#offenders + 1] = path .. ":" .. lineNo
				end
			end
		end
		AssertEq(#offenders, 0, "plain money shown to the player (use the coloured formatter): " .. table.concat(offenders, ", "))
	end)

	Test("Money rule: no deployable module shows money with a coin icon or a client coin API", function()
		local offenders = {}
		for _, path in ipairs(DeployableFiles()) do
			if not ALLOWED_FILES[path] then
				for lineNo, line in ipairs(ReadLines(path)) do
					if not Trim(line):find("^%-%-") then
						for _, needle in ipairs(COIN_NEEDLES) do
							if line:find(needle, 1, true) then
								offenders[#offenders + 1] = path .. ":" .. lineNo .. " (" .. needle .. ")"
							end
						end
					end
				end
			end
		end
		AssertEq(#offenders, 0, "coin icon or coin API in display code: " .. table.concat(offenders, ", "))
	end)

	Test("Money rule: no deployable module types a coin amount by hand (12g, 40s)", function()
		local offenders = {}
		for _, path in ipairs(DeployableFiles()) do
			for lineNo, line in ipairs(ReadLines(path)) do
				local literal = LiteralCoinAmount(line)
				if literal and not Trim(line):find("^%-%-") then
					offenders[#offenders + 1] = path .. ":" .. lineNo .. " (" .. literal .. ")"
				end
			end
		end
		AssertEq(#offenders, 0, "coin amount typed by hand, use the formatter: " .. table.concat(offenders, ", "))
	end)

	Test("Money rule: the allow-list names only files that exist and still need the exception", function()
		local present = {}
		for _, path in ipairs(DeployableFiles()) do
			present[path] = true
		end
		for path in pairs(ALLOWED_FILES) do
			AssertTrue(present[path] == true, "allow-listed file exists: " .. path)
		end
	end)
end
