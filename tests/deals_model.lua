-- Offline tests for the arbitrage module (Agio_Deals): the pure rules of Agio.Deals.Model (directions, rows, the
-- build job, filter, sort, update of keys, availability), the texts (Agio.Deals.Strings) and the entry points (slash
-- commands, the house price listener). Quotes are stubbed on Agio.PriceEngine for the rules; the last test reads the real
-- houses file, HouseLatest and the clock. Loaded by tests/run.lua after tests/house_quote.lua and tests/house_live.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PE = Agio.PriceEngine
	local Model = Agio.Deals.Model
	local Strings = Agio.Deals.Strings
	local Bridge = Agio.MarketProvider
	local AH = Agio.AH
	local EVENTS = Agio.Contracts.EVENTS

	local ITEM = 990011       -- items of these tests: no fixture or other test uses them
	local KEY = "i:990011"
	local OTHER = 990012
	local KEY_OTHER = "i:990012"
	local COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent" }
	local TODAY = 20440       -- the fixed UTC day key of the clock test
	local NOW = TODAY * 86400 + 43200

	-- Runs fn with owner[field] set to value, restored after (also when fn fails).
	local function Swap(owner, field, value, fn)
		local saved = owner[field]
		owner[field] = value
		local ok, err = pcall(fn)
		owner[field] = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with PriceEngine.GetHouseQuote answering from quotes[houseKey][itemKey] (nil when absent).
	local function WithQuotes(quotes, fn)
		Swap(PE, "GetHouseQuote", function(itemKey, houseKey)
			local byHouse = quotes[houseKey]
			return byHouse and byHouse[itemKey] or nil
		end, fn)
	end

	-- Runs fn with the faction house of the player set (nil = unknown).
	local function WithOwn(house, fn)
		Swap(AH, "PlayerHouseKey", function() return house end, fn)
	end

	local function Near(a, b)
		return a ~= nil and b ~= nil and math.abs(a - b) < 1e-9
	end

	-- A deterministic text of a saved table (sorted keys), for the "nothing is written" check.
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

	-- Directions ----------------------------------------------------------------------------------------------------

	Test("Arbitrage directions: a horde or alliance player gets neutral -> own and own -> neutral; no faction house gives none", function()
		WithOwn("horde", function()
			local dirs = Model.Directions()
			AssertEq(#dirs, 2, "two directions")
			AssertEq(dirs[1].key, "neutral_to_own", "the first is neutral to own")
			AssertEq(dirs[1].from, "neutral", "bought at the neutral house")
			AssertEq(dirs[1].to, "horde", "resold at the horde house")
			AssertEq(dirs[2].key, "own_to_neutral", "the second is own to neutral")
			AssertEq(dirs[2].from, "horde", "bought at the own house")
			AssertEq(dirs[2].to, "neutral", "resold at the neutral house")
		end)
		WithOwn("alliance", function()
			local dirs = Model.Directions()
			AssertEq(dirs[1].to, "alliance", "an alliance player trades with the alliance house")
			AssertEq(dirs[2].from, "alliance", "own to neutral starts at the alliance house")
		end)
		WithOwn(nil, function()
			AssertEq(#Model.Directions(), 0, "no faction house: no direction")
		end)
	end)

	-- Preferences: which directions are on, the one shown on open, the type on open ---------------------------------

	Test("Arbitrage preferences: a direction is on unless its map entry is false; a missing map keeps both on", function()
		AssertEq(Model.DirectionOn(nil, "neutral_to_own"), true, "no map: on")
		AssertEq(Model.DirectionOn({ neutral_to_own = true, own_to_neutral = true }, "own_to_neutral"), true, "saved on")
		AssertEq(Model.DirectionOn({ neutral_to_own = false, own_to_neutral = true }, "neutral_to_own"), false, "saved off")
		AssertEq(Model.DirectionOn({ neutral_to_own = false }, "own_to_neutral"), true, "a key missing from the map is on")
	end)

	Test("Arbitrage preferences: EnabledDirections keeps the directions on; a map with none on reads as all on", function()
		WithOwn("horde", function()
			local dirs = Model.Directions()
			AssertEq(#Model.EnabledDirections(dirs, { neutral_to_own = true, own_to_neutral = true }), 2, "both on: both shown")
			local only = Model.EnabledDirections(dirs, { neutral_to_own = false, own_to_neutral = true })
			AssertEq(#only, 1, "one off: one shown")
			AssertEq(only[1].key, "own_to_neutral", "the one that is on")
			AssertEq(#Model.EnabledDirections(dirs, nil), 2, "no map: both shown")
			AssertEq(#Model.EnabledDirections(dirs, { neutral_to_own = false, own_to_neutral = false }), 2, "none on: all shown")
			AssertEq(#Model.EnabledDirections({}, { neutral_to_own = true }), 0, "no direction: none")
		end)
	end)

	Test("Arbitrage preferences: the last direction on cannot be turned off; the other one can", function()
		AssertEq(Model.CanDisableDirection({ neutral_to_own = true, own_to_neutral = true }, "neutral_to_own"), true, "the other is on")
		AssertEq(Model.CanDisableDirection({ neutral_to_own = true, own_to_neutral = false }, "neutral_to_own"), false, "the last one on")
		AssertEq(Model.CanDisableDirection({ neutral_to_own = false, own_to_neutral = true }, "own_to_neutral"), false, "the last one on, other way")
		AssertEq(Model.CanDisableDirection({ neutral_to_own = false, own_to_neutral = true }, "neutral_to_own"), true, "an off one: the other is on")
	end)

	Test("Arbitrage preferences: OpenDirection is the saved one when it is shown, else the first shown one", function()
		WithOwn("horde", function()
			local dirs = Model.Directions()
			AssertEq(Model.OpenDirection(dirs, "own_to_neutral").key, "own_to_neutral", "the saved one")
			AssertEq(Model.OpenDirection(dirs, "neutral_to_own").key, "neutral_to_own", "the saved one, the first")
			AssertEq(Model.OpenDirection(dirs, nil).key, "neutral_to_own", "no saved value: the first")
			AssertEq(Model.OpenDirection(dirs, "other").key, "neutral_to_own", "an unknown value: the first")
			local only = Model.EnabledDirections(dirs, { neutral_to_own = false, own_to_neutral = true })
			AssertEq(Model.OpenDirection(only, "neutral_to_own").key, "own_to_neutral", "a saved direction that is off reads as the first one on")
			AssertEq(Model.OpenDirection({}, "neutral_to_own"), nil, "no direction: nil")
		end)
	end)

	Test("Arbitrage preferences: OpenKind is components, equipment or others; any other value reads as others", function()
		AssertEq(Model.OpenKind("components"), "components", "components")
		AssertEq(Model.OpenKind("equipment"), "equipment", "equipment")
		AssertEq(Model.OpenKind("others"), "others", "others")
		AssertEq(Model.OpenKind(nil), "others", "no value: others")
		AssertEq(Model.OpenKind("bogus"), "others", "an unknown value: others")
	end)

	-- Rows: the sell price --------------------------------------------------------------------------------------------

	Test("Arbitrage row: the sell price is min(lowest, typical) of a destination with a current lowest", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, typical = 7000, lowestAgeSec = 600, lowestAgeDays = 0, lowestStale = false } },
			horde = { [KEY] = { lowest = 9000, typical = 8000, lowestAgeSec = 7200, lowestAgeDays = 0, lowestStale = false, typicalAgeSec = 600 } },
		}, function()
			local row = Model.BuildRow(KEY, "neutral", "horde")
			AssertTrue(row ~= nil, "a row exists")
			AssertEq(row.sell, 8000, "the typical price is lower than the lowest")
			AssertEq(row.sellSource, "typical", "its source is typical")
			AssertEq(row.buy, 6000, "the buy price is the neutral lowest")
			AssertEq(row.key, KEY, "the key")
			AssertEq(row.id, ITEM, "the item id")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 7000, typical = 8000, lowestAgeSec = 600 } },
		}, function()
			local row = Model.BuildRow(KEY, "neutral", "horde")
			AssertEq(row.sell, 7000, "the lowest is the lower one")
			AssertEq(row.sellSource, "lowest", "its source is lowest")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 600 } },
		}, function()
			local row = Model.BuildRow(KEY, "neutral", "horde")
			AssertEq(row.sell, 7000, "a destination with no typical sells at its lowest")
			AssertEq(row.sellSource, "lowest", "its source is lowest")
		end)
	end)

	Test("Arbitrage row: a destination with only a typical (no current lowest) has no listing, so no row", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600 } },
			horde = { [KEY] = { typical = 8000, typicalAgeSec = 600 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "a typical alone never sells: no row")
		end)
	end)

	Test("Arbitrage row: no row without a current listing in the buy house, or in the sell house", function()
		WithQuotes({
			neutral = { [KEY] = { typical = 7000, typicalAgeSec = 600 } },
			horde = { [KEY] = { lowest = 9000, typical = 8000, lowestAgeSec = 600 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "no buy lowest: no row")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 36001 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "a sell lowest 10 h 00 min 01 s old: no row")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "no quote in the destination: no row")
			AssertEq(Model.BuildRow("name:Foo", "neutral", "horde"), nil, "a name is not an item id")
		end)
	end)

	Test("Arbitrage row: a house seen without the item since its lowest (noListings) has no listing, on either side", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 600, noListings = true, activeListings = false } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "the sell house has no listing: no row")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600, noListings = true } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 600 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "the buy house has no listing: no row")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600, noListings = false } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 600, noListings = false } },
		}, function()
			AssertTrue(Model.BuildRow(KEY, "neutral", "horde") ~= nil, "noListings false: the row is listed")
		end)
	end)

	Test("Arbitrage row: a provider lowest that reports 0 listings, or a lowest that is not positive, is no listing", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600, lowestSource = "provider", listings = 0 } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 600 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "a provider row with 0 listings: no row")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600, lowestSource = "scan", listings = 0 } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 600 } },
		}, function()
			AssertTrue(Model.BuildRow(KEY, "neutral", "horde") ~= nil, "a reading with 0 listings in the field is still a listing")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 0, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 600 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "a lowest of 0 is no price")
		end)
	end)

	Test("Arbitrage row: a lowest with only a day (or no date) has no exact age, so it is no listing", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = nil, lowestAgeDays = 2, lowestStale = true } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 100, lowestAgeDays = 0, lowestStale = false } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "the buy lowest has no exact age: no row")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = nil, lowestAgeDays = 0 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "the sell lowest has no exact age: no row")
		end)
	end)

	Test("Arbitrage row: HasCurrentListing is true only for a positive lowest at most 10 h old, not gone, not a 0-listing provider row", function()
		AssertEq(Model.HasCurrentListing(nil), false, "no quote")
		AssertEq(Model.HasCurrentListing({ typical = 8000, typicalAgeSec = 60 }), false, "a typical alone")
		AssertEq(Model.HasCurrentListing({ lowest = 5, lowestAgeSec = 0 }), true, "a fresh positive lowest")
		AssertEq(Model.HasCurrentListing({ lowest = 5, lowestAgeSec = 10 * 3600 }), true, "exactly 10 h is current")
		AssertEq(Model.HasCurrentListing({ lowest = 5, lowestAgeSec = 10 * 3600 + 1 }), false, "10 h 00 min 01 s is not")
		AssertEq(Model.HasCurrentListing({ lowest = 0, lowestAgeSec = 0 }), false, "a lowest of 0")
		AssertEq(Model.HasCurrentListing({ lowest = "5", lowestAgeSec = 0 }), false, "a lowest that is not a number")
		AssertEq(Model.HasCurrentListing({ lowest = 5, lowestAgeSec = 0, noListings = true }), false, "noListings")
		AssertEq(Model.HasCurrentListing({ lowest = 5, lowestAgeSec = 0, lowestSource = "provider", listings = 0 }), false, "provider 0 listings")
		AssertEq(Model.HasCurrentListing({ lowest = 5, lowestAgeSec = 0, lowestSource = "provider", listings = 3 }), true, "provider with listings")
	end)

	-- Rows: net, profit, margin -------------------------------------------------------------------------------------

	Test("Arbitrage row: net is after the destination cut (5 % to a faction house, 15 % to the neutral house)", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 1000000, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 1210130, lowestAgeSec = 600 } },
		}, function()
			local row = Model.BuildRow(KEY, "neutral", "horde")
			AssertEq(row.net, 1149624, "1210130 at 5 %: the cut is 60506")
			AssertEq(row.profit, 149624, "profit is net minus buy")
			AssertTrue(Near(row.margin, 149624 / 1000000), "margin is profit over buy")
		end)
		WithQuotes({
			horde = { [KEY] = { lowest = 1000000, lowestAgeSec = 600 } },
			neutral = { [KEY] = { lowest = 1210130, lowestAgeSec = 600 } },
		}, function()
			local row = Model.BuildRow(KEY, "horde", "neutral")
			AssertEq(row.net, 1028611, "1210130 at 15 %: the cut is 181519")
			AssertEq(row.profit, 28611, "the own -> neutral profit")
		end)
	end)

	Test("Arbitrage row: a row with a profit of zero or less is returned, so the caller can filter it", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 1000, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 1000, lowestAgeSec = 600 } },
		}, function()
			local row = Model.BuildRow(KEY, "neutral", "horde")
			AssertTrue(row ~= nil, "the row is returned")
			AssertTrue(row.profit < 0, "its profit is negative after the cut")
		end)
	end)

	Test("Arbitrage row: sales per day come from the destination quote", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600, salesPerDay = 99 } },
			horde = { [KEY] = { lowest = 8000, lowestAgeSec = 600, salesPerDay = 12 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde").salesPerDay, 12, "the destination's sales")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600 } },
			horde = { [KEY] = { lowest = 8000, lowestAgeSec = 600 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde").salesPerDay, nil, "unknown sales stay nil")
		end)
	end)

	-- Rows: ages and stale flags ------------------------------------------------------------------------------------

	Test("Arbitrage row: the age is the older of the buy lowest and the sell lowest, and stale when either is", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600, lowestAgeDays = 0, lowestStale = false } },
			horde = { [KEY] = { lowest = 7000, typical = 8000, lowestAgeSec = 7200, lowestAgeDays = 0, lowestStale = false } },
		}, function()
			local row = Model.BuildRow(KEY, "neutral", "horde")
			AssertEq(row.ageSec, 7200, "the older side in seconds")
			AssertEq(row.stale, false, "neither side is stale")
			AssertEq(row.buyAgeSec, 600, "the buy age is kept")
			AssertEq(row.sellAgeSec, 7200, "the sell age is kept")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600, lowestAgeDays = 0, lowestStale = false } },
			horde = { [KEY] = { lowest = 7000, lowestAgeSec = 10000, lowestAgeDays = 0, lowestStale = true } },
		}, function()
			local row = Model.BuildRow(KEY, "neutral", "horde")
			AssertEq(row.stale, true, "a stale sell lowest makes the row stale")
			AssertEq(row.sellStale, true, "the sell side is stale")
			AssertEq(row.buyStale, false, "the buy side is not")
		end)
	end)

	Test("Arbitrage row: the sell age is the lowest's age even when the sell price is the typical", function()
		WithQuotes({
			neutral = { [KEY] = { lowest = 6000, lowestAgeSec = 600, lowestStale = false } },
			horde = { [KEY] = { lowest = 9000, typical = 8000, lowestAgeSec = 7200, lowestStale = false, typicalAgeSec = 60 } },
		}, function()
			local row = Model.BuildRow(KEY, "neutral", "horde")
			AssertEq(row.sellSource, "typical", "the typical price is the sell price here")
			AssertEq(row.sellAgeSec, 7200, "the destination lowest's age, not the typical's")
			AssertEq(row.ageSec, 7200, "the older of the buy 600 s and the sell 7200 s")
			AssertEq(row.sellStale, false, "a typical sell price is not stale")
		end)
	end)

	-- Build job -----------------------------------------------------------------------------------------------------

	-- Runs fn with the item keys of a house stubbed (the keys of other houses are empty).
	local function WithKeys(house, keys, fn)
		Swap(PE, "GetHouseItemKeys", function(h)
			if h == house then
				return keys
			end
			return {}
		end, fn)
	end

	Test("Arbitrage build (offline, synchronous): keeps the rows with profit above 0 and calls onDone once", function()
		WithKeys("neutral", { "i:1", "i:2", "i:3" }, function()
			WithQuotes({
				neutral = { ["i:1"] = { lowest = 1000, lowestAgeSec = 600 }, ["i:2"] = { lowest = 1000, lowestAgeSec = 600 }, ["i:3"] = { lowest = 1000, lowestAgeSec = 600 } },
				horde = {
					["i:1"] = { lowest = 1500, lowestAgeSec = 600 },
					["i:2"] = { lowest = 1000, lowestAgeSec = 600 },
					["i:3"] = { lowest = 1400, lowestAgeSec = 600 },
				},
			}, function()
				local calls, got, failure = 0, nil, "unset"
				local job = Model.StartBuild("neutral", "horde", function(rows, err)
					calls = calls + 1
					got = rows
					failure = err
				end)
				AssertEq(calls, 1, "onDone once, at once without the client timer")
				AssertEq(#got, 2, "item 2 has no profit and is not listed")
				AssertEq(got[1].id, 1, "the first key first")
				AssertEq(got[2].id, 3, "then the third")
				AssertEq(failure, nil, "no failure")
				AssertEq(job.IsRunning(), false, "the job is done")
			end)
		end)
	end)

	Test("Arbitrage build (offline): more than one chunk of keys keeps every profitable row", function()
		local keys = {}
		for i = 1, 650 do
			keys[i] = "i:" .. (100000 + i)
		end
		WithKeys("neutral", keys, function()
			Swap(PE, "GetHouseQuote", function(_, house)
				if house == "neutral" then
					return { lowest = 1000, lowestAgeSec = 600 }
				end
				return { lowest = 1500, lowestAgeSec = 600 }
			end, function()
				local calls, got = 0, nil
				Model.StartBuild("neutral", "horde", function(rows)
					calls = calls + 1
					got = rows
				end)
				AssertEq(calls, 1, "onDone once after the last chunk")
				AssertEq(#got, 650, "every key is profitable")
				AssertEq(got[1].id, 100001, "in key order")
			end)
		end)
	end)

	Test("Arbitrage build (timer): chunks run one per timer callback, and a new build cancels the running one", function()
		local keys = {}
		for i = 1, 700 do
			keys[i] = "i:" .. (200000 + i)
		end
		local pending = {}
		Swap(_G, "C_Timer", { After = function(_, fn) pending[#pending + 1] = fn end }, function()
			WithKeys("neutral", keys, function()
				Swap(PE, "GetHouseQuote", function(_, house)
					if house == "neutral" then
						return { lowest = 1000, lowestAgeSec = 600 }
					end
					return { lowest = 1500, lowestAgeSec = 600 }
				end, function()
					local function Drain()
						while #pending > 0 do
							local fn = table.remove(pending, 1)
							fn()
						end
					end
					local cancelledCalls, lastCalls, lastRows = 0, 0, nil
					local first = Model.StartBuild("neutral", "horde", function() cancelledCalls = cancelledCalls + 1 end)
					AssertEq(#pending, 1, "the first chunk is scheduled, not run")
					AssertEq(first.IsRunning(), true, "the first build runs")
					first.Cancel()
					AssertEq(first.IsRunning(), false, "cancelled: no longer running")
					Drain()
					AssertEq(cancelledCalls, 0, "a cancelled build never calls onDone")

					local second = Model.StartBuild("neutral", "horde", function() cancelledCalls = cancelledCalls + 1 end)
					local third = Model.StartBuild("neutral", "horde", function(rows)
						lastCalls = lastCalls + 1
						lastRows = rows
					end)
					AssertEq(second.IsRunning(), false, "a new build cancels the running one")
					AssertEq(third.IsRunning(), true, "the new build runs")
					Drain()
					AssertEq(cancelledCalls, 0, "the replaced build never calls onDone")
					AssertEq(lastCalls, 1, "the new build calls onDone once")
					AssertEq(#lastRows, 700, "every key is profitable, in three chunks")
					AssertEq(third.IsRunning(), false, "the new build is done")
				end)
			end)
		end)
	end)

	Test("Arbitrage build: a row is listed only when both prices are at most 10 h old; a day-only or dated-by-day price is not current", function()
		WithKeys("neutral", { "i:1", "i:2", "i:3", "i:4", "i:5" }, function()
			WithQuotes({
				neutral = {
					["i:1"] = { lowest = 1000, lowestAgeSec = 3600 },
					["i:2"] = { lowest = 1000, lowestAgeSec = 3600 },
					["i:3"] = { lowest = 1000, lowestAgeSec = 3600 },
					["i:4"] = { lowest = 1000, lowestAgeSec = nil, lowestAgeDays = 0 },
					["i:5"] = { lowest = 1000, lowestAgeSec = 2 * 3600 + 59 * 60 },
				},
				horde = {
					["i:1"] = { lowest = 3000, lowestAgeSec = 2 * 3600 + 59 * 60 },
					["i:2"] = { lowest = 3000, lowestAgeSec = 11 * 3600 },
					["i:3"] = { lowest = 3000, lowestAgeSec = 10 * 3600 + 60 },
					["i:4"] = { lowest = 3000, lowestAgeSec = nil, lowestAgeDays = 0 },
					["i:5"] = { lowest = 3000, lowestAgeSec = 2 * 3600 + 59 * 60 },
				},
			}, function()
				local got = nil
				Model.StartBuild("neutral", "horde", function(rows) got = rows end)
				AssertEq(#got, 2, "only items 1 and 5 have both prices within 10 h, as current listings")
				AssertEq(got[1].id, 1, "item 1: 1 h buy, 2 h 59 min sell lowest")
				AssertEq(got[2].id, 5, "item 5: 2 h 59 min on both sides")
				AssertEq(got[1].ageSec, 2 * 3600 + 59 * 60, "the row's age is the older price")
			end)
		end)
		WithKeys("neutral", { "i:1" }, function()
			WithQuotes({
				neutral = { ["i:1"] = { lowest = 1000, lowestAgeSec = 600 } },
				horde = { ["i:1"] = { lowest = 3000, lowestAgeSec = 10 * 3600 + 1 } },
			}, function()
				local got = nil
				Model.StartBuild("neutral", "horde", function(rows) got = rows end)
				AssertEq(#got, 0, "a sell lowest 10 h 00 min 01 s old hides the row: the list is empty")
			end)
		end)
	end)

	Test("Arbitrage build: a failing read ends the build with its error and the rows built so far", function()
		WithKeys("neutral", { "i:1", "i:2" }, function()
			Swap(PE, "GetHouseQuote", function(itemKey)
				if itemKey == "i:2" then
					error("quote boom")
				end
				return itemKey == "i:1" and { lowest = 1000 } or nil
			end, function()
				local got, failure = nil, nil
				local job = Model.StartBuild("neutral", "horde", function(rows, err)
					got = rows
					failure = err
				end)
				AssertTrue(failure ~= nil and failure:find("quote boom", 1, true) ~= nil, "the failure text is passed on")
				AssertEq(#got, 0, "item 1 has no sell price, so no row was built")
				AssertEq(job.IsRunning(), false, "the failed build is no longer running")
			end)
			Agio.ClearLog()
		end)
	end)

	Test("Arbitrage build: nothing is written to the saved data, and the real houses file gives the row", function()
		local saved = Agio.db
		Agio.db = {}
		local ns = _G.TestAddonNs
		local function Iso(day)
			return os.date("!%Y-%m-%d", day * 86400)
		end
		local COLS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }
		local HOUR = math.floor(NOW / 3600) - 1 -- one hour before the clock
		local books = {
			schema = "agio_vault.pricebook_houses",
			schema_version = 1,
			region = "us",
			ruleset = "normal",
			houses = {
				neutral = { as_of_date = Iso(TODAY - 1), columns = COLS, data = {
					[ITEM] = { 6000, 7000, 0, 0, 0, TODAY - 1, 0, HOUR },
					[OTHER] = { 2000, 3000, 0, 0, 0, TODAY - 1, 0, HOUR },
				} },
				horde = { as_of_date = Iso(TODAY - 1), columns = COLS, data = {
					[ITEM] = { 9000, 10000, 0, 0, 0, TODAY - 1, 0, HOUR },
				} },
			},
		}
		Swap(Bridge, "GetActiveRegionRuleset", function() return "us.normal" end, function()
			Swap(ns, "PricebookHouses", books, function()
				Swap(Agio.Characters, "GetCurrent", function() return { faction = "Horde" } end, function()
					Swap(_G, "time", function() return NOW end, function()
						local got = nil
						-- The saved data before and after the build must be identical (a deterministic dump of its content).
						-- The stores exist before the read: a read may create only the empty containers it needs, nothing else.
						Agio.db.houseLatest = Agio.db.houseLatest or {}
						Agio.db.latestPrices = Agio.db.latestPrices or { items = {} }
						local before = Dump(Agio.db)
						Model.StartBuild("neutral", "horde", function(rows)
							got = rows
						end)
						AssertEq(Dump(Agio.db), before, "nothing is written")
						AssertTrue(got ~= nil and #got == 1, "one row: the item the faction house also sells")
						local row = got[1]
						AssertEq(row.id, ITEM, "the item")
						AssertEq(row.buy, 6000, "buy at the neutral lowest of the file")
						AssertEq(row.sell, 9000, "sell at the horde lowest: the lower of its lowest and typical, both one hour old")
						AssertEq(row.net, 8550, "net after the 5 % cut of the faction house")
						AssertEq(row.profit, 2550, "profit")
						AssertTrue(Near(row.margin, 2550 / 6000), "margin")
						AssertEq(row.stale, false, "the file rows are an hour old: not stale")
						AssertEq(row.buyAgeSec, 3600, "the buy price is exact at its hour")
						AssertEq(row.sellAgeSec, 3600, "the sell price too")
						AssertEq(row.ageSec, 3600, "the row's age is the older of the two")
					end)
				end)
			end)
		end)
		Agio.db = saved
	end)

	-- Filter, sort, update ------------------------------------------------------------------------------------------

	local function Row(id, fields)
		local row = { id = id, key = "i:" .. id }
		for k, v in pairs(fields or {}) do
			row[k] = v
		end
		return row
	end

	Test("Arbitrage filter: with sales keeps the rows selling units; a new array, the input is not changed", function()
		local rows = {
			Row(1, { salesPerDay = 0 }),
			Row(2, {}),
			Row(3, { salesPerDay = 5 }),
			Row(4, { salesPerDay = 2.5 }),
		}
		local out = Model.Filter(rows, { withSales = true })
		AssertEq(#out, 2, "two rows sell")
		AssertEq(out[1].id, 3, "the first seller")
		AssertEq(out[2].id, 4, "the second seller")
		AssertEq(#rows, 4, "the input keeps its rows")
		AssertTrue(out ~= rows, "a new array")
		AssertEq(#Model.Filter(rows, nil), 4, "without the filter every row is kept")
		AssertEq(#Model.Filter(rows, {}), 4, "withSales off keeps every row")
	end)

	Test("Arbitrage filter: the search uses Agio.ItemMatch (parts on ;, case and accents folded)", function()
		local rows = {
			Row(1, { name = "Paño de lino" }),
			Row(2, { name = "Mineral de hierro" }),
			Row(3, { name = "Seda de lino" }),
		}
		local out = Model.Filter(rows, { query = "seda; PANO", nameOf = function(r) return r.name end })
		AssertEq(#out, 2, "both parts match one item each")
		AssertEq(out[1].id, 1, "the first matching item")
		AssertEq(out[2].id, 3, "the second matching item")
		AssertEq(#Model.Filter(rows, { query = "  ; ", nameOf = function(r) return r.name end }), 3,
			"a query of empty parts keeps every row")
		AssertEq(#Model.Filter(rows, { query = "zzz", nameOf = function(r) return r.name end }), 0,
			"a query that matches no name drops every row")
	end)

	-- Stubs Agio.ItemCatalog.Get as the catalog answers it: the stored records, and nil for an unknown id, which is requested
	-- (Prioritize, recorded in `requested`). Runs fn(requested).
	local function WithRecords(records, fn)
		local requested = {}
		Swap(Agio.ItemCatalog, "Prioritize", function(id)
			requested[#requested + 1] = tonumber(id)
			return true
		end, function()
			Swap(Agio.ItemCatalog, "Get", function(source)
				local id = tonumber(source)
				local rec = records[id]
				if rec == nil then
					Agio.ItemCatalog.Prioritize(id)
				end
				return rec
			end, function()
				fn(requested)
			end)
		end)
	end

	Test("Arbitrage filter: kind components is Trade Goods (class 7) even when not stackable; equipment is weapons and armor (2, 4); others is every other class; an unknown record is in no tab and is requested", function()
		local rows = { Row(1, {}), Row(2, {}), Row(3, {}), Row(4, {}), Row(5, {}) }
		local records = {
			[1] = { classID = 7, maxStack = 1 },   -- a non-stackable Trade Good: components
			[2] = { classID = 2, maxStack = 1 },   -- a weapon: equipment
			[3] = { classID = 4, maxStack = 1 },   -- armor: equipment
			[4] = { classID = 0, maxStack = 20 },  -- a stackable item that is not a Trade Good: others
			-- item 5: the record is not known yet
		}
		WithRecords(records, function(requested)
			local comp = Model.Filter(rows, { kind = "components" })
			AssertEq(#comp, 1, "one Trade Good")
			AssertEq(comp[1].id, 1, "the non-stackable Trade Good is components")
			local equip = Model.Filter(rows, { kind = "equipment" })
			AssertEq(#equip, 2, "a weapon and an armor piece")
			AssertEq(equip[1].id, 2, "the weapon")
			AssertEq(equip[2].id, 3, "the armor")
			local others = Model.Filter(rows, { kind = "others" })
			AssertEq(#others, 1, "only the stackable non-trade item is others")
			AssertEq(others[1].id, 4, "item 4 is others")
			for _, tab in ipairs({ comp, equip, others }) do
				for _, row in ipairs(tab) do
					AssertTrue(row.id ~= 5, "the unknown item is in no tab")
				end
			end
			AssertTrue(#requested > 0 and requested[1] == 5, "the item with an unknown record is requested")
			AssertEq(#Model.Filter(rows, { kind = "all" }), 5, "an unknown kind keeps every row")
			AssertEq(#Model.Filter(rows, { kind = nil }), 5, "no kind keeps every row")
			local sold = {
				Row(1, { salesPerDay = 3 }),
				Row(2, { salesPerDay = 3 }),
				Row(3, { salesPerDay = 0 }),
			}
			local both = Model.Filter(sold, { kind = "equipment", withSales = true })
			AssertEq(#both, 1, "equipment and with sales together: item 2 only")
			AssertEq(both[1].id, 2, "item 2 is equipment and sells")
		end)
	end)

	Test("Arbitrage filter: ignored items are left out by default; showHidden keeps only the ignored rows; the set is the account's (Agio.Deals.Hidden.Hide)", function()
		local rows = { Row(990031, {}), Row(990032, {}) }
		local ok, err = pcall(function()
			Agio.db.dealsHiddenItems = nil
			Agio.Deals.Hidden.Hide(990031, "Ignorado")
			local shown = Model.Filter(rows, {})
			AssertEq(#shown, 1, "the ignored row is left out")
			AssertEq(shown[1].id, 990032, "the other row is listed")
			local ignored = Model.Filter(rows, { showHidden = true })
			AssertEq(#ignored, 1, "the ignored view keeps only the ignored row")
			AssertEq(ignored[1].id, 990031, "the ignored item")
			Agio.db.dealsHiddenItems = nil
			AssertEq(#Model.Filter(rows, {}), 2, "restored: both rows listed")
			AssertEq(#Model.Filter(rows, { showHidden = true }), 0, "restored: the ignored view is empty")
		end)
		Agio.db.dealsHiddenItems = nil
		if not ok then error(err, 0) end
	end)

	Test("Arbitrage hidden items: Hide, IsHidden, GetHidden and Unhide keep the set in dealsHiddenItems (account-wide)", function()
		local Hidden = Agio.Deals.Hidden
		local savedDb, savedAgioDb = _G.AgioDB, Agio.db
		local ok, err = pcall(function()
			_G.AgioDB = nil
			Agio.db = nil
			Agio.Config.Init()

			AssertEq(Hidden.IsHidden(990021), false, "not ignored initially")
			AssertEq(#Hidden.GetHidden(), 0, "empty ignored list initially")

			AssertEq(Hidden.Hide(990021, "Hierro"), true, "Hide succeeds")
			AssertEq(Hidden.Hide(990022, "Cobre"), true, "a second hide succeeds")
			AssertEq(Hidden.Hide(nil, "Sin id"), false, "an item without an id is not ignored")
			AssertEq(Agio.db.dealsHiddenItems[990021].name, "Hierro", "the entry is stored in the account under dealsHiddenItems")
			AssertEq(Hidden.IsHidden(990021), true, "990021 is ignored")
			AssertEq(#Hidden.GetHidden(), 2, "2 ignored items listed")

			AssertEq(Hidden.Unhide(990021), true, "Unhide removes 990021")
			AssertEq(Hidden.IsHidden(990021), false, "990021 no longer ignored")
			AssertEq(Hidden.Unhide(990021), false, "Unhide returns false when not ignored")
			AssertEq(Hidden.Unhide(990022), true, "Unhide removes 990022")
			AssertEq(#Hidden.GetHidden(), 0, "empty after the last restore")

			AssertEq(Agio.ConfigSchema.BY_KEY.dealsHiddenItems.page, Agio.Enums.ConfigPage.STATE, "the ignored list is state")
			AssertEq(Agio.ConfigSchema.BY_KEY.dealsHiddenItems.kind, Agio.ConfigSchema.BY_KEY.ahHiddenSellItems.kind,
				"the ignored list is a table like the other hidden lists")

			AssertEq(Agio.Config.HideArbItem, nil, "the core no longer names the arbitrage set")
			local probe = Agio.Config.HiddenItemSet("hiddenProbeField", "probe")
			AssertEq(probe.Hide(990023, "Sonda"), true, "a set bound to its own field hides an item")
			AssertEq(Agio.db.hiddenProbeField[990023].name, "Sonda", "the set writes its own field only")
			AssertEq(Hidden.IsHidden(990023), false, "the arbitrage set does not see another field's item")
			AssertEq(#Hidden.GetHidden(), 0, "the arbitrage set stays empty")
			AssertEq(probe.Unhide(990023), true, "the probe set restores its item")
			Agio.db.hiddenProbeField = nil
		end)
		_G.AgioDB, Agio.db = savedDb, savedAgioDb
		if not ok then error(err, 0) end
	end)

	Test("Arbitrage sort: by profit, largest first, nil values last, ties by item id ascending; in place", function()
		local rows = {
			Row(3, { profit = 100 }),
			Row(2, { profit = 500 }),
			Row(1, { profit = 100 }),
			Row(9, {}),
		}
		local same = Model.Sort(rows, "profit", true)
		AssertTrue(same == rows, "the same array")
		AssertEq(rows[1].id, 2, "the largest profit first")
		AssertEq(rows[2].id, 1, "a tie: the lower id first")
		AssertEq(rows[3].id, 3, "then the other tie")
		AssertEq(rows[4].id, 9, "no profit last")
	end)

	Test("Arbitrage sort: sales, both directions keep the nil values last and the ties by id", function()
		local function Ids(rows)
			local out = {}
			for i = 1, #rows do
				out[i] = rows[i].id
			end
			return table.concat(out, ",")
		end
		local rows = { Row(5, {}), Row(2, { salesPerDay = 10 }), Row(9, { salesPerDay = 10 }), Row(1, { salesPerDay = 3 }) }
		Model.Sort(rows, "sales", true)
		AssertEq(Ids(rows), "2,9,1,5", "descending: 10 (2), 10 (9), 3 (1), nil (5) last")
		Model.Sort(rows, "sales", false)
		AssertEq(Ids(rows), "1,2,9,5", "ascending: 3 (1), 10 (2), 10 (9), nil (5) last")
	end)

	Test("Arbitrage sort: by name with the catalog name, folded for case and accents, nil names last", function()
		local names = { [1] = "Zeta", [2] = "alfa", [3] = "Ámbar" }
		local rows = { Row(1), Row(2), Row(3), Row(4) }
		Model.Sort(rows, "name", false, function(row)
			return names[row.id]
		end)
		AssertEq(rows[1].id, 2, "alfa")
		AssertEq(rows[2].id, 3, "Ámbar folds to ambar, after alfa")
		AssertEq(rows[3].id, 1, "Zeta")
		AssertEq(rows[4].id, 4, "no name last")
	end)

	Test("Arbitrage sort: by age in seconds, the oldest first, no age last; unknown fields sort by profit", function()
		local rows = {
			Row(1, { ageSec = 600 }),
			Row(2, { ageSec = 2 * 86400 }),
			Row(3, { ageSec = 7200 }),
			Row(4, {}),
		}
		Model.Sort(rows, "age", true)
		AssertEq(rows[1].id, 2, "two days is the oldest")
		AssertEq(rows[2].id, 3, "then 7200 s")
		AssertEq(rows[3].id, 1, "then 600 s")
		AssertEq(rows[4].id, 4, "no age last")
		local byProfit = { Row(1, { profit = 5 }), Row(2, { profit = 50 }) }
		Model.Sort(byProfit, "nonsense", true)
		AssertEq(byProfit[1].id, 2, "an unknown field sorts by profit")
	end)

	Test("Arbitrage update: changed keys are recomputed, a row that stops being profitable is removed, new ones are added", function()
		local from, to = "neutral", "horde"
		local rows = {
			Row(1, { profit = 100, buy = 1000 }),
			Row(2, { profit = 50, buy = 1000 }),
			Row(4, { profit = 70, buy = 1000 }),
		}
		WithQuotes({
			neutral = {
				["i:1"] = { lowest = 1000, lowestAgeSec = 600 }, ["i:2"] = { lowest = 1000, lowestAgeSec = 600 },
				["i:3"] = { lowest = 1000, lowestAgeSec = 600 }, ["i:4"] = { lowest = 1000, lowestAgeSec = 600 },
			},
			horde = {
				["i:1"] = { lowest = 1000, lowestAgeSec = 600 },     -- profit below 0 now: removed
				["i:2"] = { lowest = 1500, lowestAgeSec = 600 },     -- profit 425 now: updated
				["i:3"] = { lowest = 1200, lowestAgeSec = 600 },     -- new, profit 1200 - 60 - 1000 = 140 > 0: added
			},
		}, function()
			local out = Model.UpdateKeys(rows, { "i:1", "i:2", "i:3", "i:3" }, from, to)
			AssertTrue(out == rows, "the same array")
			local seen = {}
			for i = 1, #out do
				seen[out[i].id] = out[i]
			end
			AssertEq(seen[1], nil, "item 1 was removed")
			AssertEq(#out, 3, "items 2, 3 and 4 remain")
			AssertEq(seen[2].profit, 1500 - 75 - 1000, "item 2 is recomputed")
			AssertTrue(seen[3] ~= nil and seen[3].profit > 0, "item 3 is added once")
			AssertEq(seen[4].profit, 70, "item 4 is not in the keys: it stays as it was")
			AssertEq(Model.UpdateKeys(rows, nil, from, to), rows, "nil keys: no change")
		end)
	end)

	Test("Arbitrage rule: a row whose prices are 9 h old is listed, one whose price is 11 h old is not", function()
		AssertEq(Model.MAX_AGE_SEC, 10 * 3600, "the limit is 10 hours")
		WithQuotes({
			neutral = { [KEY] = { lowest = 1000, lowestAgeSec = 9 * 3600 } },
			horde = { [KEY] = { lowest = 3000, lowestAgeSec = 9 * 3600 } },
		}, function()
			AssertTrue(Model.BuildRow(KEY, "neutral", "horde") ~= nil, "9 h on both sides: the row is listed")
		end)
		WithQuotes({
			neutral = { [KEY] = { lowest = 1000, lowestAgeSec = 11 * 3600 } },
			horde = { [KEY] = { lowest = 3000, lowestAgeSec = 9 * 3600 } },
		}, function()
			AssertEq(Model.BuildRow(KEY, "neutral", "horde"), nil, "11 h on the buy side: no row")
		end)
	end)

	Test("Arbitrage update: an item found with no offers leaves the list on the buy and on the sell side, own and neutral house alike, and comes back with a later price", function()
		-- Both directions: neutral -> faction house and faction house -> neutral. The house that has no offers is either side.
		local directions = { { "neutral", "horde" }, { "horde", "neutral" } }
		for _, dir in ipairs(directions) do
			local from, to = dir[1], dir[2]
			local function Quotes(absentHouse)
				local q = {}
				q[from] = { [KEY] = { lowest = 1000, lowestAgeSec = 600, noListings = absentHouse == from } }
				q[to] = { [KEY] = { lowest = 3000, lowestAgeSec = 600, noListings = absentHouse == to } }
				return q
			end
			for _, absentHouse in ipairs({ from, to }) do
				local rows = { Row(990011, { profit = 1500, buy = 1000 }) }
				WithQuotes(Quotes(absentHouse), function()
					Model.UpdateKeys(rows, { KEY }, from, to)
					AssertEq(#rows, 0, from .. " -> " .. to .. ": no offers in " .. absentHouse .. " removes the row")
				end)
				WithQuotes(Quotes(nil), function()
					Model.UpdateKeys(rows, { KEY }, from, to)
					AssertEq(#rows, 1, from .. " -> " .. to .. ": a later price of " .. absentHouse .. " brings it back")
				end)
			end
		end
	end)

	-- Availability --------------------------------------------------------------------------------------------------

	Test("Arbitrage availability: a direction is ready when both of its houses have prices, with or without Agio Sync", function()
		local avail = { connected = true, houses = { neutral = true, horde = true, alliance = false }, stale = false }
		Swap(PE, "GetHousesAvailability", function() return avail end, function()
			AssertTrue(Model.Availability() == avail, "a passthrough of the price engine")
			-- Agio Sync present (a running app, synced now): the houses of the file decide.
			_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
			AssertEq(Model.SyncPresent(), true, "Agio Sync is present")
			AssertEq(Model.DirectionReady({ from = "neutral", to = "horde" }), true, "present with both houses")
			AssertEq(Model.DirectionReady({ from = "neutral", to = "alliance" }), false, "the alliance house has no price")
			AssertEq(Model.DirectionReady(nil, avail), false, "no direction")
			_G.TestAddonNs.PricebookClientStatus = nil
			AssertEq(Model.SyncPresent(), false, "Agio Sync is absent without a status")
			AssertEq(Model.DirectionReady({ from = "neutral", to = "horde" }, avail), true, "the houses decide, not Agio Sync")
		end)
	end)

	-- Texts ---------------------------------------------------------------------------------------------------------

	Test("Arbitrage texts: every key has a Spanish and an English text, and the Spanish one has no voseo", function()
		local keys = {
			"title", "dir_neutral_to_own", "dir_own_to_neutral", "house_horde", "house_alliance", "house_neutral",
			"col_item", "col_buy", "col_sell", "col_net", "col_profit", "col_margin", "col_sales", "col_age",
			"kind_components", "kind_equipment", "kind_others", "ignored_count", "empty_ignored", "btn_ignore", "btn_restore",
			"footer_deposit", "empty_rows", "empty_no_prices", "warn_stale_file", "loading_name",
			"building", "toast_open_ah", "window_missing", "age_now", "age_minutes", "age_hours", "age_days",
			"tip_sell_lowest", "tip_sell_typical", "tip_stale",
		}
		local voseo = { "podés", "elegí", "tenés", "querés", "sabés", "escribí", "abrí", "hacé", "sos " }
		local saved = _G.GetLocale
		local ok, err = pcall(function()
			for i = 1, #keys do
				_G.GetLocale = function() return "esES" end
				local es = Strings.T(keys[i], 3, 3)
				AssertTrue(es ~= keys[i], "a Spanish text: " .. keys[i])
				for v = 1, #voseo do
					AssertTrue(es:find(voseo[v], 1, true) == nil, "no voseo in " .. keys[i])
				end
				_G.GetLocale = function() return "enUS" end
				local en = Strings.T(keys[i], 3, 3)
				AssertTrue(en ~= keys[i], "an English text: " .. keys[i])
			end
		end)
		_G.GetLocale = saved
		if not ok then
			error(err, 0)
		end
	end)

	Test("Arbitrage texts: without both houses' prices the empty state asks for a Full Scan in both houses, in Spanish and English", function()
		local saved = _G.GetLocale
		local ok, err = pcall(function()
			_G.GetLocale = function() return "esES" end
			AssertEq(Strings.T("empty_no_prices"), "Haz un Full Scan en las dos casas para comparar sus precios.", "es empty state")
			_G.GetLocale = function() return "enUS" end
			AssertEq(Strings.T("empty_no_prices"), "Run a Full Scan in both auction houses to compare their prices.", "en empty state")
		end)
		_G.GetLocale = saved
		if not ok then
			error(err, 0)
		end
	end)

	Test("Arbitrage texts: the direction label, the house names and the age text follow the client language", function()
		local saved = _G.GetLocale
		local ok, err = pcall(function()
			_G.GetLocale = function() return "esES" end
			AssertEq(Strings.DirectionLabel({ key = "neutral_to_own", from = "neutral", to = "horde" }), "Blackwater " .. Strings.ARROW .. " Horda", "es direction")
			AssertEq(Strings.DirectionLabel({ key = "own_to_neutral", from = "alliance", to = "neutral" }), "Alianza " .. Strings.ARROW .. " Blackwater", "es direction back")
			_G.GetLocale = function() return "enUS" end
			AssertEq(Strings.DirectionLabel({ key = "neutral_to_own", from = "neutral", to = "horde" }), "Blackwater " .. Strings.ARROW .. " Horde", "en direction")
			AssertEq(Strings.DirectionLabel({ key = "nope", from = "neutral", to = "horde" }), nil, "an unknown direction has no label")
		end)
		_G.GetLocale = saved
		if not ok then
			error(err, 0)
		end
		AssertEq(Strings.DirectionLabel(nil), nil, "no direction, no label")
		AssertEq(Strings.AgeText(30), Strings.T("age_now"), "under a minute is now")
		AssertEq(Strings.AgeText(600), Strings.T("age_minutes", 10), "ten minutes")
		AssertEq(Strings.AgeText(7200), Strings.T("age_hours", 2), "two hours")
		AssertEq(Strings.AgeText(3 * 86400 + 5), Strings.T("age_days", 3), "three days, from seconds")
		AssertEq(Strings.AgeText(nil), nil, "no age")
		-- The age column shows the bare amount, with no "ago" word.
		local savedLocale = _G.GetLocale
		_G.GetLocale = function() return "esES" end
		local okEs, errEs = pcall(function()
			AssertEq(Strings.AgeText(600), "10 min", "es: ten minutes, no hace")
			AssertEq(Strings.AgeText(7200), "2 hrs", "es: two hours, no hace")
		end)
		_G.GetLocale = savedLocale
		if not okEs then
			error(errEs, 0)
		end
	end)

	-- Entry points --------------------------------------------------------------------------------------------------

	Test("Deals entry: /agio deals is the only command and toggles the window and prints nothing", function()
		local toggles = 0
		local fake = {
			Toggle = function() toggles = toggles + 1 end,
			IsShown = function() return false end,
		}
		Swap(Agio.UI, "DealsWindow", fake, function()
			local handler = Agio.moduleSlashCommands["deals"]
			AssertTrue(type(handler) == "function", "the command arb is registered")
			AssertEq(handler(""), nil, "arb prints nothing")
			AssertEq(toggles, 1, "arb toggles the window once")
			AssertEq(Agio.moduleSlashCommands["arbitraje"], nil, "the alias arbitraje is removed")
			AssertEq(Agio.moduleSlashCommands["arb"], nil, "the old alias arb is removed")
		end)
	end)

	Test("Arbitrage entry: without the window the command gives an error toast, never chat", function()
		local toasts = {}
		Swap(Agio.UI, "DealsWindow", nil, function()
			Swap(Agio.Kit, "Notify", function(message, kind)
				toasts[#toasts + 1] = { message = message, kind = kind }
			end, function()
				AssertEq(Agio.moduleSlashCommands["deals"](""), nil, "no chat output")
			end)
		end)
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].kind, "error", "an error toast")
		AssertEq(toasts[1].message, Strings.T("window_missing"), "the window_missing text")
	end)

	
	Test("Arbitrage current rows: both prices need an exact age of 10 h or less; a day-only or missing time is not current", function()
		AssertEq(Model.MAX_AGE_SEC, 10 * 3600, "the limit is 10 hours")
		AssertEq(Model.IsCurrent({ buyAgeSec = 2 * 3600 + 59 * 60, sellAgeSec = 2 * 3600 + 59 * 60 }), true, "2 h 59 min on both sides is current")
		AssertEq(Model.IsCurrent({ buyAgeSec = 10 * 3600, sellAgeSec = 600 }), true, "exactly 10 h is current")
		AssertEq(Model.IsCurrent({ buyAgeSec = 3600, sellAgeSec = 10 * 3600 + 1 }), false, "a sell price 10 h 00 min 01 s old hides the row")
		AssertEq(Model.IsCurrent({ buyAgeSec = 10 * 3600 + 1, sellAgeSec = 600 }), false, "a buy price 10 h 00 min 01 s old hides the row")
		AssertEq(Model.IsCurrent({ buyAgeSec = 600, sellAgeSec = 11 * 3600 }), false, "a sell price 11 h old hides the row")
		AssertEq(Model.IsCurrent({ buyAgeSec = nil, sellAgeSec = 600 }), false, "a buy price with only a day is not current")
		AssertEq(Model.IsCurrent({ buyAgeSec = 600, sellAgeSec = nil }), false, "a sell price with only a day is not current")
		AssertEq(Model.IsCurrent({ ageSec = 600 }), false, "the row age alone is not enough")
		AssertEq(Model.IsCurrent({}), false, "no age at all is not current")
	end)
end
