-- Offline tests of the Sell box's price rule (SellPlanner.CheapestUnit and OpeningPrice, #160): the lowest price for sale of
-- an item by its unit price, the player's own lots included, of its own variant only, and the fallbacks when no offer is
-- for sale. Pure: no frame, no client. Loaded by tests/run.lua:
--   assert(loadfile("../tests/sell_lowest_price.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local SP = Agio.MODULES.SellPlanner

	local function Lot(unit, mine, variant, qty, price)
		return { unitPrice = unit, price = price or unit, qty = qty or 1, isMine = mine == true, variant = variant }
	end

	Test("Sell lowest price: the cheapest unit price of the offers is the price, far under or far over the market", function()
		AssertEq(SP.CheapestUnit({ Lot(3000), Lot(9000) }), 3000, "the lowest offer, whatever the market says")
		AssertEq(SP.CheapestUnit({ Lot(15000), Lot(16000) }), 15000, "far over: the lowest offer too")
		AssertEq(SP.CheapestUnit({ Lot(9000), Lot(3000) }), 3000, "the order of the list does not matter")
	end)

	Test("Sell lowest price: the player's own lot counts, and an offer with no unit price is not one", function()
		AssertEq(SP.CheapestUnit({ Lot(8000, true), Lot(9000) }), 8000, "the own lot is the lowest for sale")
		AssertEq(SP.CheapestUnit({ { price = 5000, qty = 1 }, Lot(9000) }), 9000, "an offer with no unit price is skipped")
		AssertEq(SP.CheapestUnit({ Lot(0), Lot(9000) }), 9000, "an offer at 0 is not a price")
	end)

	Test("Sell lowest price: a stack's total is never the price, only its unit price", function()
		AssertEq(SP.CheapestUnit({ Lot(10000, false, nil, 2, 20000), Lot(11000) }), 10000, "a two-unit stack at 200 silver is 100 silver a unit")
	end)

	Test("Sell lowest price: only the offers of the item's own variant count", function()
		AssertEq(SP.CheapestUnit({ Lot(4000, false, "3:12"), Lot(9000, false, "0:0") }, "0:0"), 9000, "another variant is not this item")
		AssertEq(SP.CheapestUnit({ Lot(4000, false, "3:12") }, "0:0"), nil, "no offer of its variant: none")
		AssertEq(SP.CheapestUnit({ Lot(4000, false, "3:12") }, nil), 4000, "an item with no variant takes every offer")
		AssertEq(SP.CheapestUnit({ Lot(4000) }, "0:0"), 4000, "an offer with no variant is taken for the item")
	end)

	Test("Sell lowest price: no offer at all, nil", function()
		AssertEq(SP.CheapestUnit(nil), nil, "no list")
		AssertEq(SP.CheapestUnit({}), nil, "an empty list")
	end)

	Test("Sell opening price: the cheapest offer wins over the market price", function()
		AssertEq(SP.OpeningPrice({ Lot(3000) }, nil, 10000, 0, 0), 3000, "the cheapest offer, far under the market")
		AssertEq(SP.OpeningPrice({ Lot(15000) }, nil, 10000, 9000, 0), 15000, "the cheapest offer, far over the market, and not the remembered one")
	end)

	Test("Sell opening price: the answer in with no offer opens on the market price", function()
		AssertEq(SP.OpeningPrice({}, nil, 10000, 9000, 4000), 10000, "nobody sells it: the market price first")
	end)

	Test("Sell opening price: while the answer is on its way the lowest known price of this visit, then the market", function()
		AssertEq(SP.OpeningPrice(nil, nil, 10000, 7000, 4000), 7000, "the answer is not in: the lowest known of this visit")
		AssertEq(SP.OpeningPrice(nil, nil, 10000, 0, 4000), 10000, "no lowest known: the market price")
		AssertEq(SP.OpeningPrice(nil, nil, 0, 0, 4000), 4000, "no market and no lowest known: the list's own price")
		AssertEq(SP.OpeningPrice(nil, nil, 0, 0, nil), 0, "nothing known: 0, the box is cleared")
	end)

	Test("Sell opening price: no market price with the answer in opens on the last known lowest, else the list's price", function()
		AssertEq(SP.OpeningPrice({}, nil, 0, 6500, 4000), 6500, "no market: the last known lowest first")
		AssertEq(SP.OpeningPrice({}, nil, 0, 0, 4000), 4000, "no market and nothing known: the list's own price")
	end)

	Test("Sell opening price: the variant of the item decides which offers count", function()
		AssertEq(SP.OpeningPrice({ Lot(4000, false, "3:12"), Lot(9000, false, "0:0") }, "0:0", 10000, 0, 0), 9000, "the lowest offer of its variant")
		AssertEq(SP.OpeningPrice({ Lot(4000, false, "3:12") }, "0:0", 10000, 0, 0), 10000, "no offer of its variant: the market price")
	end)

	-- Issue #221: far-below median rule shared by the warning triangle and SellPlanner.OpeningPrice.
	Test("Far-below (#221): two bait offers below 50% of the first-five median are both marked and Sell steps up", function()
		local offers = { Lot(1000), Lot(1500), Lot(10000), Lot(10500), Lot(11000), Lot(50000) }
		local median = SP.FarBelowMedian(offers)
		AssertEq(median, 10000, "median of first 5 sorted (1000, 1500, 10000, 10500, 11000) is 10000")
		AssertTrue(SP.IsFarBelow(1000, median), "first bait is far below")
		AssertTrue(SP.IsFarBelow(1500, median), "second bait is far below")
		AssertTrue(not SP.IsFarBelow(10000, median), "median offer is not far below")
		local price, stepped = SP.SteppedPrice(offers)
		AssertEq(price, 10000, "Sell steps up to the lowest non-bait offer")
		AssertTrue(stepped, "stepped flag is true")
		AssertEq(SP.OpeningPrice(offers, nil, 9000, 0, 0), 10000, "OpeningPrice uses the exact stepped offer")
		AssertEq(SP.CheapestUnit(offers), 1000, "CheapestUnit still returns the real lowest price")
	end)

	Test("Far-below (#221): fewer than three offers give no notice and no step", function()
		local two = { Lot(100), Lot(10000) }
		AssertEq(SP.FarBelowMedian(two), nil, "two offers in all: no median")
		local price, stepped = SP.SteppedPrice(two)
		AssertEq(price, 100, "keeps cheapest offer")
		AssertTrue(not stepped, "no step with only two offers")
	end)

	Test("Far-below (#221): all equal offers give no notice and no step", function()
		local eq = { Lot(5000), Lot(5000), Lot(5000), Lot(5000) }
		local median = SP.FarBelowMedian(eq)
		AssertEq(median, 5000, "median is 5000")
		AssertTrue(not SP.IsFarBelow(5000, median), "equal offer is not far below")
		local price, stepped = SP.SteppedPrice(eq)
		AssertEq(price, 5000, "opening price stays 5000")
		AssertTrue(not stepped, "no step when all equal")
	end)

	Test("Far-below (#221): the player's own bait offer is treated like any other offer", function()
		local offers = { Lot(2000, true), Lot(10000), Lot(10500), Lot(11000) }
		local median = SP.FarBelowMedian(offers)
		AssertEq(median, 10250, "even sample of 4 averages middle two (10000, 10500)")
		AssertTrue(SP.IsFarBelow(2000, median), "player's own bait is marked")
		local price, stepped = SP.SteppedPrice(offers)
		AssertEq(price, 10000, "Sell steps past player's own bait to 10000")
		AssertTrue(stepped, "stepped past own bait")
	end)

	Test("Far-below (#221): another variant is excluded from the median and the step", function()
		local offers = { Lot(1000, false, "3:12"), Lot(10000, false, "0:0"), Lot(10500, false, "0:0"), Lot(11000, false, "0:0") }
		local median = SP.FarBelowMedian(offers, "0:0")
		AssertEq(median, 10500, "median of variant 0:0 ignores the cheap 3:12 offer")
		local price, stepped = SP.SteppedPrice(offers, "0:0")
		AssertEq(price, 10000, "variant 0:0 opens on its own lowest offer")
		AssertTrue(not stepped, "no step because 0:0 has no bait offer")
	end)

	Test("Far-below (#221): non-stackable items follow the same rule on unit price", function()
		local gear = {
			{ unitPrice = 5000, price = 5000, qty = 1, maxStack = 1 },
			{ unitPrice = 50000, price = 50000, qty = 1, maxStack = 1 },
			{ unitPrice = 52000, price = 52000, qty = 1, maxStack = 1 },
			{ unitPrice = 55000, price = 55000, qty = 1, maxStack = 1 },
		}
		local median = SP.FarBelowMedian(gear)
		AssertEq(median, 51000, "median of non-stackable gear")
		AssertTrue(SP.IsFarBelow(5000, median), "bait gear offer is flagged")
		local price, stepped = SP.SteppedPrice(gear)
		AssertEq(price, 50000, "Sell opens on 50000")
		AssertTrue(stepped, "stepped up for gear")
	end)

	Test("Far-below (#221): exactly 50 percent of the median is NOT far below", function()
		local offers = { Lot(5000), Lot(10000), Lot(10000), Lot(10000), Lot(10000) }
		local median = SP.FarBelowMedian(offers)
		AssertEq(median, 10000, "median is 10000")
		AssertTrue(not SP.IsFarBelow(5000, median), "5000 is exactly 50% of 10000 -> not far below")
		AssertTrue(SP.IsFarBelow(4999, median), "4999 is strictly under 50% of 10000 -> far below")
		local price, stepped = SP.SteppedPrice(offers)
		AssertEq(price, 5000, "exactly 50% keeps 5000")
		AssertTrue(not stepped, "no step at exactly 50%")
	end)

	Test("Far-below (#221): a new answer changes which offer is marked", function()
		local before = { Lot(3800), Lot(12200), Lot(12700), Lot(13600), Lot(14300) }
		local medBefore = SP.FarBelowMedian(before)
		AssertTrue(SP.IsFarBelow(3800, medBefore), "3800 is far below before the answer")
		AssertTrue(not SP.IsFarBelow(12200, medBefore), "12200 is normal before")
		local after = { Lot(3800), Lot(3900), Lot(4000), Lot(12200), Lot(12700) }
		local medAfter = SP.FarBelowMedian(after)
		AssertEq(medAfter, 4000, "median drops to 4000 after new low offers arrive")
		AssertTrue(not SP.IsFarBelow(3800, medAfter), "3800 is no longer far below")
		local price, stepped = SP.SteppedPrice(after)
		AssertEq(price, 3800, "opening price follows the new normal range")
		AssertTrue(not stepped, "no step once 3800 is within 50% of median")
	end)
end
