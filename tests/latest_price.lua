-- Offline tests of the latest price (every widget reads the reference of PriceEngine.GetPrice): the newest of the player's
-- own readings, the own house's daily record and the Agio Sync pricebook row (exact at asOfHour), and the rule that
-- only the player's own faction house feeds GetPrice and GetReference. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local HouseLatest = Agio.HouseLatest
	local PriceLatest = Agio.PriceLatest
	local PE = Agio.PriceEngine
	local Bridge = Agio.MarketProvider
	local AH = Agio.AH

	local KEY = "i:990301"
	local SERIES = "us.normal.horde" -- the active series of the offline tests (tests/run.lua)
	local HOUR = 3600
	local DAY = 86400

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

	-- Runs fn with the open house stubbed (nil = no house open), restored after.
	local function WithOpenHouse(house, fn)
		local saved = AH.GetOpenHouseKey
		AH.GetOpenHouseKey = function() return house end
		local ok, err = pcall(fn)
		AH.GetOpenHouseKey = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the test's own state: the house readings and the pricebook are cleared before and after, and the clock
	-- stands still, so an age in seconds is exact.
	local function Isolated(fn)
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					HouseLatest.ResetForTests()
					TestPricebook.Clear(TestAddonNs)
					local realTime = _G.time
					local now = realTime()
					_G.time = function(t) return t and realTime(t) or now end
					local ok, err = pcall(fn, now)
					_G.time = realTime
					HouseLatest.ResetForTests()
					TestPricebook.Clear(TestAddonNs)
					if not ok then
						error(err, 0)
					end
				end)
			end)
		end)
	end

	Test("Latest price: the own reading newer than the server is the lowest and the reference", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			-- The pricebook row: 3000, dated yesterday (a day-precision row, so the reading of ten minutes ago is newer).
			TestPricebook.Set(TestAddonNs, { [990301] = { lowest = 3000, typical = 3500 } }, os.date("!%Y-%m-%d", now - DAY))
			HouseLatest.RecordFor("horde", KEY, 4000, now - 600)

			local pe = PE.GetPrice(KEY, today)
			AssertEq(pe.lowest, 4000, "the reading is the lowest")
			AssertEq(pe.lowestSource, "scan", "its source is the reading")
			AssertEq(pe.lowestAgeSec, 600, "its exact age in seconds")
			AssertEq(pe.lowestAt, now - 600, "its exact time")
			AssertEq(pe.lowestAgeDays, 0, "dated today")

			local ref, age, tag = PE.GetReference(KEY, { nowDay = today })
			AssertEq(ref, 4000, "the reference is the reading")
			AssertEq(age, 0, "the reference age is the reading's")
			AssertEq(tag, "lowest", "tagged lowest")
			AssertEq(pe.typical, 3500, "the market is still the server's typical")
		end)
	end)

	Test("Latest price: a server row with asOfHour newer than the reading is the lowest", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			local hour = math.floor(now / HOUR)
			-- The reading is two hours old; the pricebook row was made in the current UTC hour (asOfHour).
			TestPricebook.Set(TestAddonNs, { [990301] = { lowest = 3000, typical = 3500, asOfHour = hour } },
				os.date("!%Y-%m-%d", now))
			HouseLatest.RecordFor("horde", KEY, 4000, now - 2 * HOUR)

			local pe = PE.GetPrice(KEY, today)
			AssertEq(pe.lowest, 3000, "the newer server row is the lowest")
			AssertEq(pe.lowestSource, "provider", "its source is the pricebook")
			AssertEq(pe.lowestAt, hour * HOUR, "exact at the row's hour")
			-- The clock may pass to the next second between the two readings.
			local late = pe.lowestAgeSec - (now - hour * HOUR)
			AssertTrue(late == 0 or late == 1, "its exact age in seconds, off by " .. tostring(late))
			local ref, _, tag = PE.GetReference(KEY, { nowDay = today })
			AssertEq(ref, 3000, "the reference is the server lowest")
			AssertEq(tag, "lowest", "tagged lowest")
		end)
	end)

	Test("Latest price: with no lowest anywhere the reference is the market", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			TestPricebook.Set(TestAddonNs, { [990301] = { typical = 3500 } }, os.date("!%Y-%m-%d", now))

			local pe = PE.GetPrice(KEY, today)
			AssertEq(pe.lowest, nil, "no lowest in any source")
			AssertEq(pe.typical, 3500, "the market is kept")
			local ref, age, tag = PE.GetReference(KEY, { nowDay = today })
			AssertEq(ref, 3500, "the reference falls back to the market")
			AssertEq(tag, "typical", "tagged typical")
			AssertEq(age, pe.typicalAgeDays, "the reference age is the market's")
		end)
	end)

	Test("Latest price: a random-enchant suffix reads its own row and falls back to the blended one", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			TestPricebook.Set(TestAddonNs, {
				[990301] = { lowest = 5000, typical = 6000 },
				["990301:14308"] = { lowest = 9000, typical = 9500 },
			}, os.date("!%Y-%m-%d", now))

			local suffixed = PE.GetPrice("i:990301:14308", today)
			AssertEq(suffixed.lowest, 9000, "the suffix row is the lowest")
			AssertEq(suffixed.typical, 9500, "and its market")

			local blended = PE.GetPrice("i:990301", today)
			AssertEq(blended.lowest, 5000, "the plain key keeps the blended row")
			AssertEq(blended.typical, 6000, "and its market")

			local other = PE.GetPrice("i:990301:14302", today)
			AssertEq(other.lowest, 5000, "a suffix without a row falls back to the blended one")
		end)
	end)

	Test("Latest price: a later reading (R) after the Full Scan is the lowest", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			HouseLatest.RecordFor("horde", KEY, 4000, now - 1800)
			HouseLatest.RecordFor("horde", KEY, 4600, now - 60)
			AssertEq(PE.GetPrice(KEY, today).lowest, 4600, "GetPrice reads the R reading")
			AssertEq(PE.GetReference(KEY, { nowDay = today }), 4600, "and so does the reference")
		end)
	end)

	Test("Latest price: a neutral house reading newer than the own one never changes GetPrice or the reference", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			HouseLatest.RecordFor("horde", KEY, 4000, now - 7200)
			HouseLatest.RecordFor("neutral", KEY, 1000, now - 60)

			local pe = PE.GetPrice(KEY, today)
			AssertEq(pe.lowest, 4000, "the own house's reading is the lowest, the neutral one is not read")
			AssertEq(pe.lowestSource, "scan", "from the own house")
			AssertEq(PE.GetReference(KEY, { nowDay = today }), 4000, "the reference is the own house's")

			WithOpenHouse("neutral", function()
				local standing = PE.GetPrice(KEY, today)
				AssertEq(standing.lowest, 4000, "standing at the neutral house, GetPrice still reads the own house")
				AssertEq(PE.GetReference(KEY, { nowDay = today }), 4000, "and so does the reference")
			end)

			local quote = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(quote.lowest, 1000, "the house quote of the neutral house still reads its own reading")
		end)
	end)

	Test("Latest price: a neutral reading alone gives GetPrice no price", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			HouseLatest.RecordFor("neutral", KEY, 1000, now - 60)
			local pe = PE.GetPrice(KEY, today)
			AssertEq(pe.lowest, nil, "no lowest from the neutral house")
			AssertEq(PE.GetReference(KEY, { nowDay = today }), nil, "no reference from the neutral house")
		end)
	end)

	Test("Latest price: an own record older than 14 days feeds no lowest, as before", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			PriceLatest.Publish(SERIES, KEY, today - 20, { lowest = 2500, typical = 2600 })
			local pe = PE.GetPrice(KEY, today)
			AssertEq(pe.lowest, nil, "a 20-day-old own record is not a lowest")
		end)
	end)
	-- Runs fn with the safe-buy ceiling at 120 %, then restores the saved value.
	local function WithCeiling(fn)
		local saved = Agio.Config.Get("safeBuyMaxPctMarket")
		Agio.Config.Set("safeBuyMaxPctMarket", 120)
		local ok, err = pcall(fn)
		Agio.Config.Set("safeBuyMaxPctMarket", saved)
		if not ok then
			error(err, 0)
		end
	end

	Test("Market mode: the server market value is chosen even when a newer, cheaper lowest exists", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			TestPricebook.Set(TestAddonNs, { [990301] = { typical = 10000 } }, os.date("!%Y-%m-%d", now - DAY))
			Agio.PriceLatest.Publish(SERIES, KEY, today, { lowest = 8000 })

			local marketCopper, _, marketTag = PE.GetReference(KEY, { nowDay = today, market = true })
			AssertEq(marketCopper, 10000, "the market option reads the server market value")
			AssertEq(marketTag, "typical", "tagged as market")
			local refCopper, _, refTag = PE.GetReference(KEY, { nowDay = today })
			AssertEq(refCopper, 8000, "without the option the reference is the latest lowest")
			AssertEq(refTag, "lowest", "tagged as lowest")

			local HP = Agio.MODULES.HubPrices
			AssertEq(HP.Sell(KEY, { priceMode = "market", nowDay = today }).copper, 10000, "Mercado sells at the market value")
			AssertEq(HP.Sell(KEY, { priceMode = "min", nowDay = today }).copper, 8000, "Mínimo sells at the latest lowest")
			AssertEq(HP.Sell(KEY, { nowDay = today }).copper, 10000, "the default mode is market")
			AssertEq(HP.Cost(KEY, { priceMode = "market", nowDay = today }).copper, 10000, "Mercado costs at the market value")
			AssertEq(HP.Cost(KEY, { priceMode = "min", nowDay = today }).copper, 8000, "Mínimo costs at the latest lowest")
		end)
	end)

	Test("Market mode: with only a lowest, GetReference market returns the lowest tagged lowest; Mínimo reads the same lowest", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			Agio.PriceLatest.Publish(SERIES, KEY, today, { lowest = 8000 })
			local copper, _, tag = PE.GetReference(KEY, { nowDay = today, market = true })
			AssertEq(copper, 8000, "no market value: the latest lowest stands in, inside the core")
			AssertEq(tag, "lowest", "the tag says it is the lowest, not the market")

			local HP = Agio.MODULES.HubPrices
			AssertEq(HP.Sell(KEY, { priceMode = "market", nowDay = today }).copper, 8000, "Mercado: the lowest stands in, not 0")
			AssertEq(HP.Sell(KEY, { priceMode = "min", nowDay = today }).copper, 8000, "Mínimo reads the latest lowest")
		end)
	end)

	Test("Lowest-only item: the advisor value is its lowest and the % MKT is absent, never 0 or a percentage of itself", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			Agio.PriceLatest.Publish(SERIES, KEY, today, { lowest = 8000 })
			local itemId = tonumber(KEY:match("^i:(%d+)$"))
			AssertEq(Agio.MODULES.AdvisorModel.MarketPct(itemId), nil, "no market value: no percentage")
			local sell = Agio.MODULES.HubPrices.Sell(KEY, { nowDay = today })
			AssertTrue(sell.copper > 0, "the default (Mercado) sell value of a lowest-only item is not 0")
			AssertEq(sell.copper, 8000, "the value is the latest lowest")
		end)
	end)

	Test("Safe-buy: the ceiling is the server market value, even when a newer, cheaper lowest exists", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			TestPricebook.Set(TestAddonNs, { [990301] = { typical = 10000 } }, os.date("!%Y-%m-%d", now - DAY))
			Agio.PriceLatest.Publish(SERIES, KEY, today, { lowest = 8000 })
			WithCeiling(function()
				local safe = Agio.MODULES.BuyCoordinator.SafeCheckUnitForTests({ key = KEY }, Agio.MODULES.FlipRadar.New(), 8800)
				AssertEq(safe.marketPrice, 10000, "the ceiling is the market value")
				AssertEq(safe.pct, 88, "8800 is 88 % of the market, not 110 % of the lowest")
			end)
		end)
	end)

	-- The Agio Sync houses file of this test: the neutral house holds KEY with lowest 6000 and typical 7000, as of yesterday.
	local function WithNeutralFile(today, fn)
		local ns = _G.TestAddonNs
		local saved = ns.PricebookHouses
		ns.PricebookHouses = {
			schema = "agio_vault.pricebook_houses",
			schema_version = 1,
			region = "us",
			ruleset = "normal",
			houses = {
				neutral = {
					as_of_date = os.date("!%Y-%m-%d", (today - 1) * DAY),
					external_key = "test",
					label = "test",
					columns = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent" },
					data = { [990301] = { 6000, 7000, 0, 0, 0, today - 1, 0 } },
				},
			},
		}
		local ok, err = pcall(fn)
		ns.PricebookHouses = saved
		if not ok then
			error(err, 0)
		end
	end

	Test("Neutral house: GetReference with house = neutral reads that house's reading and file; without a house, the faction's", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			HouseLatest.RecordFor("horde", KEY, 4000, now - 7200)
			HouseLatest.RecordFor("neutral", KEY, 1000, now - 60)
			WithNeutralFile(today, function()
				AssertEq(PE.GetReference(KEY, { nowDay = today }), 4000, "without a house: the faction's reference")
				local copper, _, tag = PE.GetReference(KEY, { nowDay = today, house = "neutral" })
				AssertEq(copper, 1000, "house neutral: the newer neutral reading beats the file of yesterday")
				AssertEq(tag, "lowest", "the tag says it is the lowest")
				local market, marketAge, marketTag = PE.GetReference(KEY, { nowDay = today, house = "neutral", market = true })
				AssertEq(market, 7000, "house neutral, market: the file's typical of that house")
				AssertEq(marketTag, "typical", "the tag says it is the market")
				AssertEq(marketAge, 1, "its age in days comes from the file's day")
				AssertEq(PE.GetReference(KEY, { nowDay = today, house = "horde" }), 4000, "the own house is read as the faction's GetPrice")
			end)
		end)
	end)

	Test("Neutral house, market with no market value there: the house's latest lowest stands in, tagged lowest", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			HouseLatest.RecordFor("neutral", KEY, 1000, now - 60)
			local copper, _, tag = PE.GetReference(KEY, { nowDay = today, house = "neutral", market = true })
			AssertEq(copper, 1000, "no file market at the neutral house: its lowest")
			AssertEq(tag, "lowest", "tagged lowest, never as a market")
		end)
	end)

	Test("Safe-buy at the neutral Auction House: the ceiling is the neutral market; with no house open, the faction's", function()
		Isolated(function(now)
			local today = Agio.HistoryStore.TodayKey()
			local BuyCoordinator = Agio.MODULES.BuyCoordinator
			WithNeutralFile(today, function()
				WithCeiling(function()
					WithOpenHouse("neutral", function()
						local safe = BuyCoordinator.SafeCheckUnitForTests({ key = KEY }, Agio.MODULES.FlipRadar.New(), 6300)
						AssertEq(safe.marketPrice, 7000, "standing at the neutral house, the ceiling is its market")
						AssertEq(safe.pct, 90, "6300 is 90 % of the neutral market")
					end)
					WithOpenHouse(nil, function()
						Agio.PriceLatest.Publish(SERIES, KEY, today, { lowest = 8000 })
						local safe = BuyCoordinator.SafeCheckUnitForTests({ key = KEY }, Agio.MODULES.FlipRadar.New(), 6300)
						AssertEq(safe.marketPrice, 8000, "no house open: the faction's reference, its latest lowest (no market)")
					end)
				end)
			end)
		end)
	end)

	Test("Safe-buy: with no market value the ceiling keeps the reference fallback, the latest lowest", function()
		Isolated(function()
			local today = Agio.HistoryStore.TodayKey()
			Agio.PriceLatest.Publish(SERIES, KEY, today, { lowest = 8000 })
			WithCeiling(function()
				local safe = Agio.MODULES.BuyCoordinator.SafeCheckUnitForTests({ key = KEY }, Agio.MODULES.FlipRadar.New(), 8800)
				AssertEq(safe.marketPrice, 8000, "no market value: the latest lowest is the ceiling, as before")
				AssertEq(safe.pct, 110, "8800 is 110 % of it")
			end)
		end)
	end)

	-- The sorted keys of the latest prices keep their array while only the price of a known key changes (the browse index
	-- reads them on every join): a key added or removed gives a new, right list, and a new price is read at once.
	Test("Latest prices: the sorted keys keep their array on a new price of a known key; an added or removed key gives the right list", function()
		WithDb(function()
			local series = Bridge.GetActiveSeriesId()
			AssertTrue(series ~= nil, "an active series")
			PriceLatest.Reset(series)
			AssertEq(#PriceLatest.Keys(), 0, "an empty map has no keys")
			PriceLatest.Put(series, "i:200", { day = 10, lowest = 100 })
			PriceLatest.Put(series, "i:100", { day = 10, lowest = 100 })
			local first = PriceLatest.Keys()
			AssertEq(table.concat(first, ","), "i:100,i:200", "the keys, sorted")
			PriceLatest.Put(series, "i:100", { day = 11, lowest = 150 })
			AssertTrue(PriceLatest.Keys() == first, "a new price of a known key: the same array")
			AssertEq(PriceLatest.Get("i:100").lowest, 150, "the new price is read at once")
			PriceLatest.Publish(series, "i:200", 11, { lowest = 90 })
			AssertTrue(PriceLatest.Keys() == first, "a publish of a known key: the same array")
			AssertEq(PriceLatest.Get("i:200").lowest, 90, "the publish is read at once")
			PriceLatest.Put(series, "i:150", { day = 11, lowest = 5 })
			local added = PriceLatest.Keys()
			AssertTrue(added ~= first, "a new key: a new array")
			AssertEq(table.concat(added, ","), "i:100,i:150,i:200", "the new key is in order")
			PriceLatest.Put(series, "i:100", nil)
			AssertEq(table.concat(PriceLatest.Keys(), ","), "i:150,i:200", "a removed key leaves the list")
			PriceLatest.Put(series, "i:999", nil)
			AssertEq(table.concat(PriceLatest.Keys(), ","), "i:150,i:200", "removing a key that is not there changes nothing")
			PriceLatest.Reset(series)
			AssertEq(#PriceLatest.Keys(), 0, "a reset empties the list")
		end)
	end)
end
