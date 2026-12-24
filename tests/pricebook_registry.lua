-- Offline tests for the pricebook registry (Core/Pricebook.lua) and the market provider's reads through it: the registry
-- first and the namespace field as the fallback, the own house from the active pricebook, and the houses file loaded on
-- demand for another house. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Bridge = Agio.MarketProvider
	local Pricebook = Agio.Pricebook
	local ns = _G.TestAddonNs
	local ITEM = 990010        -- items of these tests: no fixture or other test uses them
	local KEY = "i:990010"
	local ITEM_OTHER = 990011
	local KEY_OTHER = "i:990011"

	-- Runs fn with the active region.ruleset stubbed ("us.normal"), restored after.
	local function WithScope(scope, fn)
		local saved = Bridge.GetActiveRegionRuleset
		Bridge.GetActiveRegionRuleset = function() return scope end
		local ok, err = pcall(fn)
		Bridge.GetActiveRegionRuleset = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the houses file of the namespace set (nil = no file), restored after.
	local function WithHouses(book, fn)
		local saved = ns.PricebookHouses
		ns.PricebookHouses = book
		local ok, err = pcall(fn)
		ns.PricebookHouses = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the client's addon loader of the addon adapter replaced by load, restored after.
	local function WithLoader(load, fn)
		local addons = Agio.AddonsAdapter
		local saved = addons.Load
		addons.Load = load
		local ok, err = pcall(fn)
		addons.Load = saved
		if not ok then
			error(err, 0)
		end
	end

	-- A pricebook table of one item, as Agio_Prices publishes it, for the given faction header.
	local function Book(faction, row)
		local holder = {}
		_G.TestPricebook.Set(holder, { [ITEM] = row, [ITEM_OTHER] = { lowest = 3000 } }, "2026-12-10")
		holder.PricebookData.series.faction = faction
		return holder.PricebookData
	end

	local function Reset()
		Pricebook.ResetForTests()
		Bridge.ResetForTests()
		_G.TestPricebook.Clear(ns)
	end

	Test("Pricebook registry: a table is published by its kind, a refused value keeps the old one, and PRICEBOOK_PUBLISHED names the kind", function()
		Reset()
		local seen = {}
		Agio.Events.On(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, function(payload)
			seen[#seen + 1] = payload.kind
		end)
		local book = Book("horde", { lowest = 1000 })
		AssertEq(Pricebook.Set("active", book), true, "a table is published")
		AssertEq(Pricebook.Get("active"), book, "Get returns the published table")
		AssertEq(Pricebook.Set("active", nil), false, "a value that is not a table is not published")
		AssertEq(Pricebook.Get("active"), book, "a refused value keeps the table published before")
		AssertEq(Pricebook.Set("bogus", {}), false, "an unknown kind is refused")
		AssertEq(Pricebook.Get("bogus"), nil, "an unknown kind has no table")
		AssertEq(#seen, 1, "only the accepted publish fires the event")
		AssertEq(seen[1], "active", "the event names the kind")
		Reset()
	end)

	Test("Market provider: the registry's table is read before the namespace field, which stays the fallback", function()
		Reset()
		_G.TestPricebook.Set(ns, { [ITEM] = { lowest = 1000 } }, "2026-12-10")
		AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "without the registry the namespace field is read")
		Pricebook.Set("active", Book("horde", { lowest = 2000 }))
		AssertEq(Bridge.GetItemPrices(KEY).lowest, 2000, "the registry's table wins over the namespace field")
		Pricebook.ResetForTests()
		AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "an empty registry reads the namespace field again")
		Reset()
	end)

	Test("Own house: the active pricebook row answers the own house, the active row wins over the houses file, and no load", function()
		Reset()
		Pricebook.Set("active", Book("horde", { lowest = 1000, typical = 1100, asOfHour = 472000 }))
		local loads = 0
		WithScope("us.normal", function()
			WithHouses({
				region = "us", ruleset = "normal", no_value = 0,
				houses = {
					horde = { columns = { "lowest" }, data = { [ITEM] = { 1500 }, [ITEM_OTHER] = { 1700 } } },
				},
			}, function()
				WithLoader(function()
					loads = loads + 1
					return false
				end, function()
					local own = Bridge.GetHouseItemPrices("horde", KEY)
					AssertEq(own and own.lowest, 1000, "the own house reads the active row, not the houses file")
					AssertEq(own and own.typical, 1100, "typical of the active row")
					AssertEq(own and own.asOfHour, 472000, "asOfHour of the active row")
					local fallback = Bridge.GetHouseItemPrices("horde", KEY_OTHER)
					AssertEq(fallback and fallback.lowest, 3000, "an item the active pricebook holds takes its active row")
					AssertEq(Bridge.GetHouseAsOfDay("horde") ~= nil, true, "the own house has the day of the pricebook")
					AssertEq(Bridge.GetHouseAsOfHour("horde"), 472000, "the own house has the newest hour of its rows")
					AssertEq(#Bridge.GetHouseItemIds("horde") >= 2, true, "the own house lists the item rows of the pricebook")
					AssertEq(loads, 0, "the own house never loads the houses addon")
				end)
			end)
		end)
		Reset()
	end)

	Test("Own house: an item the active pricebook lacks reads the houses file of the own house when it is loaded", function()
		Reset()
		Pricebook.Set("active", Book("horde", { lowest = 1000 }))
		WithScope("us.normal", function()
			WithHouses({
				region = "us", ruleset = "normal", no_value = 0,
				houses = { horde = { columns = { "lowest" }, data = { [990012] = { 1500 } } } },
			}, function()
				local got = Bridge.GetHouseItemPrices("horde", "i:990012")
				AssertEq(got and got.lowest, 1500, "an older Agio Sync block in the houses file still answers the own house")
			end)
		end)
		Reset()
	end)

	Test("Houses on demand: another house loads Agio_Houses once, and reads the file the addon publishes", function()
		Reset()
		local loads = {}
		WithScope("us.normal", function()
			WithLoader(function(name)
				loads[#loads + 1] = name
				Pricebook.Set("houses", {
					region = "us", ruleset = "normal", no_value = 0,
					houses = { alliance = { columns = { "lowest" }, data = { [ITEM] = { 1500 } } } },
				})
				return true
			end, function()
				local got = Bridge.GetHouseItemPrices("alliance", KEY)
				AssertEq(got and got.lowest, 1500, "the other house reads the file the addon published")
				Bridge.GetHouseItemPrices("alliance", KEY)
				AssertEq(#loads, 1, "the houses addon is loaded once")
				AssertEq(loads[1], "Agio_Houses", "the houses addon is Agio_Houses")
			end)
		end)
		Reset()
	end)

	Test("Houses on demand: a failed load is not retried within the retry window", function()
		Reset()
		local attempts = 0
		WithScope("us.normal", function()
			WithLoader(function()
				attempts = attempts + 1
				return false
			end, function()
				AssertEq(Bridge.GetHouseItemPrices("neutral", KEY), nil, "no houses file, no price")
				AssertEq(Bridge.GetHouseItemPrices("neutral", KEY), nil, "still no price on the second read")
				AssertEq(attempts, 1, "the failed load is attempted once within the retry window")
			end)
		end)
		Reset()
	end)

	Test("Own house: a pricebook without a header has no own house, so another house's rules apply", function()
		Reset()
		Pricebook.Set("active", Book("horde", { lowest = 1000 }))
		Pricebook.Get("active").series = nil
		AssertEq(Bridge.GetHouseItemPrices("horde", KEY), nil, "without the faction of the header there is no own house")
		Reset()
	end)
end
