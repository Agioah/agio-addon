-- Guard of the single money formatter: the Auction House, Arbitrage, Farm and Mail windows format every amount through
-- Agio.Money (Money.Format for the full amount, Money.FormatCompact for listings). None of them keeps a local copy.
-- Two halves: a source scan of those four windows (no local money formatter, no bare call to one), and literal expected
-- texts of the core formatter for every input those windows can pass (nil, numbers, numeric strings and junk). The
-- expected texts are written out: the colours are Money.COLORS (gold ffd100, silver c7c7cf, copper eda55f) and the unit
-- letters are g, s and c. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Money = Agio.Money

	-- The windows that used to keep a local money formatter.
	local FILES = {
		"Agio_Deals/UI/DealsWindow.lua",
		"Agio_Farm/UI/FarmTab.lua",
		"Agio_Farm/UI/FarmWidget.lua",
		"Agio_Mail/UI/MailPanel.lua",
	}

	-- Names of the removed local wrappers. A definition or a bare call of any of them fails the scan.
	local WRAPPERS = { "Money", "Coins", "FormatMoney", "FormatMoneyCompact" }

	local function ReadLines(path)
		local f = assert(io.open(path, "r"), "cannot open " .. path)
		local lines = {}
		for line in f:lines() do
			lines[#lines + 1] = line
		end
		f:close()
		return lines
	end

	-- A bare call or definition: the name is not a field (`Agio.Money(`) and not part of a longer name (`FormatMoneyCompact(`).
	local function IsWrapperUse(line, name)
		local start = 1
		while true do
			local at = line:find(name .. "(", start, true)
			if not at then
				return false
			end
			local before = at > 1 and line:sub(at - 1, at - 1) or ""
			if not before:match("[%w_%.:]") then
				return true
			end
			start = at + 1
		end
	end

	Test("Money formatter: the four windows keep no local money formatter", function()
		for _, path in ipairs(FILES) do
			for number, line in ipairs(ReadLines(path)) do
				for _, name in ipairs(WRAPPERS) do
					AssertTrue(not IsWrapperUse(line, name), path .. ":" .. number .. " calls a local " .. name .. ", use Agio.Money")
				end
			end
		end
	end)

	Test("Money formatter: the four windows format through Agio.Money", function()
		local total = 0
		for _, path in ipairs(FILES) do
			for _, line in ipairs(ReadLines(path)) do
				if line:find("Agio.Money.Format", 1, true) then
					total = total + 1
				end
			end
		end
		AssertTrue(total >= 20, "the four windows call Agio.Money.Format / FormatCompact (found " .. total .. ")")
	end)

	-- Literal expected texts. Each row: the amount as the windows pass it, Money.Format and Money.FormatCompact (no sign,
	-- no plain flag). A string input is read as a number, and junk or nil reads as 0.
	local ROWS = {
		{ 0, "0|cffc98b5ac|r", "0|cffc98b5ac|r" },
		{ 8, "8|cffc98b5ac|r", "8|cffc98b5ac|r" },
		{ 56, "56|cffc98b5ac|r", "56|cffc98b5ac|r" },
		{ 1245, "12|cffb8bcc4s|r 45|cffc98b5ac|r", "12|cffb8bcc4s|r 45|cffc98b5ac|r" },
		{ 10000, "1|cffe5c158g|r 00|cffb8bcc4s|r 00|cffc98b5ac|r", "1|cffe5c158g|r 00|cffb8bcc4s|r" },
		{ 12500, "1|cffe5c158g|r 25|cffb8bcc4s|r 00|cffc98b5ac|r", "1|cffe5c158g|r 25|cffb8bcc4s|r" },
		{ 124005, "12|cffe5c158g|r 40|cffb8bcc4s|r 05|cffc98b5ac|r", "12|cffe5c158g|r 40|cffb8bcc4s|r" },
		{ 10000000, "1.000|cffe5c158g|r 00|cffb8bcc4s|r 00|cffc98b5ac|r", "1.000|cffe5c158g|r" },
		{ -1245, "\226\136\14612|cffb8bcc4s|r 45|cffc98b5ac|r", "\226\136\14612|cffb8bcc4s|r 45|cffc98b5ac|r" },
		{ "12500", "1|cffe5c158g|r 25|cffb8bcc4s|r 00|cffc98b5ac|r", "1|cffe5c158g|r 25|cffb8bcc4s|r" },
		{ "abc", "0|cffc98b5ac|r", "0|cffc98b5ac|r" },
		{ "", "0|cffc98b5ac|r", "0|cffc98b5ac|r" },
		{ "0", "0|cffc98b5ac|r", "0|cffc98b5ac|r" },
	}

	Test("Money formatter: the full amount is the literal text for every input the windows pass", function()
		for _, row in ipairs(ROWS) do
			AssertEq(Money.Format(row[1]), row[2], "Money.Format(" .. tostring(row[1]) .. ")")
		end
		AssertEq(Money.Format(nil), "0|cffc98b5ac|r", "nil reads as 0c in full (Farm widget and Mail panel)")
	end)

	Test("Money formatter: the listing amount is the literal text for every input the windows pass", function()
		for _, row in ipairs(ROWS) do
			AssertEq(Money.FormatCompact(row[1]), row[3], "Money.FormatCompact(" .. tostring(row[1]) .. ")")
		end
		AssertEq(Money.FormatCompact(nil), "0|cffc98b5ac|r", "nil lists as 0c, coloured")
	end)

	Test("Money formatter: the sign and the plain flag are the literal texts", function()
		AssertEq(Money.Format(12500, nil, true), "1g 25s 00c", "plain full amount has no colour codes")
		AssertEq(Money.FormatCompact(12500, nil, true), "1g 25s", "plain listing has no colour codes")
		AssertEq(Money.Format(1245, true), Money.SignColor(true) .. "+12|r|cffb8bcc4s|r " .. Money.SignColor(true) .. "45|r|cffc98b5ac|r", "a positive full amount gets a plus in the good colour")
		AssertEq(Money.FormatCompact(1245, true), Money.SignColor(true) .. "+12|r|cffb8bcc4s|r " .. Money.SignColor(true) .. "45|r|cffc98b5ac|r", "a positive listing gets a plus in the good colour")
		AssertEq(Money.FormatCompact(-0.4), "0|cffc98b5ac|r", "a value that rounds to 0c never gets a sign")
	end)
end
