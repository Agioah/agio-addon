-- Offline tests for the house quotes of the price engine: the item ids and the as_of_date of the Agio Sync houses file
-- (Adapters/MarketProviderAdapter.lua: Bridge.GetHouseItemIds, Bridge.GetHouseAsOfDay, Bridge.GetHouseItemPrices), the
-- availability of the houses (PriceEngine.GetHousesAvailability), the item keys of a house (PriceEngine.GetHouseItemKeys)
-- and the quote of an item in a house (PriceEngine.GetHouseQuote). The clock is fixed by the test (WithNow), so every age
-- is exact. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PE = Agio.PriceEngine
	local Bridge = Agio.MarketProvider
	local AH = Agio.AH

	local ITEM = 990011       -- items of these tests: no fixture or other test uses them
	local KEY = "i:990011"
	local OTHER = 990012
	local KEY_OTHER = "i:990012"
	local SERIES = "us.normal.horde" -- the active series of the offline tests (tests/run.lua)
	local COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent" }
	local TODAY = 20440       -- the fixed UTC day key of these tests
	local NOW = TODAY * 86400 + 43200

	-- "YYYY-MM-DD" of a day key (the as_of_date of a house).
	local function IsoOfDay(day)
		return os.date("!%Y-%m-%d", day * 86400)
	end

	-- A houses-file house with one item (ITEM) and the given row; asOfDay is the day key of the house, nil for no date.
	local function House(row, asOfDay)
		return {
			as_of_date = asOfDay and IsoOfDay(asOfDay) or nil,
			external_key = "test",
			label = "test",
			columns = COLUMNS,
			data = { [ITEM] = row },
		}
	end

	-- A row of ITEM with the lowest, typical and asOfDay columns; the other columns are 0 (no value).
	local function Row(lowest, typical, rowDay)
		return { lowest, typical, 0, 0, 0, rowDay or 0, 0 }
	end

	local function Book(houses, region, ruleset)
		return {
			schema = "agio_vault.pricebook_houses",
			schema_version = 1,
			region = region or "us",
			ruleset = ruleset or "normal",
			houses = houses,
		}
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

	-- Runs fn with the active region.ruleset stubbed ("us.normal"; nil = unresolved), restored after.
	local function WithScope(scope, fn)
		local saved = Bridge.GetActiveRegionRuleset
		Bridge.GetActiveRegionRuleset = function() return scope end
		local ok, err = pcall(fn)
		Bridge.GetActiveRegionRuleset = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the pricebook houses file set (nil = no file), restored after.
	local function WithHouses(book, fn)
		local ns = _G.TestAddonNs
		local saved = ns.PricebookHouses
		ns.PricebookHouses = book
		local ok, err = pcall(fn)
		ns.PricebookHouses = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the Agio Sync status set (nil = no status file), restored after.
	local function WithStatus(status, fn)
		local ns = _G.TestAddonNs
		local saved = ns.PricebookClientStatus
		ns.PricebookClientStatus = status
		local ok, err = pcall(fn)
		ns.PricebookClientStatus = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the player's faction (the character registry), restored after.
	local function WithFaction(faction, fn)
		local characters = Agio.Characters
		local saved = characters.GetCurrent
		characters.GetCurrent = function() return { faction = faction } end
		local ok, err = pcall(fn)
		characters.GetCurrent = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the clock fixed at NOW (the client time, read by the core for ages and the day key), restored after.
	local function WithNow(fn)
		local saved = _G.time
		_G.time = function() return NOW end
		local ok, err = pcall(fn)
		_G.time = saved
		if not ok then
			error(err, 0)
		end
	end

	-- A deterministic text of a saved table (sorted keys), for the "nothing is written" checks.
	local function Dump(v)
		if type(v) ~= "table" then
			return tostring(v)
		end
		local keys = {}
		for k in pairs(v) do
			keys[#keys + 1] = k
		end
		table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		local parts = {}
		for i = 1, #keys do
			parts[i] = tostring(keys[i]) .. "=" .. Dump(v[keys[i]])
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end

	-- Houses file ids and dates -------------------------------------------------------------------------------------

	Test("Houses file ids: sorted, deduplicated, numeric-string keys; other keys are ignored", function()
		local row = Row(6000, 7000, TODAY - 1)
		local data = { [30] = row, ["10"] = row, [20] = row, ["20"] = row, ["abc"] = row, [0] = row, [-5] = row, [1.5] = row }
		WithScope("us.normal", function()
			WithHouses(Book({ neutral = { as_of_date = IsoOfDay(TODAY - 1), columns = COLUMNS, data = data } }), function()
				local ids = Bridge.GetHouseItemIds("neutral")
				AssertEq(#ids, 3, "three ids: 10, 20 and 30")
				AssertEq(ids[1], 10, "ascending: the numeric-string key 10")
				AssertEq(ids[2], 20, "the number 20 and the string 20 are one id")
				AssertEq(ids[3], 30, "ascending: 30")
			end)
		end)
	end)

	Test("Houses file ids: empty without a file, an unknown house, another region or ruleset, a scope or data", function()
		local row = Row(6000, 7000, TODAY - 1)
		WithScope("us.normal", function()
			WithHouses(nil, function()
				AssertEq(#Bridge.GetHouseItemIds("neutral"), 0, "no file: no ids")
			end)
			WithHouses(Book({ horde = House(row, TODAY - 1) }), function()
				AssertEq(#Bridge.GetHouseItemIds("goblin"), 0, "an unknown house: no ids")
				AssertEq(#Bridge.GetHouseItemIds("neutral"), 0, "the file has no neutral house: no ids")
				AssertEq(#Bridge.GetHouseItemIds("horde"), 1, "the horde house has its one item")
			end)
			WithHouses(Book({ horde = House(row, TODAY - 1) }, "eu"), function()
				AssertEq(#Bridge.GetHouseItemIds("horde"), 0, "a file of another region is not read")
			end)
			WithHouses(Book({ horde = House(row, TODAY - 1) }, "us", "hardcore"), function()
				AssertEq(#Bridge.GetHouseItemIds("horde"), 0, "a file of another ruleset is not read")
			end)
			WithHouses(Book({ horde = { as_of_date = IsoOfDay(TODAY - 1), columns = COLUMNS, data = {} } }), function()
				AssertEq(#Bridge.GetHouseItemIds("horde"), 0, "a house without data: no ids")
			end)
		end)
		WithScope(nil, function()
			WithHouses(Book({ horde = House(row, TODAY - 1) }), function()
				AssertEq(#Bridge.GetHouseItemIds("horde"), 0, "an unresolved scope reads no file")
			end)
		end)
	end)

	Test("Houses file ids: the same table is returned again (cached per house data)", function()
		WithScope("us.normal", function()
			WithHouses(Book({ neutral = House(Row(6000, 7000, TODAY - 1), TODAY - 1) }), function()
				local first = Bridge.GetHouseItemIds("neutral")
				local second = Bridge.GetHouseItemIds("neutral")
				AssertTrue(first == second, "the second call returns the cached table")
				AssertEq(second[1], ITEM, "and it holds the item")
			end)
		end)
	end)

	Test("Houses file prices: the rows read the same after the column index is cached, per house", function()
		WithScope("us.normal", function()
			local book = Book({
				neutral = House({ 6000, 7000, 6500, 3.5, 12, TODAY - 2, 6900 }, TODAY - 1),
				horde = { as_of_date = IsoOfDay(TODAY - 1), columns = { "typical", "lowest" }, data = { [ITEM] = { 7100, 6100 } } },
			})
			WithHouses(book, function()
				for pass = 1, 2 do
					local neutral = Bridge.GetHouseItemPrices("neutral", KEY)
					AssertEq(neutral.lowest, 6000, "pass " .. pass .. ": lowest")
					AssertEq(neutral.typical, 7000, "pass " .. pass .. ": typical")
					AssertEq(neutral.longTerm, 6500, "pass " .. pass .. ": longTerm")
					AssertEq(neutral.salesPerDay, 3.5, "pass " .. pass .. ": salesPerDay")
					AssertEq(neutral.listings, 12, "pass " .. pass .. ": listings")
					AssertEq(neutral.recent, 6900, "pass " .. pass .. ": recent")
					AssertEq(neutral.asOfDay, TODAY - 2, "pass " .. pass .. ": the row's own day")
					local horde = Bridge.GetHouseItemPrices("horde", KEY)
					AssertEq(horde.lowest, 6100, "pass " .. pass .. ": the other house keeps its own column order")
					AssertEq(horde.typical, 7100, "pass " .. pass .. ": and its typical price")
					AssertEq(horde.asOfDay, TODAY - 1, "pass " .. pass .. ": its day is the day of its as_of_date")
				end
			end)
		end)
	end)

	Test("Houses file: the as_of_date of a house is its day key; nil without a date, a house or a file", function()
		WithScope("us.normal", function()
			WithHouses(Book({
				neutral = House(Row(6000, 7000, 0), TODAY - 1),
				horde = { columns = COLUMNS, data = { [ITEM] = Row(6000, 7000, 0) } },
			}), function()
				AssertEq(Bridge.GetHouseAsOfDay("neutral"), TODAY - 1, "the day of the house's as_of_date")
				AssertEq(Bridge.GetHouseAsOfDay("horde"), nil, "a house without as_of_date has no day")
				AssertEq(Bridge.GetHouseAsOfDay("alliance"), nil, "an unknown house has no day")
			end)
			WithHouses(nil, function()
				AssertEq(Bridge.GetHouseAsOfDay("neutral"), nil, "no file: no day")
			end)
		end)
		WithScope("us.normal", function()
			WithHouses(Book({ neutral = House(Row(6000, 7000, 0), TODAY - 1) }, "eu"), function()
				AssertEq(Bridge.GetHouseAsOfDay("neutral"), nil, "a file of another region gives no day")
			end)
		end)
	end)

	-- Availability ---------------------------------------------------------------------------------------------------

	Test("Availability: no status file is not connected, the houses still tell what the file holds", function()
		WithScope("us.normal", function()
			WithNow(function()
				WithHouses(Book({ horde = House(Row(6000, 7000, 0), TODAY - 1), neutral = House(Row(6100, 7100, 0), TODAY - 1) }), function()
					local av = PE.GetHousesAvailability()
					AssertEq(av.connected, false, "no status file: not connected")
					AssertEq(av.houses.horde, true, "the horde house is in the file")
					AssertEq(av.houses.neutral, true, "the neutral house is in the file")
					AssertEq(av.houses.alliance, false, "the alliance house is not in the file")
					AssertEq(av.fileDay, TODAY - 1, "the file day")
					AssertEq(av.fileAgeDays, 1, "the file is one day old")
					AssertEq(av.stale, false, "one day old is not stale")
				end)
			end)
		end)
	end)

	Test("Availability: a fresh sync with a file is connected; an error state, an old sync or no house is not", function()
		WithScope("us.normal", function()
			WithNow(function()
				local file = Book({ neutral = House(Row(6000, 7000, 0), TODAY - 1) })
				WithHouses(file, function()
					WithStatus({ state = "running", last_sync_unix = NOW - 60 }, function()
						AssertEq(PE.GetHousesAvailability().connected, true, "a running sync and a file: connected")
					end)
					WithStatus({ state = "error", last_sync_unix = NOW - 60 }, function()
						AssertEq(PE.GetHousesAvailability().connected, false, "an error state: not connected")
					end)
					WithStatus({ state = "running", last_sync_unix = NOW - 3.9 * 86400 }, function()
						AssertEq(PE.GetHousesAvailability().connected, true, "a sync 3.9 days old (within 4 days): connected")
					end)
					WithStatus({ state = "running", last_sync_unix = NOW - 5 * 86400 }, function()
						AssertEq(PE.GetHousesAvailability().connected, false, "a sync older than 4 days: not connected")
					end)
				end)
				WithHouses(nil, function()
					WithStatus({ state = "running", last_sync_unix = NOW - 60 }, function()
						local av = PE.GetHousesAvailability()
						AssertEq(av.connected, false, "a sync without any house in the file: not connected")
						AssertEq(av.fileDay, nil, "and no file day")
						AssertEq(av.fileAgeDays, nil, "no file age")
						AssertEq(av.stale, false, "nothing is stale without a file")
					end)
				end)
			end)
		end)
	end)

	Test("Availability: the file day is the newest house; two days old is stale", function()
		WithScope("us.normal", function()
			WithNow(function()
				WithHouses(Book({ horde = House(Row(6000, 7000, 0), TODAY - 2), neutral = House(Row(6100, 7100, 0), TODAY - 1) }), function()
					local av = PE.GetHousesAvailability()
					AssertEq(av.fileDay, TODAY - 1, "the newer house sets the file day")
					AssertEq(av.fileAgeDays, 1, "one day old")
					AssertEq(av.stale, false, "not stale at one day")
				end)
				WithHouses(Book({ horde = House(Row(6000, 7000, 0), TODAY - 2) }), function()
					local av = PE.GetHousesAvailability()
					AssertEq(av.fileDay, TODAY - 2, "the only house sets the file day")
					AssertEq(av.fileAgeDays, 2, "two days old")
					AssertEq(av.stale, true, "stale at two days")
				end)
			end)
		end)
	end)

	-- Item keys ------------------------------------------------------------------------------------------------------

	Test("Item keys: the 'i:<id>' keys of a house, ascending, cached; none for an unknown house", function()
		WithScope("us.normal", function()
			WithHouses(Book({ neutral = { as_of_date = IsoOfDay(TODAY - 1), columns = COLUMNS, data = {
				[OTHER] = Row(6000, 7000, 0), [ITEM] = Row(6100, 7100, 0),
			} } }), function()
				local keys = PE.GetHouseItemKeys("neutral")
				AssertEq(#keys, 2, "two items")
				AssertEq(keys[1], KEY, "the lower id first")
				AssertEq(keys[2], KEY_OTHER, "then the higher id")
				AssertTrue(PE.GetHouseItemKeys("neutral") == keys, "the second call returns the cached list")
				AssertEq(#PE.GetHouseItemKeys("goblin"), 0, "an unknown house: no keys")
			end)
			WithHouses(nil, function()
				AssertEq(#PE.GetHouseItemKeys("neutral"), 0, "no file: no keys")
			end)
		end)
	end)

	-- The quote of a neutral (other) house ---------------------------------------------------------------------------

	-- The neutral house of the quote tests: the player's faction is Horde; the file row is 6000 / 7000 and dated by its
	-- own column rowDay, the house's as_of_date is TODAY - 1; the last reading is written as given.
	local function WithNeutral(rowDay, scan, fn)
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						Agio.db.houseLatest = scan and { ["us.normal.neutral"] = { [KEY] = scan } } or nil
						WithHouses(Book({ neutral = House(Row(6000, 7000, rowDay), TODAY - 1) }), fn)
					end)
				end)
			end)
		end)
	end

	Test("Quote (neutral): a scan newer than the file row is the lowest, with its exact age; one hour old is active", function()
		WithNeutral(TODAY - 2, "5000:" .. (NOW - 3600), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.house, "neutral", "the house")
			AssertEq(q.lowest, 5000, "the scan is the lowest")
			AssertEq(q.lowestSource, "scan", "source scan")
			AssertEq(q.lowestAgeSec, 3600, "the exact age in seconds")
			AssertEq(q.lowestAgeDays, 0, "an hour old is today")
			AssertEq(q.lowestStale, false, "an hour old is not stale")
			AssertEq(q.activeListings, true, "a scan under 12 hours makes the house active")
			AssertEq(q.asOfDay, TODAY - 2, "the row's day")
			AssertEq(q.fileDay, TODAY - 1, "the file's day")
		end)
	end)

	Test("Quote (neutral): a file row newer than the scan is the lowest, dated by its day", function()
		WithNeutral(TODAY - 1, "5000:" .. (NOW - 3 * 86400), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 6000, "the file's lowest")
			AssertEq(q.lowestSource, "provider", "source provider")
			AssertEq(q.lowestAgeSec, nil, "no seconds from a file day")
			AssertEq(q.lowestAgeDays, 1, "dated by its day, one day old")
			AssertEq(q.lowestStale, true, "one day old is stale")
			AssertEq(q.activeListings, true, "a file row of the file's own day makes the house active")
		end)
	end)

	Test("Quote (neutral): a scan 13 hours old is stale and does not make the house active by itself", function()
		WithNeutral(TODAY - 2, "5000:" .. (NOW - 13 * 3600), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 5000, "the scan is still the lowest")
			AssertEq(q.lowestSource, "scan", "source scan")
			AssertEq(q.lowestAgeSec, 13 * 3600, "exact age")
			AssertEq(q.lowestStale, true, "13 hours is stale")
			AssertEq(q.activeListings, false, "not active: the scan is over 12 hours and the row is an older day")
		end)
	end)

	Test("Quote: the 12 h boundary", function()
		-- The file row is older than the file's day, so the scan alone decides whether the house is active.
		WithNeutral(TODAY - 2, "5000:" .. (NOW - 43200), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 5000, "the scan is the lowest")
			AssertEq(q.lowestAgeSec, 43200, "exactly 12 hours old")
			AssertEq(q.lowestStale, true, "12 hours is stale")
			AssertEq(q.activeListings, false, "not active: the scan is not under 12 hours and the row is an older day")
		end)
		WithNeutral(TODAY - 2, "5000:" .. (NOW - 43199), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 5000, "the scan is the lowest")
			AssertEq(q.lowestAgeSec, 43199, "one second less than 12 hours")
			AssertEq(q.lowestStale, false, "43199 seconds is not stale")
			AssertEq(q.activeListings, true, "43199 seconds is under 12 hours: active")
		end)
	end)

	Test("Quote (neutral): an older row and no scan are not active and the lowest is stale", function()
		WithNeutral(TODAY - 2, nil, function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 6000, "the file's lowest")
			AssertEq(q.lowestSource, "provider", "source provider")
			AssertEq(q.lowestAgeDays, 2, "two days old, from the row's day")
			AssertEq(q.lowestStale, true, "stale")
			AssertEq(q.activeListings, false, "not active")
		end)
	end)

	Test("Quote (neutral): with no lowest in the file row, the player's reading is the lowest", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						-- The scan is older than the row's day (TODAY - 1), and the row has no lowest to compete with it.
						Agio.db.houseLatest = { ["us.normal.neutral"] = { [KEY] = "5000:" .. (NOW - 2 * 86400) } }
						WithHouses(Book({ neutral = House(Row(0, 7000, TODAY - 1), TODAY - 1) }), function()
							local q = PE.GetHouseQuote(KEY, "neutral")
							AssertEq(q.lowest, 5000, "the scan is the lowest")
							AssertEq(q.lowestSource, "scan", "source scan")
							AssertEq(q.lowestAgeSec, 2 * 86400, "the exact age of the scan")
							AssertEq(q.typical, 7000, "the typical price of the file still stands")
						end)
					end)
				end)
			end)
		end)
	end)

	Test("Quote (neutral): typical, salesPerDay and listings come from the file; nothing is invented", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithNow(function()
					WithHouses(Book({ neutral = House({ 6000, 7000, 6500, 3.5, 12, TODAY - 1, 6900 }, TODAY - 1) }), function()
						local q = PE.GetHouseQuote(KEY, "neutral")
						AssertEq(q.typical, 7000, "typical")
						AssertEq(q.salesPerDay, 3.5, "salesPerDay")
						AssertEq(q.listings, 12, "listings")
						AssertEq(q.lowest, 6000, "lowest")
					end)
					WithHouses(Book({ neutral = House({ 0, 7000, 0, 0, 0, 0, 0 }, TODAY - 1) }), function()
						local q = PE.GetHouseQuote(KEY, "neutral")
						AssertEq(q.lowest, nil, "no lowest in the file: none is invented")
						AssertEq(q.lowestSource, nil, "and no source")
						AssertEq(q.lowestStale, false, "nothing is stale without a lowest")
						AssertEq(q.typical, 7000, "the typical price still stands")
						AssertEq(q.salesPerDay, nil, "no salesPerDay")
						AssertEq(q.listings, nil, "no listings")
					end)
				end)
			end)
		end)
	end)

	Test("Quote: nil for an unknown house, a key that names no item, an item with no price in any source", function()
		WithNeutral(TODAY - 1, "5000:" .. (NOW - 3600), function()
			AssertEq(PE.GetHouseQuote(KEY, "goblin"), nil, "an unknown house")
			AssertEq(PE.GetHouseQuote(KEY, nil), nil, "no house")
			AssertEq(PE.GetHouseQuote("name:Foo", "neutral"), nil, "a name is not an item")
			AssertEq(PE.GetHouseQuote("i:1", "neutral"), nil, "an item the file and the scans do not have")
		end)
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						WithHouses(nil, function()
							AssertEq(PE.GetHouseQuote(KEY, "neutral"), nil, "no file and no scan: nothing")
						end)
					end)
				end)
			end)
		end)
	end)

	Test("Quote: nothing is written", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						-- Both stores exist before the reads, so a read that creates or changes an entry shows up.
						Agio.PriceLatest.Publish(SERIES, KEY, TODAY - 1, { lowest = 4000 })
						Agio.db.houseLatest = { ["us.normal.neutral"] = { [KEY] = "5000:" .. (NOW - 3600) } }
						WithHouses(Book({
							neutral = House(Row(6000, 7000, TODAY - 2), TODAY - 1),
							horde = House(Row(3900, 4400, TODAY - 1), TODAY - 1),
						}), function()
							local houseBefore = Dump(Agio.db.houseLatest)
							local latestBefore = Dump(Agio.db.latestPrices)
							local neutral = PE.GetHouseQuote(KEY, "neutral")
							AssertTrue(neutral ~= nil and neutral.lowest == 5000, "the neutral quote is read from the scan")
							AssertEq(Dump(Agio.db.houseLatest), houseBefore, "neutral: the house readings are unchanged")
							AssertEq(Dump(Agio.db.latestPrices), latestBefore, "neutral: the latest prices are unchanged")

							houseBefore = Dump(Agio.db.houseLatest)
							latestBefore = Dump(Agio.db.latestPrices)
							local own = PE.GetHouseQuote(KEY, "horde")
							AssertTrue(own ~= nil and own.lowest == 4000, "the own quote is read from the latest record")
							AssertEq(Dump(Agio.db.houseLatest), houseBefore, "own house: the house readings are unchanged")
							AssertEq(Dump(Agio.db.latestPrices), latestBefore, "own house: the latest prices are unchanged")
						end)
					end)
				end)
			end)
		end)
	end)

	-- The quote of the own house ---------------------------------------------------------------------------------------

	Test("Quote (own house): the player's reading of the own house is a scan, with its exact age, and beats the daily record", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						Agio.PriceLatest.Publish(SERIES, KEY, TODAY - 1, { lowest = 4000 })
						Agio.db.houseLatest = { ["us.normal.horde"] = { [KEY] = "4200:" .. (NOW - 3600) } }
						WithHouses(nil, function()
							local q = PE.GetHouseQuote(KEY, "horde")
							AssertEq(q.lowest, 4200, "the reading of the house is the lowest")
							AssertEq(q.lowestSource, "scan", "source scan")
							AssertEq(q.lowestAgeSec, 3600, "exact age of the reading")
							AssertEq(q.lowestStale, false, "an hour old is not stale")
							AssertEq(q.activeListings, true, "a reading under 12 hours makes the own house active")
						end)
					end)
				end)
			end)
		end)
	end)

	Test("Quote (own house): the latest record of today is the lowest, from history, and makes the house active", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						Agio.PriceLatest.Publish(SERIES, KEY, TODAY, { lowest = 4000, typical = 4500 })
						WithHouses(Book({ horde = House(Row(3900, 4400, TODAY - 1), TODAY - 1) }), function()
							local q = PE.GetHouseQuote(KEY, "horde")
							AssertEq(q.lowest, 4000, "the record of today is newer than the file row")
							AssertEq(q.lowestSource, "history", "source history")
							AssertEq(q.lowestAgeDays, 0, "today")
							AssertEq(q.lowestAgeSec, nil, "a whole-day age has no seconds")
							AssertEq(q.lowestStale, false, "today is not stale")
							AssertEq(q.activeListings, true, "a record of today makes the house active")
							AssertEq(q.typical, 4400, "the typical price of the file")
						end)
					end)
				end)
			end)
		end)
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						Agio.PriceLatest.Publish(SERIES, KEY, TODAY - 1, { lowest = 4000 })
						WithHouses(nil, function()
							local q = PE.GetHouseQuote(KEY, "horde")
							AssertEq(q.lowest, 4000, "the record of yesterday is the lowest with no file")
							AssertEq(q.lowestAgeDays, 1, "a day old")
							AssertEq(q.lowestStale, true, "a day old is stale")
							AssertEq(q.activeListings, false, "a record of yesterday does not make it active")
							AssertEq(q.typical, nil, "no typical price")
						end)
					end)
				end)
			end)
		end)
	end)
	-- Hour precision (asOfHour) and the sync state -----------------------------------------------------------------------

	local COLUMNS_HOUR = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }
	local NOW_HOUR = math.floor(NOW / 3600) -- NOW is a whole hour

	-- A houses-file house with the row of ITEM: lowest, typical 7000, the day rowDay and the UTC hour rowHour (0 = no hour);
	-- as_of_date is asOfDate (a day key).
	local function HourHouse(lowest, rowDay, rowHour, asOfDate)
		return {
			as_of_date = IsoOfDay(asOfDate),
			external_key = "test",
			label = "test",
			columns = COLUMNS_HOUR,
			data = { [ITEM] = { lowest, 7000, 0, 0, 0, rowDay, 0, rowHour } },
		}
	end

	-- Runs fn with the neutral house of the file holding a HourHouse row (lowest 6000, rowDay, rowHour), the player's faction
	-- Horde, the clock at NOW, and the player's reading of the neutral house as given (nil = none).
	local function WithNeutralHour(rowDay, rowHour, scan, fn)
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						Agio.db.houseLatest = scan and { ["us.normal.neutral"] = { [KEY] = scan } } or nil
						WithHouses(Book({ neutral = HourHouse(6000, rowDay, rowHour, TODAY - 1) }), fn)
					end)
				end)
			end)
		end)
	end

	Test("Houses file hours: asOfHour is read per row; the newest row of a house; nil without the column", function()
		WithScope("us.normal", function()
			WithHouses(Book({
				neutral = { as_of_date = IsoOfDay(TODAY - 1), columns = COLUMNS_HOUR, data = {
					[ITEM] = { 6000, 7000, 0, 0, 0, TODAY - 1, 0, NOW_HOUR - 5 },
					[OTHER] = { 6100, 7100, 0, 0, 0, TODAY - 1, 0, NOW_HOUR - 2 },
				} },
				horde = House(Row(6000, 7000, TODAY - 1), TODAY - 1),
			}), function()
				AssertEq(Bridge.GetHouseItemPrices("neutral", KEY).asOfHour, NOW_HOUR - 5, "the row's hour")
				AssertEq(Bridge.GetHouseItemPrices("neutral", KEY_OTHER).asOfHour, NOW_HOUR - 2, "the other row's hour")
				AssertEq(Bridge.GetHouseAsOfHour("neutral"), NOW_HOUR - 2, "the newest row of the house")
				AssertEq(Bridge.GetHouseItemPrices("horde", KEY).asOfHour, nil, "a file without the column: no hour")
				AssertEq(Bridge.GetHouseAsOfHour("horde"), nil, "a house without the column: no hour")
				AssertEq(Bridge.GetHouseAsOfHour("alliance"), nil, "an unknown house: no hour")
			end)
		end)
		WithScope("us.normal", function()
			WithHouses(Book({ neutral = HourHouse(6000, TODAY - 1, NOW_HOUR - 1, TODAY - 1) }, "eu"), function()
				AssertEq(Bridge.GetHouseAsOfHour("neutral"), nil, "a file of another region gives no hour")
			end)
		end)
	end)

	Test("Sync status (Agio.Sync.State): running, the state text and the last sync; nothing without a status file", function()
		WithStatus({ state = "running", last_sync_unix = NOW - 60 }, function()
			local s = Agio.Sync.State()
			AssertEq(s.running, true, "a running sync is running")
			AssertEq(s.state, "running", "the state text")
			AssertEq(s.lastSyncAt, NOW - 60, "the last sync time")
		end)
		WithStatus({ state = "error", last_sync_unix = NOW - 60 }, function()
			local s = Agio.Sync.State()
			AssertEq(s.running, false, "an error state is not running")
			AssertEq(s.state, "error", "the state text is kept")
		end)
		WithStatus({ state = "stopped" }, function()
			local s = Agio.Sync.State()
			AssertEq(s.running, false, "a stopped client is not running")
			AssertEq(s.lastSyncAt, nil, "no last sync in the file: none")
		end)
		WithStatus(nil, function()
			local s = Agio.Sync.State()
			AssertEq(s.running, false, "no status file: not running")
			AssertEq(s.state, nil, "no state")
			AssertEq(s.lastSyncAt, nil, "no last sync")
		end)
	end)

	-- The quote with hour precision ------------------------------------------------------------------------------------

	Test("Quote (hour): a file row newer than the reading is the lowest, exact at its asOfHour", function()
		WithNeutralHour(TODAY - 1, NOW_HOUR - 1, "5000:" .. (NOW - 5 * 3600), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 6000, "the file's lowest")
			AssertEq(q.lowestSource, "provider", "source provider")
			AssertEq(q.lowestAt, NOW - 3600, "the file's hour is the time of the value")
			AssertEq(q.lowestAgeSec, 3600, "the exact age in seconds")
			AssertEq(q.lowestAgeDays, 0, "an hour old is today")
			AssertEq(q.lowestStale, false, "an hour old is not stale")
			AssertEq(q.activeListings, true, "a file hour under 12 hours makes the house active")
		end)
	end)

	Test("Quote (hour): a reading newer than the file row is the lowest, with its exact age", function()
		WithNeutralHour(TODAY - 1, NOW_HOUR - 1, "5000:" .. (NOW - 1800), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 5000, "the reading is the lowest")
			AssertEq(q.lowestSource, "scan", "source scan")
			AssertEq(q.lowestAt, NOW - 1800, "the time of the reading")
			AssertEq(q.lowestAgeSec, 1800, "the exact age of the reading")
			AssertEq(q.lowestAgeDays, 0, "half an hour old is today")
			AssertEq(q.activeListings, true, "a reading under 12 hours makes the house active")
		end)
	end)

	Test("Quote (hour): the last reading of a house is the newest one; an R after a Full Scan replaces it", function()
		WithNeutralHour(TODAY - 1, NOW_HOUR - 1, nil, function()
			Agio.HouseLatest.RecordFor("neutral", KEY, 5000, NOW - 7200)
			Agio.HouseLatest.RecordFor("neutral", KEY, 5200, NOW - 600)
			local copper, at = Agio.HouseLatest.Get("neutral", KEY)
			AssertEq(copper, 5200, "the store keeps the last reading")
			AssertEq(at, NOW - 600, "with its time")
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 5200, "the R reading is newer than the file row and than the Full Scan one")
			AssertEq(q.lowestSource, "scan", "source scan")
			AssertEq(q.lowestAgeSec, 600, "the exact age of the R reading")
		end)
	end)

	Test("Quote (hour): a reading and a file row at the same time: the reading wins", function()
		WithNeutralHour(TODAY - 1, NOW_HOUR - 1, "5000:" .. (NOW - 3600), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 5000, "the reading")
			AssertEq(q.lowestSource, "scan", "source scan")
			AssertEq(q.lowestAt, NOW - 3600, "the shared time")
			AssertEq(q.lowestAgeSec, 3600, "the exact age")
		end)
	end)

	Test("Quote (no hour): a file row without asOfHour is dated by its day, with no exact age; a reading still wins over it", function()
		WithNeutral(TODAY - 1, nil, function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowestAt, (TODAY - 1) * 86400, "the start of the row's day")
			AssertEq(q.lowestAgeSec, nil, "no exact age from a day")
			AssertEq(q.lowestAgeDays, 1, "one day old")
			AssertEq(q.lowestStale, true, "one day old is stale")
		end)
		WithNeutral(TODAY - 1, "5000:" .. (NOW - 3600), function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.lowest, 5000, "the reading is newer than the start of the row's day")
			AssertEq(q.lowestAt, NOW - 3600, "its time")
			AssertEq(q.lowestAgeSec, 3600, "its exact age")
		end)
	end)

	Test("Quote (hour): the typical shares the row's asOfHour: exact at that hour, with its age in seconds and whole days", function()
		WithNeutralHour(TODAY - 1, NOW_HOUR - 1, nil, function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.typical, 7000, "the file's typical")
			AssertEq(q.typicalAt, NOW - 3600, "the start of the row's hour")
			AssertEq(q.typicalAgeSec, 3600, "the exact age in seconds")
			AssertEq(q.typicalAgeDays, 0, "an hour old is today")
		end)
		WithNeutralHour(TODAY - 1, NOW_HOUR - 30, nil, function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.typicalAgeSec, 30 * 3600, "thirty hours, exact")
			AssertEq(q.typicalAgeDays, 1, "whole days floored from the seconds")
		end)
	end)

	Test("Quote (no hour): the typical is dated by its day with no exact age; no typical gives no typical time", function()
		WithNeutral(TODAY - 1, nil, function()
			local q = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(q.typical, 7000, "the file's typical")
			AssertEq(q.typicalAt, (TODAY - 1) * 86400, "the start of the row's day")
			AssertEq(q.typicalAgeSec, nil, "a day gives no exact age")
			AssertEq(q.typicalAgeDays, 1, "one day old")
		end)
		WithDb(function()
			WithScope("us.normal", function()
				WithNow(function()
					WithHouses(Book({ neutral = House({ 6000, 0, 0, 0, 0, TODAY - 1, 0 }, TODAY - 1) }), function()
						local q = PE.GetHouseQuote(KEY, "neutral")
						AssertEq(q.lowest, 6000, "the lowest stands")
						AssertEq(q.typical, nil, "no typical in the file")
						AssertEq(q.typicalAt, nil, "no typical time")
						AssertEq(q.typicalAgeSec, nil, "no typical age in seconds")
						AssertEq(q.typicalAgeDays, nil, "no typical age in days")
					end)
				end)
			end)
		end)
	end)

	Test("Quote (own house, hour): a file row of this hour beats the record of the day before, and is exact", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						Agio.PriceLatest.Publish(SERIES, KEY, TODAY - 1, { lowest = 4000 })
						WithHouses(Book({ horde = HourHouse(3900, TODAY - 1, NOW_HOUR - 1, TODAY - 1) }), function()
							local q = PE.GetHouseQuote(KEY, "horde")
							AssertEq(q.lowest, 3900, "the file row of this hour is newer than the record of yesterday")
							AssertEq(q.lowestSource, "provider", "source provider")
							AssertEq(q.lowestAgeSec, 3600, "exact age from the hour")
							AssertEq(q.activeListings, true, "a file hour under 12 hours makes the own house active")
						end)
					end)
				end)
			end)
		end)
	end)

	-- Availability with hour precision and the sync -------------------------------------------------------------------

	Test("Availability (hour): the file age is exact from asOfHour and stale at 24 hours by seconds, not by the day count", function()
		WithScope("us.normal", function()
			WithNow(function()
				-- The file day is yesterday, but its newest row is 25 hours old: one day by the day count, stale by the seconds.
				WithHouses(Book({ neutral = HourHouse(6000, TODAY - 1, NOW_HOUR - 25, TODAY - 1) }), function()
					local av = PE.GetHousesAvailability()
					AssertEq(av.fileDay, TODAY - 1, "the file day")
					AssertEq(av.fileAgeDays, 1, "one day by the day count")
					AssertEq(av.fileAt, NOW - 25 * 3600, "the newest row's hour")
					AssertEq(av.fileAgeSec, 25 * 3600, "the exact age of the file")
					AssertEq(av.stale, true, "25 hours is stale")
				end)
				-- The newest row of the two houses is an hour old: fresh by the seconds, although as_of_date is two days back.
				WithHouses(Book({
					horde = HourHouse(6000, TODAY - 2, NOW_HOUR - 1, TODAY - 2),
					neutral = HourHouse(6100, TODAY - 2, NOW_HOUR - 5, TODAY - 2),
				}), function()
					local av = PE.GetHousesAvailability()
					AssertEq(av.fileAt, NOW - 3600, "the newest hour of the present houses")
					AssertEq(av.fileAgeSec, 3600, "an hour old")
					AssertEq(av.fileAgeDays, 2, "two days by the day count")
					AssertEq(av.stale, false, "not stale: the seconds decide when they are known")
				end)
			end)
		end)
	end)

	Test("Availability: without asOfHour the file time is the start of its day and the age is not exact", function()
		WithScope("us.normal", function()
			WithNow(function()
				WithHouses(Book({ neutral = House(Row(6000, 7000, 0), TODAY - 2) }), function()
					local av = PE.GetHousesAvailability()
					AssertEq(av.fileAt, (TODAY - 2) * 86400, "the start of the file day")
					AssertEq(av.fileAgeSec, nil, "no exact age from a day")
					AssertEq(av.fileAgeDays, 2, "two days by the day count")
					AssertEq(av.stale, true, "stale by the day count")
				end)
				WithHouses(Book({ neutral = House(Row(6000, 7000, 0), TODAY - 1) }), function()
					local av = PE.GetHousesAvailability()
					AssertEq(av.fileAgeSec, nil, "no exact age from a day")
					AssertEq(av.stale, false, "one day old is not stale")
				end)
			end)
		end)
	end)

	Test("Availability: the sync state comes with the file: running, and the last sync time", function()
		WithScope("us.normal", function()
			WithNow(function()
				WithHouses(Book({ neutral = HourHouse(6000, TODAY - 1, NOW_HOUR - 1, TODAY - 1) }), function()
					WithStatus({ state = "running", last_sync_unix = NOW - 60 }, function()
						local av = PE.GetHousesAvailability()
						AssertEq(av.syncRunning, true, "a running sync")
						AssertEq(av.lastSyncAt, NOW - 60, "the last sync time")
						AssertEq(av.connected, true, "connected as before")
					end)
					WithStatus({ state = "error", last_sync_unix = NOW - 60 }, function()
						local av = PE.GetHousesAvailability()
						AssertEq(av.syncRunning, false, "an error state is not running")
						AssertEq(av.lastSyncAt, NOW - 60, "the last sync time is still known")
						AssertEq(av.connected, false, "not connected, as before")
					end)
					WithStatus(nil, function()
						local av = PE.GetHousesAvailability()
						AssertEq(av.syncRunning, false, "no status file: not running")
						AssertEq(av.lastSyncAt, nil, "no last sync time")
					end)
				end)
			end)
		end)
	end)

	-- Runs fn with the faction house of the open Auction House stubbed (nil = none open), restored after.
	local function WithOpenHouse(house, fn)
		local saved = AH.GetOpenHouseKey
		AH.GetOpenHouseKey = function() return house end
		local ok, err = pcall(fn)
		AH.GetOpenHouseKey = saved
		if not ok then
			error(err, 0)
		end
	end

	Test("Quote (zero): a file lowest of 0 is no candidate: no lowest, the typical stays", function()
		WithNeutralHour(TODAY - 1, NOW_HOUR - 1, nil, function()
			local book = Book({ neutral = HourHouse(0, TODAY - 1, NOW_HOUR - 1, TODAY - 1) })
			WithHouses(book, function()
				local q = PE.GetHouseQuote(KEY, "neutral")
				AssertEq(q.lowest, nil, "a lowest of 0 is not a price")
				AssertEq(q.lowestSource, nil, "no source")
				AssertEq(q.typical, 7000, "the typical is still there")
				AssertEq(q.noListings, false, "nothing proves the house empty")
			end)
		end)
	end)

	Test("Quote (full scan): a Full Scan marks the house; an item read before it has noListings, one found by it does not", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						WithHouses(nil, function()
							AssertEq(Agio.HouseLatest.GetFullScanAt("neutral"), nil, "no Full Scan yet")
							Agio.HouseLatest.RecordFor("neutral", KEY, 5000, NOW - 1200)
							Agio.HouseLatest.RecordFor("neutral", KEY_OTHER, 7000, NOW - 600)
							AssertEq(Agio.HouseLatest.MarkFullScan("neutral", NOW - 600), true, "the Full Scan is stored")
							AssertEq(Agio.HouseLatest.GetFullScanAt("neutral"), NOW - 600, "with its stamp")
							AssertEq(Agio.HouseLatest.GetFullScanAt("horde"), nil, "another house has none")

							local gone = PE.GetHouseQuote(KEY, "neutral")
							AssertEq(gone.lowest, 5000, "the reading is the lowest")
							AssertEq(gone.fullScanAt, NOW - 600, "fullScanAt is the Full Scan")
							AssertEq(gone.absentAt, NOW - 600, "absentAt is the newer of the Full Scan and the absence")
							AssertEq(gone.noListings, true, "read before the Full Scan: the scan did not find it")
							AssertEq(gone.activeListings, false, "a house with noListings has no active listings")

							local found = PE.GetHouseQuote(KEY_OTHER, "neutral")
							AssertEq(found.lowest, 7000, "the item found by the scan is the lowest")
							AssertEq(found.noListings, false, "read at the stamp: the scan found it, so no absence")
							AssertEq(found.activeListings, true, "a reading under 12 h is active")
						end)
					end)
				end)
			end)
		end)
	end)

	Test("Quote (full scan): nothing is marked without a scope, for an unknown house or without saved data", function()
		WithDb(function()
			WithScope(nil, function()
				AssertEq(Agio.HouseLatest.MarkFullScan("neutral", NOW), false, "no scope: not stored")
			end)
			WithScope("us.normal", function()
				AssertEq(Agio.HouseLatest.MarkFullScan("bogus", NOW), false, "an unknown house: not stored")
				AssertEq(Agio.HouseLatest.GetFullScanAt("bogus"), nil, "an unknown house has no stamp")
				AssertEq(Agio.HouseLatest.MarkFullScan("neutral", NOW), true, "a known house is stored")
			end)
		end)
		local saved = Agio.db
		Agio.db = nil
		AssertEq(Agio.HouseLatest.MarkFullScan("neutral", NOW), false, "no saved data: not stored")
		Agio.db = saved
	end)

	Test("Quote (search): an empty answer of the open house is an absence; a later reading replaces it", function()
		WithNeutralHour(TODAY - 1, NOW_HOUR - 2, nil, function()
			WithOpenHouse("neutral", function()
				WithNow(function()
					local before = PE.GetHouseQuote(KEY, "neutral")
					AssertEq(before.lowest, 6000, "the file row is the lowest, two hours old")
					AssertEq(before.noListings, false, "nothing proves it gone yet")

					AssertEq(Agio.HouseLatest.RouteAbsent(KEY), true, "the absence is stored for the open house")
					AssertEq(Agio.HouseLatest.GetAbsentAt("neutral", KEY), NOW, "with the time of the answer")
					AssertEq(Agio.HouseLatest.Get("neutral", KEY), nil, "an absence has no copper")

					local gone = PE.GetHouseQuote(KEY, "neutral")
					AssertEq(gone.absentAt, NOW, "absentAt is the answer")
					AssertEq(gone.noListings, true, "the lowest is older than the empty answer: no listing")
					AssertEq(gone.activeListings, false, "no active listings")

					AssertEq(Agio.HouseLatest.RecordFor("neutral", KEY, 5200, NOW - 300), true, "a later reading is stored")
					AssertEq(Agio.HouseLatest.GetAbsentAt("neutral", KEY), nil, "the reading replaces the absence")
					local seen = PE.GetHouseQuote(KEY, "neutral")
					AssertEq(seen.lowest, 5200, "the reading is the lowest")
					AssertEq(seen.absentAt, nil, "no absence any more")
					AssertEq(seen.noListings, false, "listed again")
					AssertEq(seen.activeListings, true, "a reading under 12 h is active")
				end)
			end)
		end)
	end)

	Test("Quote (search): no open house stores no absence; an absence of another house is not this house's", function()
		WithNeutralHour(TODAY - 1, NOW_HOUR - 2, nil, function()
			WithOpenHouse(nil, function()
				AssertEq(Agio.HouseLatest.RouteAbsent(KEY), false, "no house open: nothing stored")
				AssertEq(Agio.HouseLatest.GetAbsentAt("neutral", KEY), nil, "no absence")
			end)
			WithOpenHouse("horde", function()
				WithNow(function()
					AssertEq(Agio.HouseLatest.RouteAbsent(KEY), true, "the own house is recorded too")
					AssertEq(Agio.HouseLatest.GetAbsentAt("horde", KEY), NOW, "in the own house")
					AssertEq(Agio.HouseLatest.GetAbsentAt("neutral", KEY), nil, "not in the neutral house")
					AssertEq(PE.GetHouseQuote(KEY, "neutral").noListings, false, "the neutral quote is unchanged")
				end)
			end)
		end)
	end)
end
