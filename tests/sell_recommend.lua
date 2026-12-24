-- Offline tests of the recommended price of the Sell view (#245): the pure rule of SellPlanner.RecommendPrice (every case of
-- the prototype's recommend(): ties, the player's own lots, the rounding to silver, missing data), the place of the player's
-- price line in the competition list (SellPlanner.HereIndex, OfferRowAt, ShowsHereLine). Loaded by tests/run.lua:
--   assert(loadfile("../tests/sell_recommend.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local SP = Agio.MODULES.SellPlanner

	-- A lot of another player: its unit price and units for sale.
	local function Lot(price, qty)
		return { unitPrice = price, qty = qty or 1 }
	end

	Test("Sell recommended price: no market price means no recommendation", function()
		AssertEq(SP.RecommendPrice(nil, { Lot(9000) }).kind, "none", "a missing market price")
		AssertEq(SP.RecommendPrice(0, { Lot(9000) }).kind, "none", "a zero market price")
		AssertEq(SP.RecommendPrice(-5, {}).kind, "none", "a negative market price")
	end)

	Test("Sell recommended price: no other offer posts at 99 % of the market, rounded down to the silver", function()
		local rec = SP.RecommendPrice(10000, {})
		AssertEq(rec.kind, "price", "a price, not a wait")
		AssertEq(rec.price, 9900, "99 % of 100 silver is 99 silver")
		AssertEq(rec.cause, "nobody", "the cause is nobody")
		AssertEq(SP.RecommendPrice(12345, nil).price, 12200, "12221.55 rounds down to 12200 (whole silver)")
	end)

	Test("Sell recommended price: the cheapest offer from 90 % to 100 % of the market is posted as it is", function()
		local at90 = SP.RecommendPrice(10000, { Lot(9000) })
		AssertEq(at90.kind, "price", "exactly 90 % is not a wait")
		AssertEq(at90.price, 9000, "90 % is the price itself")
		AssertEq(at90.cause, "same", "the cause is same")
		AssertEq(SP.RecommendPrice(10000, { Lot(9900) }).price, 9900, "99 % is the price itself")
	end)

	Test("Sell recommended price: over 99 % of the market the price is capped at 99 % and rounded to the silver", function()
		local at100 = SP.RecommendPrice(10000, { Lot(10000) })
		AssertEq(at100.price, 9900, "an offer at the market is posted at 99 %")
		AssertEq(at100.cause, "under_market", "the cause is under_market")
		AssertEq(SP.RecommendPrice(10000, { Lot(9950) }).price, 9900, "99.5 % is capped at 99 %")
		AssertEq(SP.RecommendPrice(1234, { Lot(1200) }).price, 1200, "1200 is under 99 % of 1234 (1221.66): kept as it is")
		AssertEq(SP.RecommendPrice(1234, { Lot(1230) }).price, 1200, "1230 is capped at 99 % rounded to silver (1200)")
	end)

	Test("Sell recommended price: under 90 % of the market means better to wait, and the cheapest offer is the reference", function()
		local rec = SP.RecommendPrice(10000, { Lot(8999), Lot(9500) })
		AssertEq(rec.kind, "wait", "a wait, not a price")
		AssertEq(rec.cause, "cheapest", "the cause is the cheapest offer")
		AssertEq(rec.reference, 8999, "the reference is the cheapest offer")
		AssertEq(rec.price, nil, "a wait has no price")
	end)

	Test("Sell recommended price: over the market, one silver below the lot with the most units up to 150 %", function()
		-- 10100 (5 units), 10400 (12), 10900 (20), 16000 (50, over 150 %): the 10900 lot has the most units in range.
		local rec = SP.RecommendPrice(10000, { Lot(10100, 5), Lot(10400, 12), Lot(10900, 20), Lot(16000, 50) })
		AssertEq(rec.kind, "price", "a price")
		AssertEq(rec.cause, "wall", "the cause is the wall")
		AssertEq(rec.price, 10800, "one silver under 10900")
		AssertEq(rec.wallQty, 20, "the stack of the wall")
		AssertEq(rec.wall.unitPrice, 10900, "the wall is that lot")
	end)

	Test("Sell recommended price: a tie in units goes to the cheapest lot of the stack", function()
		local rec = SP.RecommendPrice(10000, { Lot(10400, 10), Lot(10200, 10), Lot(10600, 3) })
		AssertEq(rec.price, 10100, "the cheapest of the two 10-unit lots, one silver under")
		AssertEq(rec.wallQty, 10, "the stack is 10")
	end)

	Test("Sell recommended price: a lot at exactly 150 % is still a wall, one over it is not", function()
		AssertEq(SP.RecommendPrice(10000, { Lot(15000, 4) }).cause, "wall", "15000 is 150 %: a wall")
		AssertEq(SP.RecommendPrice(10000, { Lot(15000, 4) }).price, 14900, "one silver under 15000")
		local over = SP.RecommendPrice(10000, { Lot(15100, 9) })
		AssertEq(over.cause, "all_dearer", "15100 is over 150 %: nothing to undercut")
		AssertEq(over.price, 15000, "150 % of the market, rounded to the silver")
	end)

	Test("Sell recommended price: the player's own lots never count", function()
		local own = { unitPrice = 9000, qty = 4, isMine = true }
		AssertEq(SP.RecommendPrice(10000, { own }).cause, "nobody", "only own lots: nobody else sells")
		local rec = SP.RecommendPrice(10000, { own, Lot(10300, 4) })
		AssertEq(rec.cause, "wall", "the own 9000 lot does not make the cheapest offer")
		AssertEq(rec.price, 10200, "the price comes from the other player's lot")
		AssertEq(SP.RecommendPrice(10000, { own, Lot(9500, 2) }).cause, "same", "the cheapest of another player counts")
	end)

	Test("Sell recommended price: a vendor that pays more means sell to the vendor, with the cheapest offer as the reference", function()
		local rec = SP.RecommendPrice(10000, { Lot(9500), Lot(10300) }, true)
		AssertEq(rec.kind, "wait", "a wait")
		AssertEq(rec.cause, "vendor", "the cause is the vendor")
		AssertEq(rec.reference, 9500, "the price box opens on the cheapest offer")
		AssertEq(SP.RecommendPrice(10000, {}, true).reference, nil, "no offers: no reference")
	end)

	Test("Sell recommended price: missing or broken offer data is skipped, and a price under one copper is no recommendation", function()
		local rec = SP.RecommendPrice(10000, { { qty = 3 }, { unitPrice = 0 }, { price = 9000, qty = nil } })
		AssertEq(rec.kind, "price", "a price")
		AssertEq(rec.cause, "same", "the lot with a price (qty missing counts as one) is the cheapest")
		AssertEq(rec.price, 9000, "its price")
		AssertEq(SP.RecommendPrice(50, {}).kind, "none", "49 copper rounds to no silver: no recommendation")
	end)

	Test("Sell recommended price: the same offers and market always give the same answer (ties keep the list order)", function()
		local offers = { Lot(9800, 2), Lot(9800, 5), Lot(10200, 5) }
		local a = SP.RecommendPrice(10000, offers)
		local b = SP.RecommendPrice(10000, offers)
		AssertEq(a.price, b.price, "the same price")
		AssertEq(a.cause, "same", "the cheapest tie of 98 % is kept")
		AssertEq(a.price, 9800, "posted at 98 %")
	end)

	Test("Sell price line: the line sits before the first offer at its price or over it (an equal price goes above the others)", function()
		local offers = { Lot(9000), Lot(9500), Lot(9500), Lot(10000) }
		AssertEq(SP.HereIndex(offers, 9500), 2, "an equal price goes above the first 9500 lot")
		AssertEq(SP.HereIndex(offers, 9600), 4, "between 9500 and 10000 it goes before 10000")
		AssertEq(SP.HereIndex(offers, 8000), 1, "under every offer it is the first row")
		AssertEq(SP.HereIndex(offers, 11000), 5, "over every offer it is the last row")
		AssertEq(SP.HereIndex(offers, 0), nil, "no price, no line")
		AssertEq(SP.HereIndex({}, 9500), nil, "no offers, no line")
	end)

	Test("Sell price line: the drawn list skips the line row and keeps each offer's own row", function()
		AssertEq(SP.OfferRowAt(2, 1), 1, "the row above the line is the first offer")
		AssertEq(SP.OfferRowAt(2, 2), nil, "the line row shows no offer")
		AssertEq(SP.OfferRowAt(2, 3), 2, "the row under the line is the second offer")
		AssertEq(SP.OfferRowAt(2, 4), 3, "and the list goes on, one offer per row")
		AssertEq(SP.OfferRowAt(nil, 4), 4, "without a line the rows are the offers")
	end)

	Test("Sell price line: it shows with the price order (or none) and hides under another column sort", function()
		AssertEq(SP.ShowsHereLine(nil), true, "no sort keeps the line")
		AssertEq(SP.ShowsHereLine("price", false), true, "price ascending keeps the line")
		AssertEq(SP.ShowsHereLine("price", true), false, "price descending hides it")
		AssertEq(SP.ShowsHereLine("owners", false), false, "another column hides it")
	end)
end
