-- Pure tests of Agio.MODULES.ItemListSort: the toggle cycle (ascending, descending, off) of the Sell bag list, the price
-- and %MKT orders of the Sell lists (OfferColumns.PctOf), ties by id, items without a value last in both directions,
-- stability, the selected-row scroll and that the input list is never changed. The Buy order menu (Manual, Nombre,
-- Precio, % del mercado: SortByOrder, OrderText) is tested at the end: ascending, items without a value last, ties kept
-- in their position.
return function(Test, AssertEq, AssertTrue)
	local S = _G.Agio.MODULES.ItemListSort

	local function Ids(list)
		local out = {}
		for i = 1, #list do
			out[i] = tostring(list[i].id)
		end
		return table.concat(out, ",")
	end

	-- Two copper prices: item 1 at 100, 4 and 7 at 300 (tie by id), 10 at 500, 5 at 900. Items 2, 9 have no price
	-- and item 6 has a zero price, which is no price either.
	local PRICES = { ["i:1"] = 100, ["i:4"] = 300, ["i:7"] = 300, ["i:10"] = 500, ["i:5"] = 900, ["i:6"] = 0 }
	local function PriceOf(item)
		return PRICES[item.key]
	end

	-- The folded name of an item, the text a name order sorts by (the Buy view folds it the same way).
	local function FoldedName(item)
		return _G.Agio.ItemMatch.Normalize(item.name)
	end

	local function Items()
		return {
			{ id = 10, key = "i:10", name = "Árbol" },
			{ id = 4, key = "i:4", name = "arco" },
			{ id = 7, key = "i:7", name = "Bolsa" },
			{ id = 2, key = "i:2", name = "ánfora" },
			{ id = 9, key = "i:9", name = "Zeta" },
			{ id = 5, key = "i:5", name = "bolsa" },
			{ id = 1, key = "i:1", name = "ANFORA" },
			{ id = 6, key = "i:6", name = "cero" },
		}
	end

	Test("ItemListSort: the state cycles ascending, descending and off", function()
		local st = S.NewState()
		AssertEq(st.dir, nil, "a new state is the default order")
		st = S.Cycle(st)
		AssertEq(st.dir, "asc", "first click: ascending")
		st = S.Cycle(st)
		AssertEq(st.dir, "desc", "second click: descending")
		st = S.Cycle(st)
		AssertEq(st.dir, nil, "third click: off")
	end)

	Test("ItemListSort: default keeps the list order, and the input list is never changed", function()
		local items = Items()
		local out = S.Sort(items, S.NewState(), PriceOf)
		AssertEq(Ids(out), "10,4,7,2,9,5,1,6", "default order is the order the list came in")
		AssertEq(Ids(items), "10,4,7,2,9,5,1,6", "the input list is untouched")
		AssertTrue(out ~= items, "a new list is returned")
	end)

	Test("ItemListSort: price ascending puts the cheapest first, ties by id, price-less items last", function()
		local out = S.Sort(Items(), S.Cycle(S.NewState()), PriceOf)
		AssertEq(Ids(out), "1,4,7,10,5,2,6,9", "100, 300 (4, 7), 500, 900, then no price (zero counts as none) by id")
	end)

	Test("ItemListSort: price descending puts the dearest first, price-less items still last", function()
		local out = S.Sort(Items(), S.Cycle(S.Cycle(S.NewState())), PriceOf)
		AssertEq(Ids(out), "5,10,4,7,1,2,6,9", "900, 500, 300 (4, 7), 100, then no price by id: never first")
	end)

	Test("ItemListSort: items without a price are last in both directions, and prices are read only for a price order", function()
		local asked = 0
		local counting = function(item)
			asked = asked + 1
			return PriceOf(item)
		end
		S.Sort(Items(), S.NewState(), counting)
		AssertEq(asked, 0, "the default order does not read prices")
		local asc = S.Sort(Items(), S.Cycle(S.NewState()), counting)
		local desc = S.Sort(Items(), S.Cycle(S.Cycle(S.NewState())), counting)
		AssertEq(asc[#asc].id, 9, "ascending ends with the last price-less item")
		AssertEq(desc[#desc].id, 9, "descending ends with the last price-less item")
		AssertTrue(asked > 0, "the price orders read the price through the passed function")
	end)

	Test("ItemListSort: the sort is stable: equal items keep their order", function()
		local twins = {
			{ id = 7, key = "bag:a", name = "Hierba" },
			{ id = 7, key = "bag:b", name = "Hierba" },
			{ id = 7, key = "bag:c", name = "Hierba" },
		}
		local function Keys(list)
			local out = {}
			for i = 1, #list do
				out[i] = list[i].key
			end
			return table.concat(out, ",")
		end
		local same = function() return 50 end
		AssertEq(Keys(S.Sort(twins, S.Cycle(S.NewState()), same)), "bag:a,bag:b,bag:c", "ascending keeps the input order of equal prices")
		AssertEq(Keys(S.Sort(twins, S.Cycle(S.Cycle(S.NewState())), same)), "bag:a,bag:b,bag:c", "descending keeps the input order of equal prices")
	end)

	Test("ItemListSort: an empty or missing list gives an empty list", function()
		AssertEq(#S.Sort({}, S.Cycle(S.NewState()), PriceOf), 0, "empty list")
		AssertEq(#S.Sort(nil, S.NewState(), PriceOf), 0, "missing list")
	end)

	Test("ItemListSort: IndexOf finds the displayed row of the selected item by key", function()
		local shown = S.Sort(Items(), S.Cycle(S.NewState()), PriceOf)
		AssertEq(S.IndexOf(shown, { key = "i:10" }), 4, "item 10 is the fourth row in price ascending")
		AssertEq(S.IndexOf(shown, { key = "i:99" }), 0, "an item not listed is 0")
		AssertEq(S.IndexOf(shown, nil), 0, "no selection is 0")
	end)

	Test("ItemListSort: ScrollOffset keeps the selected row inside the window and moves as little as possible", function()
		AssertEq(S.ScrollOffset(5, 0, 3, 10), 2, "row 5 below a window of 3 rows: the window ends on it")
		AssertEq(S.ScrollOffset(1, 4, 3, 10), 0, "row 1 above the window: the window starts on it")
		AssertEq(S.ScrollOffset(3, 1, 3, 10), 1, "a visible row does not move the window")
		AssertEq(S.ScrollOffset(0, 4, 3, 10), 4, "no selection keeps the offset")
		AssertEq(S.ScrollOffset(10, 0, 3, 10), 7, "the last row: the window ends on the last row")
		AssertEq(S.ScrollOffset(2, 9, 3, 4), 1, "the offset is clamped to the list length")
	end)

	-- The %MKT column sorts by the exact percent of its row (OfferColumns.PctOf), with the same toggle and rules.
	local OC = _G.Agio.MODULES.OfferColumns
	local function PctItems()
		return {
			{ id = 1, key = "i:1", price = 1200, typical = 1000 }, -- 120%
			{ id = 2, key = "i:2", price = 900, typical = 1000 }, -- 90%
			{ id = 3, key = "i:3", price = 500, typical = nil }, -- no market value
			{ id = 4, key = "i:4", price = 1000, typical = 1000 }, -- 100%
			{ id = 5, key = "i:5", price = nil, typical = 1000 }, -- no price
		}
	end
	local function PctOfItem(item)
		return OC.PctOf(item.price, item.typical)
	end

	Test("OfferColumns.PctOf: the exact percent of a price over its market value, nil without a value", function()
		AssertEq(OC.PctOf(1050, 1000), 105, "105% of the market")
		AssertEq(OC.PctOf(nil, 1000), nil, "no price is no percent")
		AssertEq(OC.PctOf(1000, nil), nil, "no market value is no percent")
		AssertEq(OC.PctOf(1000, 0), nil, "a zero market value is no percent")
		AssertEq(OC.PctOf(0, 1000), nil, "a zero price is no percent")
	end)

	Test("ItemListSort: %MKT ascending puts the lowest percent first, rows without a market value or a price last by id", function()
		local out = S.Sort(PctItems(), S.Cycle(S.NewState()), PctOfItem)
		AssertEq(Ids(out), "2,4,1,3,5", "90%, 100%, 120%, then no market value (3) and no price (5), by id")
	end)

	Test("ItemListSort: %MKT descending puts the highest percent first, rows without a value still last", function()
		local out = S.Sort(PctItems(), S.Cycle(S.Cycle(S.NewState())), PctOfItem)
		AssertEq(Ids(out), "1,4,2,3,5", "120%, 100%, 90%, then no value by id: never first")
	end)

	Test("ItemListSort: %MKT orders by the exact percent, so two rows that show the same rounded figure keep their true order", function()
		local rows = {
			{ id = 8, key = "i:8", price = 1004, typical = 1000 }, -- 100.4%, shows 100%
			{ id = 9, key = "i:9", price = 1002, typical = 1000 }, -- 100.2%, shows 100%
		}
		AssertEq(OC.FormatPctColor(rows[1].price, rows[1].typical):find("100%", 1, true) ~= nil, true, "both show 100%")
		AssertEq(OC.FormatPctColor(rows[2].price, rows[2].typical):find("100%", 1, true) ~= nil, true, "both show 100%")
		AssertEq(Ids(S.Sort(rows, S.Cycle(S.NewState()), PctOfItem)), "9,8", "ascending: 100.2% before 100.4%")
		AssertEq(Ids(S.Sort(rows, S.Cycle(S.Cycle(S.NewState())), PctOfItem)), "8,9", "descending: 100.4% before 100.2%")
	end)

	Test("ItemListSort: the order menu lists Manual, Nombre, Precio and % del mercado, with the shared ahorder texts", function()
		AssertEq(table.concat(S.ORDERS, ","), ",name,price,mkt", "the menu order")
		AssertEq(S.OrderText(""), _G.Agio.Strings.T("ahorder", "order_manual"), "Manual is the empty key")
		AssertEq(S.OrderText("name"), _G.Agio.Strings.T("ahorder", "order_name"), "Nombre")
		AssertEq(S.OrderText("price"), _G.Agio.Strings.T("ahorder", "order_price"), "Precio")
		AssertEq(S.OrderText("mkt"), _G.Agio.Strings.T("ahorder", "order_mkt"), "% del mercado")
		AssertEq(table.concat(S.NAMED_ORDERS, ","), "name,price,mkt", "the categories have no Manual order")
		AssertEq(S.OrderText("", true), _G.Agio.Strings.T("ahorder", "order_sales"), "the ranking calls its own order Ventas")
		AssertEq(S.OrderText("price", true), _G.Agio.Strings.T("ahorder", "order_price"), "and the others keep their name")
		AssertEq(S.OrderText("unknown"), _G.Agio.Strings.T("ahorder", "order_manual"), "an unknown key reads as Manual")
	end)

	Test("ItemListSort.SortByOrder: Manual keeps the list, and the input list is never changed", function()
		local list = Items()
		AssertEq(Ids(S.SortByOrder(list, "", PriceOf)), "10,4,7,2,9,5,1,6", "Manual keeps the order")
		AssertEq(Ids(S.SortByOrder(list, nil, PriceOf)), "10,4,7,2,9,5,1,6", "no key keeps the order")
		AssertEq(Ids(S.SortByOrder(list, "name", FoldedName)), "2,1,10,4,7,5,6,9", "name sorts ascending")
		AssertEq(Ids(list), "10,4,7,2,9,5,1,6", "the input list keeps its order")
	end)

	Test("ItemListSort.NewJob: the order done in parts is the one SortByOrder gives, whatever the size of the parts", function()
		local seed = 7
		for _, size in ipairs({ 0, 1, 2, 3, 26, 700, 4100 }) do
			local list = {}
			for i = 1, size do
				seed = (seed * 1103 + 12345) % 65536
				list[i] = { id = i, price = seed % 9 ~= 0 and seed % 500 or nil }
			end
			local function Value(item) return item.price end
			local want = S.SortByOrder(list, "price", Value)
			for _, stopAlways in ipairs({ true, false }) do
				local job, steps = S.NewJob(list, Value), 1
				while not job.Step(function() return stopAlways end) do
					steps = steps + 1
				end
				AssertEq(#job.out, size, size .. ": every item is in the list")
				for i = 1, size do
					if job.out[i] ~= want[i] then
						error(size .. ": item " .. i .. " is out of place", 0)
					end
				end
				if stopAlways and size > 100 then
					AssertTrue(steps > 10, size .. ": the work is split")
				end
			end
		end
	end)

	Test("ItemListSort.SortByOrder: Precio ascending puts the cheapest first, items without a price last in their order", function()
		-- The view reads a zero price as no price (ItemOrderValue), so the test does the same.
		local function Price(item)
			local p = PriceOf(item)
			if p and p > 0 then
				return p
			end
			return nil
		end
		AssertEq(Ids(S.SortByOrder(Items(), "price", Price)), "1,4,7,10,5,2,9,6", "ties by position, no-price items last")
	end)

	Test("ItemListSort.SortByOrder: % del mercado ascending puts the lowest percent first, no value last", function()
		local PCT = { [10] = 150, [4] = 100, [7] = 100, [9] = 50, [5] = 80, [1] = 100 }
		local function PctOfItem(item)
			return PCT[item.id]
		end
		AssertEq(Ids(S.SortByOrder(Items(), "mkt", PctOfItem)), "9,5,4,7,1,10,2,6", "ascending, ties keep their position")
	end)

	Test("ItemListSort.SortByOrder: an empty name is no value and goes last; an empty list gives an empty list", function()
		local list = Items()
		list[#list + 1] = { id = 11, key = "i:11", name = "" }
		AssertEq(Ids(S.SortByOrder(list, "name", FoldedName)), "2,1,10,4,7,5,6,9,11", "the empty name goes last")
		AssertEq(#S.SortByOrder({}, "name", FoldedName), 0, "an empty list")
		AssertEq(#S.SortByOrder(nil, "price", PriceOf), 0, "a missing list")
	end)

	Test("ItemListSort.NextOrder and ValidDir: choosing the same order toggles asc/desc; switching resets to asc", function()
		local k, d = S.NextOrder("", nil, "price")
		AssertEq(k, "price", "picked price")
		AssertEq(d, "asc", "starts ascending")
		k, d = S.NextOrder(k, d, "price")
		AssertEq(k, "price", "same order stays price")
		AssertEq(d, "desc", "second pick turns descending")
		k, d = S.NextOrder(k, d, "price")
		AssertEq(k, "price", "same order stays price")
		AssertEq(d, "asc", "third pick turns ascending again")
		k, d = S.NextOrder("price", "desc", "name")
		AssertEq(k, "name", "changed order")
		AssertEq(d, "asc", "changing order resets to ascending")
		k, d = S.NextOrder("price", "desc", "")
		AssertEq(k, "", "manual order")
		AssertEq(d, nil, "manual has no direction")
		AssertEq(S.ValidDir("price", nil), "asc", "saved order from earlier version reads as asc")
		AssertEq(S.ValidDir("price", "desc"), "desc", "saved desc stays desc")
		AssertEq(S.ValidDir("price", "bogus"), "asc", "unknown direction reads as asc")
		AssertEq(S.ValidDir("", "desc"), nil, "manual never has a direction")
	end)

	Test("ItemListSort.SortByOrder and NewJob: descending puts highest first, keeps ties stable and no-value items last", function()
		local function Price(item)
			local p = PriceOf(item)
			return (p and p > 0) and p or nil
		end
		local desc = S.SortByOrder(Items(), "price", Price, true)
		AssertEq(Ids(desc), "5,10,4,7,1,2,9,6", "price descending: 900, 500, 300 (4,7 stable), 100, then no-price last")
		local descName = S.SortByOrder(Items(), "name", FoldedName, true)
		AssertEq(Ids(descName), "9,6,7,5,4,10,2,1", "name descending keeps ties stable")
		local job = S.NewJob(Items(), Price, true)
		while not job.Step(function() return false end) do end
		AssertEq(Ids(job.out), Ids(desc), "NewJob descending matches SortByOrder descending")
	end)
end
