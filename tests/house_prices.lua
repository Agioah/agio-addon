-- Offline tests for the prices of every house: the last known price of the other houses (Core/HouseLatest.lua), the
-- routing of their scans away from the player's history, the Agio Sync houses file (Adapters/MarketProviderAdapter.lua)
-- and the readers of the price engine (PriceEngine.GetHousePrices, PriceEngine.GetHouseStats). Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local HouseLatest = Agio.HouseLatest
	local PE = Agio.PriceEngine
	local Bridge = Agio.MarketProvider
	local History = Agio.History365
	local AH = Agio.AH

	local ITEM = 990001       -- items of these tests: no fixture or other test uses them
	local KEY = "i:990001"
	local ITEM_HIST = 990002
	local KEY_HIST = "i:990002"
	local SERIES = "us.normal.horde" -- the active series of the offline tests (tests/run.lua)
	local COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent" }
	local COLUMNS_HOUR = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }
	local CLIENT_NAMES = { "UnitExists", "UnitFactionGroup", "UnitName" }

	local function Today()
		return Agio.HistoryStore.TodayKey()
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

	-- Runs fn with one auction house open (house "neutral" or "faction"), the window reset after.
	local function WithOpenHouse(house, fn)
		local saved = {}
		for i = 1, #CLIENT_NAMES do
			saved[CLIENT_NAMES[i]] = _G[CLIENT_NAMES[i]]
		end
		_G.UnitExists = function(unit) return unit == "npc" end
		_G.UnitFactionGroup = function(unit)
			if unit == "npc" and house == "faction" then
				return "Horde"
			end
			return nil
		end
		_G.UnitName = function() return "Thrall" end
		local ok, err = pcall(function()
			AH.ResetForTests()
			AH.HandleShow()
			fn()
		end)
		for i = 1, #CLIENT_NAMES do
			_G[CLIENT_NAMES[i]] = saved[CLIENT_NAMES[i]]
		end
		AH.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- A houses-file row of ITEM: the seven columns, in order.
	local function House(row, asOfDate)
		return { as_of_date = asOfDate, external_key = "test", label = "test", columns = COLUMNS, data = { [ITEM] = row } }
	end

	-- A houses-file row of ITEM with the hourly column (the latest Blizzard export).
	local function HourHouse(row, asOfDate)
		return {
			as_of_date = asOfDate, external_key = "test", label = "test", columns = COLUMNS_HOUR, data = { [ITEM] = row },
		}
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

	-- Store: the last known price of a house ------------------------------------------------------------------

	Test("House store: the last reading of an item in a house, per house and per scope", function()
		WithDb(function()
			WithScope("us.normal", function()
				AssertEq(HouseLatest.RecordFor("neutral", KEY, 5000), true, "a price is stored")
				local copper, t = HouseLatest.Get("neutral", KEY)
				AssertEq(copper, 5000, "the reading is kept")
				AssertTrue(type(t) == "number" and t > 0, "with the time it was read")
				AssertEq(HouseLatest.RecordFor("neutral", KEY, 4800), true, "a later reading is stored")
				AssertEq(HouseLatest.Get("neutral", KEY), 4800, "it overwrites the older one")
				AssertEq(HouseLatest.Get("neutral", ITEM), 4800, "the item id finds the same entry")
				AssertEq(HouseLatest.Get("horde", KEY), nil, "another house has no price of it")
				local stored = Agio.db.houseLatest["us.normal.neutral"]["i:" .. ITEM]
				AssertTrue(type(stored) == "string" and string.match(stored, "^4800:%d+$") ~= nil,
					"saved as us.normal.neutral by item key, packed as copper:time")
			end)
		end)
	end)

	Test("House store: two random-enchant variants of one item keep their own readings", function()
		WithDb(function()
			WithScope("us.normal", function()
				AssertEq(HouseLatest.RecordFor("neutral", "i:990200:1", 1000), true, "the first suffix is stored")
				AssertEq(HouseLatest.RecordFor("neutral", "i:990200:2", 2000), true, "the second suffix is stored")
				AssertEq(HouseLatest.Get("neutral", "i:990200:1"), 1000, "the first suffix keeps its price")
				AssertEq(HouseLatest.Get("neutral", "i:990200:2"), 2000, "the second suffix keeps its price")
				AssertEq(HouseLatest.Get("neutral", "i:990200"), nil, "the base key does not read a variant")
			end)
		end)
	end)

	Test("House store: nothing is stored without a price, an item, a known house or a scope", function()
		WithDb(function()
			WithScope("us.normal", function()
				AssertEq(HouseLatest.RecordFor("neutral", KEY, 0), false, "a zero price is not stored")
				AssertEq(HouseLatest.RecordFor("neutral", KEY, nil), false, "no price is not stored")
				AssertEq(HouseLatest.RecordFor("neutral", "name:Foo", 10), false, "a name is not an item")
				AssertEq(HouseLatest.RecordFor("goblin", KEY, 10), false, "an unknown house is not stored")
				AssertEq(HouseLatest.Get("neutral", KEY), nil, "nothing was read")
			end)
			WithScope(nil, function()
				AssertEq(HouseLatest.RecordFor("neutral", KEY, 10), false, "an unresolved scope stores nothing")
				AssertEq(HouseLatest.Get("neutral", KEY), nil, "and reads nothing")
			end)
		end)
		local savedDb = Agio.db
		WithScope("us.normal", function()
			Agio.db = nil
			AssertEq(HouseLatest.RecordFor("neutral", KEY, 10), false, "no saved table: nothing is stored")
			AssertEq(HouseLatest.Get("neutral", KEY), nil, "and nothing is read")
		end)
		Agio.db = savedDb
	end)

	Test("House store: another region or ruleset keeps its own readings", function()
		WithDb(function()
			WithScope("us.normal", function()
				HouseLatest.RecordFor("neutral", KEY, 5000)
			end)
			WithScope("eu.normal", function()
				AssertEq(HouseLatest.Get("neutral", KEY), nil, "the other region reads no price of this scope")
			end)
			WithScope("us.normal", function()
				AssertEq(HouseLatest.Get("neutral", KEY), 5000, "the first scope keeps its reading")
			end)
		end)
	end)

	-- Routing: a reading of another house never enters the player's history -----------------------------------

	Test("Routing: a reading of the open neutral house is kept as its last price; the player's own house is stored, not routed", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithOpenHouse("neutral", function()
						local routed, stored = HouseLatest.RouteReading(KEY, 5000)
						AssertEq(routed, true, "the neutral reading is routed away from the player's history")
						AssertEq(stored, true, "and stored")
						AssertEq(HouseLatest.Get("neutral", KEY), 5000, "kept as the neutral last price")
					end)
					WithOpenHouse("faction", function()
						local routed, stored = HouseLatest.RouteReading(KEY_HIST, 6000)
						AssertEq(routed, false, "the Horde house is the player's own: not routed")
						AssertEq(stored, true, "the own house's reading is stored too")
						AssertEq(HouseLatest.Get("horde", KEY_HIST), 6000, "as the own house's last price")
					end)
					local routed, stored = HouseLatest.RouteReading(KEY_HIST, 6000)
					AssertEq(routed, false, "no house open: nothing is routed")
					AssertEq(stored, false, "and nothing is stored")
				end)
			end)
		end)
	end)

	Test("Routing: an unresolved scope is routed away from the history but stores nothing", function()
		WithDb(function()
			WithScope(nil, function()
				WithFaction("Horde", function()
					WithOpenHouse("neutral", function()
						AssertEq(HouseLatest.RouteReading(KEY, 5000), true, "still routed away from the player's history")
						AssertEq(Agio.db.houseLatest, nil, "nothing is saved without a scope")
					end)
				end)
			end)
		end)
	end)

	Test("History: a scan in the neutral house writes HouseLatest and not the player's price history", function()
		local savedHistory = rawget(_G, "AgioHistoryStore")
		_G.AgioHistoryStore = {}
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					History.EnsureDB()
					local db = Agio.History365.EnsureDB()
					AssertEq(db.prices[SERIES] and db.prices[SERIES][KEY_HIST], nil, "no history before the scan")
					AssertEq(Agio.PriceLatest.Get(KEY_HIST), nil, "no latest price before the scan")

					WithOpenHouse("neutral", function()
						History.RecordScan(KEY_HIST, 5000, 10, 3, Today(), nil, nil)
						History.RecordLiveMin(KEY_HIST, 4900)
					end)
					AssertEq(HouseLatest.Get("neutral", KEY_HIST), 4900, "the neutral scan is the neutral last price")
					AssertEq(db.prices[SERIES] and db.prices[SERIES][KEY_HIST], nil, "the history store is not written")
					AssertEq(Agio.PriceLatest.Get(KEY_HIST), nil, "the latest price of the player is not written")

					-- The same calls with the player's own house open do write the history: the path is live.
					WithOpenHouse("faction", function()
						History.RecordScan(KEY_HIST, 5000, 10, 3, Today(), nil, nil)
					end)
					AssertEq(Agio.PriceLatest.Get(KEY_HIST).lowest, 5000, "the own house scan writes the latest price")
					AssertEq(HouseLatest.Get("horde", KEY_HIST), 5000, "and the own house's last reading")
					AssertTrue(db.prices[SERIES] ~= nil and db.prices[SERIES][KEY_HIST] ~= nil,
						"and the own house scan writes the history store")
					AssertEq(HouseLatest.Get("neutral", KEY_HIST), 4900, "the neutral last price is unchanged by it")
				end)
			end)
		end)
		_G.AgioHistoryStore = savedHistory
	end)

	-- The Agio Sync houses file ---------------------------------------------------------------------------------

	Test("Houses file: a row gives the figures of its house; a zero is no value", function()
		local asOf = Today() - 2
		WithScope("us.normal", function()
			WithHouses(Book({ horde = House({ 6000, 7000, 6500, 3.5, 12, asOf, 6900 }) }), function()
				local stats = PE.GetHouseStats(KEY, "horde")
				AssertEq(stats.lowest, 6000, "lowest")
				AssertEq(stats.typical, 7000, "typical (14-day median)")
				AssertEq(stats.longTerm, 6500, "longTerm (60-day median)")
				AssertEq(stats.salesPerDay, 3.5, "salesPerDay")
				AssertEq(stats.listings, 12, "listings")
				AssertEq(stats.recent, 6900, "recent (last 3 hours)")
				AssertEq(stats.asOfDay, asOf, "the day of the row")
			end)
			WithHouses(Book({ neutral = House({ 0, 7000, 0, 0, 12, asOf, 0 }) }), function()
				local stats = PE.GetHouseStats(KEY, "neutral")
				AssertEq(stats.lowest, nil, "a zero lowest is no value")
				AssertEq(stats.longTerm, nil, "a zero longTerm is no value")
				AssertEq(stats.salesPerDay, nil, "a zero salesPerDay is no value")
				AssertEq(stats.recent, nil, "a zero recent is no value")
				AssertEq(stats.typical, 7000, "a positive typical stays")
			end)
			WithHouses(Book({ neutral = House({ 0, 0, 0, 0, 0, asOf, 0 }) }), function()
				AssertEq(PE.GetHouseStats(KEY, "neutral"), nil, "a row of zeros has no stats")
			end)
		end)
	end)

	Test("Houses file: no stats for an unknown house, an unknown item, no file or another region", function()
		WithScope("us.normal", function()
			WithHouses(Book({ horde = House({ 6000, 7000, 6500, 3.5, 12, Today(), 6900 }) }), function()
				AssertEq(PE.GetHouseStats(KEY, "neutral"), nil, "the file has no neutral house")
				AssertEq(PE.GetHouseStats("i:1", "horde"), nil, "the file has no such item")
				AssertEq(PE.GetHouseStats(KEY, "goblin"), nil, "an unknown house")
			end)
			WithHouses(nil, function()
				AssertEq(PE.GetHouseStats(KEY, "horde"), nil, "no houses file: nothing")
			end)
			WithHouses(Book({ horde = House({ 6000, 7000, 6500, 3.5, 12, Today(), 6900 }) }, "eu"), function()
				AssertEq(PE.GetHouseStats(KEY, "horde"), nil, "a file of another region is not read")
			end)
		end)
		WithScope("us.normal", function()
			WithHouses(Book({ horde = House({ 6000, 7000, 6500, 3.5, 12, Today(), 6900 }) }, "us", "hardcore"), function()
				AssertEq(PE.GetHouseStats(KEY, "horde"), nil, "a file of another ruleset is not read")
			end)
		end)
	end)

	Test("Houses file: the day of a row without asOfDay is the day of as_of_date", function()
		local dayOf = function(text)
			local y, m, d = text:match("^(%d+)%-(%d+)%-(%d+)$")
			return math.floor(os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }) / 86400)
		end
		WithScope("us.normal", function()
			WithHouses(Book({ horde = House({ 6000, 7000, 0, 0, 0, 0, 0 }, "1970-01-02") }), function()
				AssertEq(PE.GetHouseStats(KEY, "horde").asOfDay, 1, "1970-01-02 is day 1")
			end)
			WithHouses(Book({ horde = House({ 6000, 7000, 0, 0, 0, 0, 0 }, "2000-03-01") }), function()
				AssertEq(PE.GetHouseStats(KEY, "horde").asOfDay, 11017, "2000-03-01 is day 11017")
			end)
			WithHouses(Book({ horde = House({ 6000, 7000, 0, 0, 0, 0, 0 }, "2026-12-08") }), function()
				AssertEq(PE.GetHouseStats(KEY, "horde").asOfDay, dayOf("2026-12-08"), "2026-12-08 is its UTC day")
			end)
			WithHouses(Book({ horde = House({ 6000, 7000, 0, 0, 0, 0, 0 }, "not-a-date") }), function()
				AssertEq(PE.GetHouseStats(KEY, "horde").asOfDay, nil, "an unreadable date is no day")
			end)
		end)
	end)

	-- Source selection of the price engine ---------------------------------------------------------------------

	Test("GetHousePrices: the own house is its reference price, with the history source", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					Agio.PriceLatest.Publish(SERIES, KEY, Today(), { lowest = 4000, typical = 4500 })
					local prices = PE.GetHousePrices(KEY)
					AssertEq(prices.own, "horde", "the player's own house")
					AssertEq(prices.open, nil, "closed: no house open")
					AssertEq(prices.horde.copper, 4000, "the own house is its latest lowest, as GetReference")
					AssertEq(prices.horde.copper, PE.GetReference(KEY), "the same value GetReference returns")
					AssertEq(prices.horde.ageDays, 0, "the value is from today")
					AssertEq(prices.horde.source, "history", "a stored record gives the history source")
					AssertEq(prices.alliance, nil, "no price of the alliance house")
					AssertEq(prices.neutral, nil, "no price of the neutral house")
				end)
			end)
		end)
	end)

	Test("GetHousePrices: the neutral house takes the more recent of its scan and of the houses file", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					local now = _G.time()
					local lastScan = function(t)
						Agio.db.houseLatest = { ["us.normal.neutral"] = { [KEY] = "5000:" .. (t) } }
					end
					-- The file is one day old; the scan is three days old: the file is more recent.
					lastScan(now - 3 * 86400)
					WithHouses(Book({ neutral = House({ 6000, 7000, 0, 0, 0, Today() - 1, 0 }) }), function()
						local neutral = PE.GetHousePrices(KEY).neutral
						AssertEq(neutral.copper, 7000, "the file's typical price")
						AssertEq(neutral.source, "provider", "source provider")
						AssertEq(neutral.ageDays, 1, "dated by asOfDay")
					end)
					-- The scan is an hour old and the file is a day old: the scan is more recent.
					lastScan(now - 3600)
					WithHouses(Book({ neutral = House({ 6000, 7000, 0, 0, 0, Today() - 1, 0 }) }), function()
						local neutral = PE.GetHousePrices(KEY).neutral
						AssertEq(neutral.copper, 5000, "the scanned price")
						AssertEq(neutral.source, "scan", "source scan")
						AssertEq(neutral.ageDays, 0, "an hour old is today")
					end)
					-- No file: the scan alone, with its age in days.
					lastScan(now - 3 * 86400)
					WithHouses(nil, function()
						local neutral = PE.GetHousePrices(KEY).neutral
						AssertEq(neutral.copper, 5000, "the scan alone")
						AssertEq(neutral.source, "scan", "source scan")
						AssertEq(neutral.ageDays, 3, "three days old")
					end)
					-- No scan: the file alone, with its lowest when it has no typical price.
					Agio.db.houseLatest = nil
					WithHouses(Book({ neutral = House({ 6100, 0, 0, 0, 0, Today(), 0 }) }), function()
						local neutral = PE.GetHousePrices(KEY).neutral
						AssertEq(neutral.copper, 6100, "the file's lowest, when there is no typical")
						AssertEq(neutral.source, "provider", "source provider")
						AssertEq(neutral.ageDays, 0, "dated today")
					end)
					-- Neither: nothing, never an invented price.
					WithHouses(nil, function()
						AssertEq(PE.GetHousePrices(KEY).neutral, nil, "no price of the neutral house")
					end)
				end)
			end)
		end)
	end)

	Test("GetHousePrices: the other faction house is exact at its asOfHour, not the day of the row", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					local now = _G.time()
					local hour = math.floor(now / 3600)
					local book = Book({ alliance = HourHouse({ 6000, 7000, 0, 0, 0, Today(), 0, hour - 2 }) })
					WithHouses(book, function()
						local alliance = PE.GetHousePrices(KEY).alliance
						AssertEq(alliance.copper, 7000, "the file's typical price")
						AssertEq(alliance.source, "provider", "source provider")
						AssertTrue(alliance.ageSec >= 2 * 3600 and alliance.ageSec < 3 * 3600,
							"two hours old, exact (" .. tostring(alliance.ageSec) .. ")")
						AssertEq(alliance.ageDays, 0, "same day")
					end)
					-- A scan newer than the file's hour wins; an older one loses to the hourly Blizzard row.
					Agio.db.houseLatest = { ["us.normal.alliance"] = { [KEY] = "5000:" .. (now - 3600) } }
					WithHouses(book, function()
						local alliance = PE.GetHousePrices(KEY).alliance
						AssertEq(alliance.copper, 5000, "the newer scan wins")
						AssertEq(alliance.source, "scan", "source scan")
					end)
					Agio.db.houseLatest = { ["us.normal.alliance"] = { [KEY] = "5000:" .. (now - 4 * 3600) } }
					WithHouses(book, function()
						local alliance = PE.GetHousePrices(KEY).alliance
						AssertEq(alliance.copper, 7000, "the file hour is newer than the four-hour-old scan")
						AssertEq(alliance.source, "provider", "source provider")
					end)
				end)
			end)
		end)
	end)

	Test("GetHouseReference: the typical price of the file, else its lowest; nil without a figure, a house or a file", function()
		WithScope("us.normal", function()
			WithHouses(Book({ neutral = House({ 6000, 7000, 0, 0, 0, Today(), 0 }) }), function()
				AssertEq(PE.GetHouseReference(KEY, "neutral"), 7000, "the typical price is the reference")
			end)
			WithHouses(Book({ neutral = House({ 6100, 0, 0, 0, 0, Today(), 0 }) }), function()
				AssertEq(PE.GetHouseReference(KEY, "neutral"), 6100, "the lowest is the reference when there is no typical one")
			end)
			WithHouses(Book({ neutral = House({ 0, 0, 0, 0, 0, Today(), 0 }) }), function()
				AssertEq(PE.GetHouseReference(KEY, "neutral"), nil, "a row without figures has no reference")
			end)
			WithHouses(Book({ horde = House({ 6000, 7000, 0, 0, 0, Today(), 0 }) }), function()
				AssertEq(PE.GetHouseReference(KEY, "neutral"), nil, "the file has no neutral house")
			end)
			WithHouses(nil, function()
				AssertEq(PE.GetHouseReference(KEY, "neutral"), nil, "no file: nothing")
			end)
		end)
	end)

	Test("GetHousePrices: ageSec is exact for a scan, whole days for a dated price, and none under a day of provider data", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					Agio.db.houseLatest = { ["us.normal.neutral"] = { [KEY] = "5000:" .. (_G.time() - 3600) } }
					WithHouses(nil, function()
						local age = PE.GetHousePrices(KEY).neutral.ageSec
						AssertTrue(age >= 3600 and age <= 3605, "the scan is an hour old, to the second (" .. tostring(age) .. ")")
					end)
					Agio.db.houseLatest = nil
					WithHouses(Book({ neutral = House({ 6000, 7000, 0, 0, 0, Today() - 2, 0 }) }), function()
						AssertEq(PE.GetHousePrices(KEY).neutral.ageSec, 2 * 86400, "a file price two days old: two whole days")
					end)
					WithHouses(Book({ neutral = House({ 6000, 7000, 0, 0, 0, Today(), 0 }) }), function()
						local neutral = PE.GetHousePrices(KEY).neutral
						AssertEq(neutral.ageDays, 0, "the file price is dated today")
						AssertEq(neutral.ageSec, nil, "day precision gives no seconds under a day")
					end)
				end)
			end)
		end)
	end)

	Test("GetHousePrices: the own house's ageSec is its reference's age in whole days", function()
		local saved = PE.GetPrice
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					local ok, err = pcall(function()
						PE.GetPrice = function() return { typical = 5000, typicalAgeDays = 3, typicalSource = "provider" } end
						local horde = PE.GetHousePrices(KEY).horde
						AssertEq(horde.ageDays, 3, "three days old")
						AssertEq(horde.ageSec, 3 * 86400, "the same age in seconds")
						PE.GetPrice = function() return { typical = 5000, typicalAgeDays = 0, typicalSource = "provider" } end
						AssertEq(PE.GetHousePrices(KEY).horde.ageSec, nil, "a reference of today has no seconds")
					end)
					PE.GetPrice = saved
					if not ok then
						error(err, 0)
					end
				end)
			end)
		end)
	end)

	Test("GetHousePrices: the open house is reported; an item key that is not an item has no prices", function()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithOpenHouse("neutral", function()
						local prices = PE.GetHousePrices(KEY)
						AssertEq(prices.open, "neutral", "the neutral house is open")
						AssertEq(prices.own, "horde", "the player's house is still Horde")
					end)
					local none = PE.GetHousePrices("name:Foo")
					AssertEq(none.open, nil, "closed")
					AssertEq(none.horde, nil, "no own price for a name")
					AssertEq(none.neutral, nil, "no neutral price for a name")
				end)
			end)
		end)
	end)
end
