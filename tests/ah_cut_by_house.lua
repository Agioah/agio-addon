-- Offline tests for the Auction House cut per house (Core/Money.lua, the single source): the cut of each house, the cut of
-- the house that is open now, the break-even price, and the compatibility helpers Agio.CalcAHFee / Agio.CalcAHNet /
-- Agio.IsNeutralAH. Loaded by tests/run.lua after the core.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Money = Agio.Money
	local AH = Agio.AH

	-- Runs fn with the given auction house open (neutral or faction), or closed when house is nil; the window is reset after.
	local function WithOpenHouse(house, fn)
		AH.ResetForTests()
		if house ~= nil then
			local saved = _G.UnitExists
			local savedGroup = _G.UnitFactionGroup
			local savedName = _G.UnitName
			_G.UnitExists = function(unit) return unit == "npc" end
			_G.UnitFactionGroup = function(unit)
				if unit == "npc" and house == "faction" then
					return "Horde"
				end
				return nil
			end
			_G.UnitName = function() return "Thrall" end
			local ok, err = pcall(function()
				AH.HandleShow()
				fn()
			end)
			_G.UnitExists, _G.UnitFactionGroup, _G.UnitName = saved, savedGroup, savedName
			AH.ResetForTests()
			if not ok then
				error(err, 0)
			end
			return
		end
		fn()
		AH.ResetForTests()
	end

	Test("Cut by house: 15 % for the neutral house, 5 % for a faction house or no house", function()
		AssertEq(Money.CutPctFor("neutral"), 15, "neutral house cut")
		AssertEq(Money.CutPctFor("faction"), 5, "faction house cut")
		AssertEq(Money.CutPctFor("horde"), 5, "horde house cut")
		AssertEq(Money.CutPctFor("alliance"), 5, "alliance house cut")
		AssertEq(Money.CutPctFor(nil), 5, "no house: the faction rate")
	end)

	Test("Cut by house: the current cut follows the open house and is 5 % while the Auction House is closed", function()
		WithOpenHouse(nil, function()
			AssertEq(Money.CurrentCutPct(), 5, "closed: 5 %")
		end)
		WithOpenHouse("neutral", function()
			AssertEq(Money.CurrentCutPct(), 15, "open neutral house: 15 %")
		end)
		WithOpenHouse("faction", function()
			AssertEq(Money.CurrentCutPct(), 5, "open faction house: 5 %")
		end)
	end)

	Test("Cut by house: CutAmount and NetAfterCut use the open house when no percent is given", function()
		WithOpenHouse("neutral", function()
			AssertEq(Money.CutAmount(10000), 1500, "15 % of 1g at the neutral house")
			AssertEq(Money.NetAfterCut(10000), 8500, "net of 1g at the neutral house")
		end)
		WithOpenHouse(nil, function()
			AssertEq(Money.CutAmount(10000), 500, "5 % of 1g while closed")
			AssertEq(Money.NetAfterCut(10000), 9500, "net of 1g while closed")
		end)
		AssertEq(Money.NetAfterCut(10000, 15), 8500, "an explicit percent is used as given")
	end)

	Test("Cut by house: Agio.CalcAHFee and Agio.CalcAHNet keep their flag and delegate to the core", function()
		AssertEq(Agio.CalcAHFee(10000, true), 1500, "neutral flag: 15 %")
		AssertEq(Agio.CalcAHNet(10000, true), 8500, "neutral flag net")
		AssertEq(Agio.CalcAHFee(10000, false), 500, "faction flag: 5 %")
		AssertEq(Agio.CalcAHNet(10000, false), 9500, "faction flag net")
		WithOpenHouse("neutral", function()
			AssertEq(Agio.CalcAHNet(10000), 8500, "no flag: the open house decides")
			AssertEq(Agio.IsNeutralAH(), true, "IsNeutralAH is true at the neutral house")
		end)
		WithOpenHouse(nil, function()
			AssertEq(Agio.IsNeutralAH(), false, "IsNeutralAH is false while closed")
		end)
	end)

	-- The smallest price whose net covers the cost, found by testing every price from 0 (the reference for BreakEven).
	local function BruteBreakEven(cost, pct)
		local v = 0
		while Money.NetAfterCut(v, pct) < cost do
			v = v + 1
		end
		return v
	end

	Test("Break-even: the smallest price whose net after the cut covers the cost", function()
		local costs = { 1, 19, 20, 100, 999, 1000, 9500, 10000, 123456 }
		for _, pct in ipairs({ 5, 15 }) do
			for i = 1, #costs do
				local cost = costs[i]
				AssertEq(Money.BreakEven(cost, pct), BruteBreakEven(cost, pct),
					"break-even of " .. cost .. "c at " .. pct .. " %")
			end
		end
	end)

	Test("Break-even: 15 % is cost * 1.1765, rounded up to a copper of the cut", function()
		local be = Money.BreakEven(1000, 15)
		AssertEq(be, 1176, "1g paid: 1176c sold nets 1000c after the 15 % cut")
		AssertTrue(Money.NetAfterCut(be, 15) >= 1000, "the break-even covers the cost")
		AssertTrue(Money.NetAfterCut(be - 1, 15) < 1000, "one copper less does not")
		-- 1.1765 is 100 / 85 rounded: it is one copper off at 1g and up to a few coppers off at larger costs, so the exact
		-- estimate ceil(cost * 100 / 85) is the one the search starts from.
		for _, cost in ipairs({ 1000, 10000, 250000 }) do
			local estimate = math.ceil(cost * 100 / 85)
			AssertTrue(math.abs(Money.BreakEven(cost, 15) - estimate) <= 1,
				"the 100/85 estimate of " .. cost .. "c is within one copper")
		end
		AssertTrue(math.abs(Money.BreakEven(1000, 15) - math.ceil(1000 * 1.1765)) <= 1,
			"at 1g the 1.1765 estimate is within one copper")
	end)

	Test("Break-even: the open house sets the cut, zero costs nothing and a 100 % cut has no break-even", function()
		WithOpenHouse("neutral", function()
			AssertEq(Money.BreakEven(1000), 1176, "the neutral house cut is the default")
		end)
		WithOpenHouse(nil, function()
			AssertEq(Money.BreakEven(1000), BruteBreakEven(1000, 5), "closed: the 5 % cut is the default")
		end)
		AssertEq(Money.BreakEven(0, 15), 0, "a free item breaks even at 0")
		AssertEq(Money.BreakEven(1000, 100), nil, "no price covers a 100 % cut")
	end)
end
