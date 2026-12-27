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
end
