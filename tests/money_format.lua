-- Offline tests for the central money module: Money.Format (full amount), Money.FormatCompact (listings), the typed
-- amount readers and the BuyView price label. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Money = Agio.Money

	-- Removes the colour escapes so the assertions compare the visible text only.
	local function Plain(text)
		return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	end

	Test("Money.Format: full amount with all three parts, silver and copper with 2 digits once gold is shown", function()
		AssertEq(Plain(Money.Format(12500)), "1g 25s 00c", "1g 25s 00c")
		AssertEq(Plain(Money.Format(10025)), "1g 00s 25c", "1g 00s 25c")
		AssertEq(Plain(Money.Format(124005)), "12g 40s 05c", "12g 40s 05c")
	end)

	Test("Money.Format: silver without gold shows silver and copper, copper only below one silver", function()
		AssertEq(Plain(Money.Format(1245)), "12s 45c", "12s 45c")
		AssertEq(Plain(Money.Format(205)), "2s 05c", "2s 05c")
		AssertEq(Plain(Money.Format(56)), "56c", "56c")
		AssertEq(Plain(Money.Format(0)), "0c", "0c")
	end)

	Test("Money.Format: gold below one thousand has no separator", function()
		AssertEq(Plain(Money.Format(999 * 10000)), "999g 00s 00c", "999g 00s 00c")
	end)

	Test("Money.Format: gold is grouped by thousands with a dot", function()
		AssertEq(Plain(Money.Format(1000 * 10000)), "1.000g 00s 00c", "1.000g")
		AssertEq(Plain(Money.Format(1000000 * 10000)), "1.000.000g 00s 00c", "1.000.000g")
		AssertEq(Plain(Money.Format(123456789 * 10000 + 4321)), "123.456.789g 43s 21c", "123.456.789g 43s 21c")
	end)

	Test("Money.Format: sign, minus sign and plain text", function()
		AssertEq(Plain(Money.Format(-1245)), "\u{2212}12s 45c", "negative keeps the minus (U+2212)")
		AssertEq(Plain(Money.Format(1245, true)), "+12s 45c", "a positive amount gets the plus when asked")
		AssertEq(Plain(Money.Format(0, true)), "0c", "zero never gets a sign")
		AssertEq(Money.Format(1245, false, true), "12s 45c", "plain has no colour codes")
	end)

	Test("Money.FormatCompact: gold and silver, copper dropped", function()
		AssertEq(Plain(Money.FormatCompact(12500)), "1g 25s", "1g 25s")
		AssertEq(Plain(Money.FormatCompact(124000)), "12g 40s", "12g 40s")
		AssertEq(Plain(Money.FormatCompact(124005)), "12g 40s", "copper is not shown with gold")
		AssertEq(Plain(Money.FormatCompact(1200500)), "120g 05s", "silver has two digits once gold is shown")
	end)

	Test("Money.FormatCompact: exact gold below one thousand keeps the silver as 00s", function()
		AssertEq(Plain(Money.FormatCompact(120000)), "12g 00s", "silver is shown with two digits below one thousand gold")
		AssertEq(Plain(Money.FormatCompact(1500000)), "150g 00s", "150g 00s")
	end)

	Test("Money.FormatCompact: gold with no silver but with copper shows gold and 00s", function()
		AssertEq(Plain(Money.FormatCompact(120005)), "12g 00s", "copper dropped, silver zero still shown")
	end)

	Test("Money.FormatCompact: silver and copper, exact silver is shown as silver only", function()
		AssertEq(Plain(Money.FormatCompact(4005)), "40s 5c", "40s 5c")
		AssertEq(Plain(Money.FormatCompact(1245)), "12s 45c", "12s 45c")
		AssertEq(Plain(Money.FormatCompact(205)), "2s 5c", "2s 5c")
		AssertEq(Plain(Money.FormatCompact(4000)), "40s", "exact silver")
	end)

	Test("Money.FormatCompact: copper only below one silver", function()
		AssertEq(Plain(Money.FormatCompact(5)), "5c", "5c")
		AssertEq(Plain(Money.FormatCompact(56)), "56c", "56c")
		AssertEq(Plain(Money.FormatCompact(0)), "0c", "0c")
	end)

	Test("Money.FormatCompact: gold is grouped by thousands", function()
		AssertEq(Plain(Money.FormatCompact(1000000 * 10000)), "1.000.000g", "1.000.000g")
		AssertEq(Plain(Money.FormatCompact(1000000 * 10000 + 1000)), "1.000.000g", "from 1000 g on, the gold alone (prototype money())")
	end)

	Test("Money.FormatCompact: negative amounts get a leading minus sign, a zero amount never does", function()
		AssertEq(Plain(Money.FormatCompact(-56)), "\u{2212}56c", "minus sign U+2212")
		AssertEq(Plain(Money.FormatCompact(-12500)), "\u{2212}1g 25s", "minus sign U+2212, gold and silver")
		AssertEq(Plain(Money.FormatCompact(-0.4)), "0c", "a value that rounds to zero copper has no sign")
	end)

	Test("Money.FormatCompact: showSign adds a plus to positive amounts only", function()
		AssertEq(Plain(Money.FormatCompact(12500, true)), "+1g 25s", "+1g 25s")
		AssertEq(Plain(Money.FormatCompact(12500, true, true)), "+1g 25s", "plain with the sign")
		AssertEq(Plain(Money.FormatCompact(-12500, true, true)), "\u{2212}1g 25s", "plain negative")
		AssertEq(Plain(Money.FormatCompact(0, true, true)), "0c", "zero has no sign")
	end)

	Test("Money.FormatCompact: nil and non-numbers are shown as 0c", function()
		AssertEq(Plain(Money.FormatCompact(nil)), "0c", "nil")
		AssertEq(Plain(Money.FormatCompact("abc")), "0c", "non-number")
	end)

	Test("Money.FormatCompact: uses the same coin colours as Money.Format", function()
		local gold = Money.COLORS.gold
		local silver = Money.COLORS.silver
		local copper = Money.COLORS.copper
		AssertTrue(Money.FormatCompact(12500):find(gold, 1, true) ~= nil, "gold colour on the gold part")
		AssertTrue(Money.FormatCompact(12500):find(silver, 1, true) ~= nil, "silver colour on the silver part")
		AssertTrue(Money.FormatCompact(56):find(copper, 1, true) ~= nil, "copper colour on a copper-only amount")
		AssertTrue(Money.FormatCompact(1245):find(copper, 1, true) ~= nil, "copper colour on the copper part")
	end)

	Test("BuyView: the Auction House buy list price label uses FormatCompact", function()
		local fh = assert(io.open("Agio_AH/UI/BuyView.lua", "r"), "cannot open BuyView.lua")
		local src = fh:read("*a")
		fh:close()

		local line
		for candidate in (src .. "\n"):gmatch("([^\n]*)\n") do
			if candidate:find("btn._price:SetText(price", 1, true) then
				line = candidate
				break
			end
		end
		AssertTrue(line ~= nil, "the buy list price line exists in BuyView.lua")
		AssertTrue(line:find("Agio.Money.FormatCompact(price)", 1, true) ~= nil, "the price uses FormatCompact: " .. line)
		AssertTrue(line:find("FormatShort", 1, true) == nil, "the price no longer uses FormatShort: " .. line)
	end)

	Test("Money limits: the copper limit is 2^31-1, which is 214748g 36s 47c, and the gold limit is 214748", function()
		AssertEq(Money.MAX_COPPER, 2147483647, "2^31 - 1 copper")
		AssertEq(Money.MAX_GOLD, 214748, "whole gold within the limit")
		AssertEq(Money.MAX_SUBUNIT, 99, "silver and copper fields hold 0-99")
		AssertEq(Plain(Money.Format(Money.MAX_COPPER)), "214.748g 36s 47c", "the limit reads 214.748g 36s 47c")
	end)

	Test("Money.GroupThousands: groups with the one separator of the money text", function()
		AssertEq(Money.THOUSANDS_SEPARATOR, ".", "the money text groups with a dot")
		AssertEq(Money.GroupThousands(999), "999", "no separator below a thousand")
		AssertEq(Money.GroupThousands(1234), "1.234", "1.234")
		AssertEq(Money.GroupThousands(2147483647), "2.147.483.647", "the limit is grouped too")
		AssertEq(Plain(Money.Format(1234 * 10000)), "1.234g 00s 00c", "Money.Format uses the same grouping")
	end)

	Test("Money.ClampCopper: never below 0, never above the copper limit, and never above a given cap", function()
		AssertEq(Money.ClampCopper(-5), 0, "negative is 0")
		AssertEq(Money.ClampCopper(12.9), 12, "whole copper")
		AssertEq(Money.ClampCopper(2 ^ 40), Money.MAX_COPPER, "above the copper limit is the copper limit")
		AssertEq(Money.ClampCopper(Money.MAX_COPPER + 1), Money.MAX_COPPER, "2147483648 is clamped")
		AssertEq(Money.ClampCopper(5000, 999970), 5000, "under the cap is kept")
		AssertEq(Money.ClampCopper(2000000, 999970), 999970, "above the cap is clamped to the cap")
		AssertEq(Money.ClampCopper(5000, -10), 0, "a cap below 0 gives 0")
		AssertEq(Money.ClampCopper(5000, nil), 5000, "no cap: only the copper limit")
	end)

	Test("Money.ReadTypedAmount: only the digits count, separators typed or pasted are stripped and re-applied", function()
		local value, shown = Money.ReadTypedAmount("1123321", 214748)
		AssertEq(value, 214748, "clamped to the maximum")
		AssertEq(shown, "214.748", "shown with one separator")
		value, shown = Money.ReadTypedAmount("12.345")
		AssertEq(value, 12345, "a pasted 12.345 is 12345")
		AssertEq(shown, "12.345", "grouped as the money text")
		value, shown = Money.ReadTypedAmount("1.2.3.4")
		AssertEq(value, 1234, "separators anywhere are dropped")
		AssertEq(shown, "1.234", "and re-applied")
		value, shown = Money.ReadTypedAmount("a1b0c")
		AssertEq(value, 10, "letters are dropped")
		AssertEq(shown, "10", "the digits remain")
		value, shown = Money.ReadTypedAmount("0")
		AssertEq(value, 0, "a typed zero is 0")
		AssertEq(shown, "0", "and shows as 0 while typed")
	end)

	Test("Money.ReadTypedAmount: no digit is blank, and the value is capped by the copper limit when no maximum is given", function()
		local value, shown = Money.ReadTypedAmount("")
		AssertEq(value, 0, "empty is 0")
		AssertEq(shown, "", "and blank")
		value, shown = Money.ReadTypedAmount("-.,")
		AssertEq(value, 0, "no digit at all is 0")
		AssertEq(shown, "", "and blank")
		value, shown = Money.ReadTypedAmount("99999999999999999999999")
		AssertEq(value, Money.MAX_COPPER, "a huge number is capped by the copper limit")
		AssertEq(shown, "2.147.483.647", "and shown capped")
		value = Money.ReadTypedAmount("1234", 99)
		AssertEq(value, 99, "a field maximum clamps the digits")
	end)
end
