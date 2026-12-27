-- Offline tests of the price history store: the packed records round trip, the squash of the hourly records older than 8
-- days into their day's daily price (merged with the day's existing daily record), the 90-day purge, and the core working
-- without the history addon: the latest prices and the NPC prices are read from Agio.PriceLatest, and the charts
-- stay empty until the addon loads.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/history_store.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local C = Agio.HistoryCodec
	local H = Agio.History365
	local PE = Agio.PriceEngine
	assert(C and H and PE and Agio.PriceLatest, "history_store: the codec, History365, PriceEngine and PriceLatest must load first")

	local DAY = 20000
	local HOUR = DAY * 24 + 10

	Test("History codec: a record and an item string round trip, and an empty record is not written", function()
		local packed = C.Pack(14500, 16000, nil, 7, 3)
		local mn, mk, hi, qty, auc = C.Unpack(packed)
		AssertEq(mn, 14500, "lowest")
		AssertEq(mk, 16000, "typical")
		AssertEq(hi, nil, "longTerm absent")
		AssertEq(qty, 7, "units of the scan")
		AssertEq(auc, 3, "listings of the scan")

		local text = C.Encode({ [DAY] = C.Pack(1, 2, 3), [DAY - 1] = C.Pack(4, nil, nil), [DAY + 1] = "" })
		local back = C.Decode(text)
		AssertEq(C.Unpack(back[DAY]), 1, "the first record decodes")
		AssertEq(C.Unpack(back[DAY - 1]), 4, "the older record decodes too")
		AssertEq(back[DAY + 1], nil, "an empty record is not written")
		AssertEq(next(C.Decode("garbage|no-colon")), nil, "malformed entries are skipped")
	end)

	Test("History codec: hourly points older than 7 days are averaged into their day's market price", function()
		local hourA, hourB = (DAY - 13) * 24 + 1, (DAY - 13) * 24 + 5 -- two hours of one UTC day, older than the retention
		local daily = { [DAY - 13] = C.Pack(1000, 4000, nil) }
		local hourly = { [hourA] = C.PackMarket(3000), [hourB] = C.PackMarket(1000), [HOUR - 3] = C.PackMarket(900) }
		local stats = C.Retain(daily, hourly, DAY, HOUR)

		AssertEq(stats.squashedHours, 2, "the two old hours are squashed")
		AssertEq(hourly[hourA], nil, "the old hour is gone")
		AssertEq(hourly[HOUR - 3] ~= nil, true, "a recent hour stays")
		-- The day's market is the mean of the daily market (4000) and the mean of the squashed hours (2000): 3000.
		local mn, mk = C.Unpack(daily[DAY - 13])
		AssertEq(mn, 1000, "the daily minimum is kept: the squashed hours carry the market price only")
		AssertEq(mk, 3000, "the day's market is the mean of the daily market and the squashed hours")
	end)

	Test("History codec: daily records older than 90 days are dropped, the rest stay", function()
		local daily = { [DAY - 91] = C.Pack(500, nil, nil), [DAY - 90] = C.Pack(600, nil, nil), [DAY - 1] = C.Pack(700, nil, nil) }
		local stats = C.Retain(daily, {}, DAY, HOUR)
		AssertEq(stats.purgedDays, 1, "one day is past the 90-day retention")
		AssertEq(daily[DAY - 91], nil, "the day past 90 days is gone")
		AssertEq(C.Unpack(daily[DAY - 90]), 600, "the day at 90 days stays")
		AssertEq(C.Unpack(daily[DAY - 1]), 700, "the recent day stays")
	end)

	Test("Core without the history addon: the latest prices and NPC prices work; the charts stay empty", function()
		local realHistory = Agio.History365
		local realStore = rawget(_G, "AgioHistoryStore")
		local realLatest = Agio.db and Agio.db.latestPrices
		local item = "i:7771"
		-- The core's latest record of the item, written while the addon is loaded (as the addon does on every change).
		Agio.PriceLatest.Put(Agio.MarketProvider.GetActiveSeriesId(), item, {
			day = DAY, lowest = 1234, typical = 1300, longTerm = 1100, totalQty = 4, listings = 2,
		})
		Agio.History365 = nil
		_G.AgioHistoryStore = nil
		local ok, err = pcall(function()
			local pe = PE.GetPrice(item, DAY)
			AssertEq(pe.lowest, 1234, "the minimum is the latest price, with no addon")
			AssertEq(pe.typical, 1300, "the market is the latest price, with no addon")
			AssertEq(pe.quantity, 4, "the units of the latest scan")
			AssertEq(PE.GetDemand(item), nil, "the core keeps no demand: units sold per day come from the provider only")
			AssertEq(PE.FormatDemandDaily(12.5), "13/d", "the demand text is formatted by the core")
			AssertEq(#PE.GetSeries(item, "30D", DAY, HOUR), 0, "a chart without the addon is empty")
			AssertEq(Agio.HistoryStore.IsLoaded(), false, "the addon is not loaded")
		end)
		Agio.History365 = realHistory
		_G.AgioHistoryStore = realStore
		if Agio.db then
			Agio.db.latestPrices = realLatest
		end
		if not ok then
			error(err, 0)
		end
	end)

end
