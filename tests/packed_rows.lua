-- Offline tests for the packed rows of Agio Sync (Core/PackedRow.lua) and for the packed last house readings
-- (Core/HouseLatest.lua): the decoder (empty and missing fields, decimals, text fields), Field, the bounded cache, the market
-- provider reading the same pricebook and houses file in table rows and in packed rows, and the round trip of a reading
-- and of an absence. Loaded by tests/run.lua after
-- tests/house_quote.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PackedRow = Agio.PackedRow
	local Bridge = Agio.MarketProvider
	local Pricebook = Agio.Pricebook
	local HouseLatest = Agio.HouseLatest

	local DAY = 86400
	local NOW = 20440 * DAY + 43200
	local COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }
	local ITEM = 990040      -- items of these tests: no fixture or other test uses them
	local KEY = "i:990040"
	local ITEM_B = 990041
	local KEY_B = "i:990041"
	local ITEM_C = 990042
	local ITEM_D = 990043

	-- Runs fn with the active region.ruleset stubbed ("us.normal"), restored after.
	local function WithScope(fn)
		local saved = Bridge.GetActiveRegionRuleset
		Bridge.GetActiveRegionRuleset = function() return "us.normal" end
		local ok, err = pcall(fn)
		Bridge.GetActiveRegionRuleset = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with a fresh core saved table (Agio.db), restored after.
	local function WithDb(fn)
		local saved = Agio.db
		Agio.db = {}
		local ok, err = pcall(fn)
		Agio.db = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the clock fixed at NOW, restored after.
	local function WithNow(fn)
		local saved = _G.time
		_G.time = function() return NOW end
		local ok, err = pcall(fn)
		_G.time = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn and returns the Agio.Log calls of one module and event as { level, data } (the real log still runs).
	local function CaptureLogs(mod, evt, fn)
		local real = Agio.Log
		local seen = {}
		Agio.Log = function(level, m, e, msg, data, ...)
			if m == mod and e == evt then
				seen[#seen + 1] = { level = level, data = data }
			end
			return real(level, m, e, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = real
		if not ok then
			error(err, 0)
		end
		return seen
	end

	local function CountKeys(t)
		local n = 0
		for _ in pairs(t) do
			n = n + 1
		end
		return n
	end

	local function Reset()
		Pricebook.ResetForTests()
		Bridge.ResetForTests()
		PackedRow.Clear()
		_G.TestPricebook.Clear(_G.TestAddonNs)
	end

	-- Decoder -----------------------------------------------------------------------------------------------------

	Test("Packed row: fields are read by position, an empty field is nil, and a decimal stays a number", function()
		local row = PackedRow.Decode("12345,13000,,0.5,490123", 5)
		AssertEq(row[1], 12345, "the first field")
		AssertEq(row[2], 13000, "the second field")
		AssertEq(row[3], nil, "an empty field is nil")
		AssertEq(row[4], 0.5, "a decimal is a number")
		AssertEq(row[5], 490123, "the last field")
	end)

	Test("Packed row: missing trailing fields are nil, and ncols limits the fields read", function()
		local short = PackedRow.Decode("12345,13000", 5)
		AssertEq(short[2], 13000, "the second field")
		AssertEq(short[3], nil, "a field the row does not have is nil")
		AssertEq(short[5], nil, "the last column is missing")
		local trailing = PackedRow.Decode("1,2,", 3)
		AssertEq(trailing[3], nil, "a trailing empty field is nil")
		local limited = PackedRow.Decode("1,2,3,4", 2)
		AssertEq(limited[2], 2, "the second field")
		AssertEq(limited[3], nil, "a field past ncols is not read")
		local all = PackedRow.Decode("1,2,3,4")
		AssertEq(all[4], 4, "without ncols every field is read")
	end)

	Test("Packed row: a text field stays a string, a table row is returned as it is, and any other value is nil", function()
		local row = PackedRow.Decode("12,abc,", 3)
		AssertEq(row[1], 12, "a number field")
		AssertEq(row[2], "abc", "a text field stays a string")
		AssertEq(row[3], nil, "an empty field is nil")
		local tbl = { 1, 2 }
		AssertEq(PackedRow.Decode(tbl, 2), tbl, "a table row is the same table")
		AssertEq(PackedRow.Decode(42, 2), nil, "a number is not a row")
	end)

	Test("Packed row: Field reads one position without a table, as the decoded row does", function()
		local packed = "12345,13000,,0.5,490123"
		AssertEq(PackedRow.Field(packed, 1), 12345, "the first field")
		AssertEq(PackedRow.Field(packed, 3), nil, "an empty field is nil")
		AssertEq(PackedRow.Field(packed, 4), 0.5, "a decimal")
		AssertEq(PackedRow.Field(packed, 5), 490123, "the last field")
		AssertEq(PackedRow.Field(packed, 6), nil, "a position past the last field is nil")
		AssertEq(PackedRow.Field(packed, 0), nil, "position 0 is nil")
		AssertEq(PackedRow.Field("7", 1), 7, "a single field row")
		AssertEq(PackedRow.Field("x,9", 2), 9, "a field after a text field")
		AssertEq(PackedRow.Field({ 5, nil, 7 }, 3), 7, "a table row reads its position")
	end)

	-- Cache ---------------------------------------------------------------------------------------------------------

	Test("Packed row cache: a packed row is decoded once and shared until Clear, and it stays bounded", function()
		PackedRow.Clear()
		local text = "11,22,33"
		local first = PackedRow.Cached(text, 3)
		AssertEq(first[2], 22, "the row is decoded")
		AssertTrue(PackedRow.Cached(text, 3) == first, "the second read is the same table")
		AssertTrue(PackedRow.Cached(text, 2) ~= first, "another column count is another entry")
		local tbl = { 1 }
		AssertTrue(PackedRow.Cached(tbl, 3) == tbl, "a table row is not cached")
		PackedRow.Clear()
		AssertTrue(PackedRow.Cached(text, 3) ~= first, "Clear forgets the decoded rows")
		for i = 1, 4500 do
			PackedRow.Cached(i .. ",1", 2)
		end
		local gen = PackedRow.DebugTable()[2]
		AssertTrue(gen ~= nil, "the generation of two columns exists")
		AssertTrue(CountKeys(gen.cur) <= 2000 and CountKeys(gen.old) <= 2000, "each generation holds at most 2000 rows")
		AssertTrue(CountKeys(gen.cur) + CountKeys(gen.old) > 2000, "the newest rows stay cached")
		PackedRow.Clear()
		AssertEq(PackedRow.DebugTable()[2], nil, "Clear drops every generation")
	end)

	-- Market provider: the same reads from table rows and from packed rows -----------------------------------------

	-- The active pricebook of the test, its rows as tables (an older Agio Sync) or as packed strings (a newer one).
	local function ActiveBook(packed)
		local data = {}
		if packed then
			data[ITEM] = "100,120,110,3.5,4,20440,118,490123"
			data[ITEM_B] = "300"
		else
			data[ITEM] = { 100, 120, 110, 3.5, 4, 20440, 118, 490123 }
			data[ITEM_B] = { 300 }
		end
		return {
			schema = "agio_vault.pricebook",
			schema_version = 2,
			as_of_date = "2026-12-10",
			no_value = 0,
			series = { region = "us", ruleset = "normal", faction = "horde", external_key = "blizzard:1:1" },
			items = { columns = COLUMNS, data = data, packed = packed or nil },
		}
	end

	-- The houses file of the test: the neutral house with one row, as a table or as a packed string.
	local function HousesBook(packed)
		local data = {}
		if packed then
			data[ITEM] = "1500,1600,,2,5,20440,1590,490100"
		else
			data[ITEM] = { 1500, 1600, nil, 2, 5, 20440, 1590, 490100 }
		end
		return {
			schema = "agio_vault.pricebook_houses",
			schema_version = 1,
			region = "us",
			ruleset = "normal",
			no_value = 0,
			houses = { neutral = { columns = COLUMNS, data = data, packed = packed or nil, as_of_date = "2026-12-10" } },
		}
	end

	-- The figures the code reads for one pricebook and houses file.
	local function ReadAll()
		local out = {}
		out.item = Bridge.GetItemPrices(KEY)
		out.itemB = Bridge.GetItemPrices(KEY_B)
		out.own = Bridge.GetHouseItemPrices("horde", KEY)
		out.ownB = Bridge.GetHouseItemPrices("horde", KEY_B)
		out.ownHour = Bridge.GetHouseAsOfHour("horde")
		out.ownIds = Bridge.GetHouseItemIds("horde")
		out.neutral = Bridge.GetHouseItemPrices("neutral", KEY)
		out.neutralHour = Bridge.GetHouseAsOfHour("neutral")
		out.neutralIds = Bridge.GetHouseItemIds("neutral")
		out.price = Agio.PriceEngine.GetPrice(KEY, Agio.HistoryStore.TodayKey())
		return out
	end

	-- The same fields with the same values in both tables (nil when either is nil).
	local SameFields
	SameFields = function(a, b, msg)
		if a == nil or b == nil then
			AssertEq(a, b, msg)
			return
		end
		for k, v in pairs(a) do
			if type(v) == "table" and type(b[k]) == "table" then
				SameFields(v, b[k], msg .. " (" .. tostring(k) .. ")")
			else
				AssertEq(b[k], v, msg .. " (" .. tostring(k) .. ")")
			end
		end
		for k, v in pairs(b) do
			if type(v) ~= "table" then
				AssertEq(a[k], v, msg .. " (" .. tostring(k) .. ")")
			end
		end
	end

	Test("Market provider: a pricebook and a houses file in table rows and in packed rows give the same reads", function()
		WithScope(function()
			Reset()
			Pricebook.Set("active", ActiveBook(false))
			Pricebook.Set("houses", HousesBook(false))
			local fromTables = ReadAll()
			Reset()
			Pricebook.Set("active", ActiveBook(true))
			Pricebook.Set("houses", HousesBook(true))
			local fromPacked = ReadAll()
			SameFields(fromTables.item, fromPacked.item, "the item figures")
			SameFields(fromTables.itemB, fromPacked.itemB, "the short item figures")
			SameFields(fromTables.own, fromPacked.own, "the own house figures")
			SameFields(fromTables.ownB, fromPacked.ownB, "the own house short figures")
			SameFields(fromTables.neutral, fromPacked.neutral, "the neutral house figures")
			SameFields(fromTables.price, fromPacked.price, "the price of the engine")
			AssertEq(fromTables.ownHour, fromPacked.ownHour, "the own newest hour")
			AssertEq(fromTables.neutralHour, fromPacked.neutralHour, "the neutral newest hour")
			AssertEq(#fromTables.ownIds, #fromPacked.ownIds, "the own item ids")
			AssertEq(#fromTables.neutralIds, #fromPacked.neutralIds, "the neutral item ids")

			AssertEq(fromPacked.item.lowest, 100, "a packed row reads its lowest")
			AssertEq(fromPacked.item.typical, 120, "and its typical")
			AssertEq(fromPacked.item.salesPerDay, 3.5, "and a decimal")
			AssertEq(fromPacked.itemB.lowest, 300, "a short packed row reads its first field")
			AssertEq(fromPacked.itemB.typical, nil, "and no other field")
			AssertEq(fromPacked.ownHour, 490123, "the own house has the newest hour of its packed rows")
			AssertEq(fromPacked.neutral.lowest, 1500, "the neutral house reads its packed row")
			AssertEq(fromPacked.neutral.longTerm, nil, "an empty packed field is nil")
			AssertEq(fromPacked.neutralHour, 490100, "the neutral newest hour")
			AssertEq(PackedRow.DebugTable()[8] ~= nil, true, "the packed rows are decoded into the cache")
			Reset()
		end)
	end)

	Test("Market provider: a published pricebook clears the decoded rows", function()
		WithScope(function()
			Reset()
			Pricebook.Set("active", ActiveBook(true))
			Bridge.GetItemPrices(KEY)
			AssertEq(PackedRow.DebugTable()[8] ~= nil, true, "the row is decoded")
			Pricebook.Set("active", ActiveBook(true))
			AssertEq(PackedRow.DebugTable()[8], nil, "the publish clears the decoded rows")
			Reset()
		end)
	end)

	-- Packed last house readings ----------------------------------------------------------------------------------------

	Test("Packed house readings: a reading and an absence are one string each, and read back through the same API", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithScope(function()
				WithNow(function()
					AssertEq(HouseLatest.RecordFor("neutral", KEY, 4800, NOW - 60), true, "a reading is stored")
					AssertEq(Agio.db.houseLatest["us.normal.neutral"][KEY], "4800:" .. (NOW - 60), "packed as copper:time")
					local copper, t = HouseLatest.Get("neutral", KEY)
					AssertEq(copper, 4800, "the copper is read back")
					AssertEq(t, NOW - 60, "and the time")

					AssertEq(HouseLatest.RecordAbsent("neutral", KEY_B, NOW - 30), true, "an absence is stored")
					AssertEq(Agio.db.houseLatest["us.normal.neutral"][KEY_B], "-:" .. (NOW - 30), "packed as -:time")
					AssertEq(HouseLatest.Get("neutral", KEY_B), nil, "an absence has no copper")
					AssertEq(HouseLatest.GetAbsentAt("neutral", KEY_B), NOW - 30, "and its time")
					AssertEq(HouseLatest.GetAbsentAt("neutral", KEY), nil, "a reading is not an absence")

					AssertEq(HouseLatest.RecordFor("neutral", KEY_B, 900, NOW - 10), true, "a reading replaces the absence")
					AssertEq(HouseLatest.GetAbsentAt("neutral", KEY_B), nil, "the absence is gone")
					AssertEq(HouseLatest.Get("neutral", KEY_B), 900, "the reading is read")
					AssertEq(HouseLatest.Get("neutral", ITEM), 4800, "the item id finds the same entry")
					AssertEq(HouseLatest.Get("horde", KEY), nil, "another house has no reading of it")
				end)
			end)
		end)
		HouseLatest.ResetForTests()
	end)

end
