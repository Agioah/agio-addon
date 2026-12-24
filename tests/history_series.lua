-- Offline tests for the per-series price history: the store layout prices[series][item] and hourly[series][item] (one packed
-- string per item) never mixes two series; an unresolved series records and reads nothing; a buffered hourly reading lands in
-- the series it was taken in; the purge runs per series. The core's
-- latest prices (Agio.PriceLatest) hold the active series only. The active series is driven by Agio.TestSeriesId (tests/run.lua).
-- Nothing is estimated: a stored value is a real reading.
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local H = Agio.History365
local PE = Agio.PriceEngine
assert(H and H.FlushHourly and PE, "history_series: History365 and PriceEngine must load first")

local HORDE = "us.normal.horde"
local ALLIANCE = "us.normal.alliance"

-- Runs fn with the active series set to `series` (nil = unresolved), then restores the test series.
local function InSeries(series, fn)
	local previous = Agio.TestSeriesId
	Agio.TestSeriesId = series
	local ok, err = pcall(fn)
	Agio.TestSeriesId = previous
	if not ok then
		error(err, 0)
	end
end

local function Fresh()
	_G.AgioHistoryStore = nil
	Agio.historyDB = nil
	H.ResetLRU()
end

-- Any read runs EnsureDB (which creates the store). The horde series is used only for that read.
local function Db()
	InSeries(HORDE, function()
		H.GetSeries("i:0", "7D", H.TodayKey(), H.HourKey())
	end)
	return Agio.historyDB
end

-- Runs fn with no provider prices, then restores them. The adapter stays: it names the series.
local function WithoutProvider(fn)
	local adapter = Agio.MarketProvider
	local getPrices, getStats = adapter.GetItemPrices, adapter.GetStats
	adapter.GetItemPrices = function() return nil end
	adapter.GetStats = function() return nil end
	local ok, err = pcall(fn)
	adapter.GetItemPrices, adapter.GetStats = getPrices, getStats
	if not ok then
		error(err, 0)
	end
end

-- Captures the log entries of one level written while fn runs (Agio.Log is restored afterwards).
local function CaptureLogs(level, fn)
	local realLog = Agio.Log
	local seen = {}
	Agio.Log = function(lvl, mod, evt, msg, data, ...)
		if lvl == level then
			seen[#seen + 1] = { event = evt, data = data }
		end
		return realLog(lvl, mod, evt, msg, data, ...)
	end
	local ok, err = pcall(fn)
	Agio.Log = realLog
	if not ok then
		error(err, 0)
	end
	return seen
end

local function CountEvents(entries, event)
	local n = 0
	for _, e in ipairs(entries) do
		if e.event == event then
			n = n + 1
		end
	end
	return n
end

-- The lowest of the packed record of one day or hour of one item in one series (nil when absent).
local function Min(series, field, key, slot)
	local packed = (H.ReadRecords(field, series, key))[slot]
	if field == "hourly" then
		return Agio.HistoryCodec.UnpackMarket(packed) -- an hourly point holds the market price only
	end
	return (H.Unpack(packed))
end

Test("Series: the id is lower case with hyphens inside words, and nil without a resolved scope", function()
	local adapter = Agio.MarketProvider
	AssertEq(adapter.SeriesIdOf("Normal-Horde", "Forever-US"), "us.normal.horde", "Normal Horde on US")
	AssertEq(adapter.SeriesIdOf("Roleplay PvP-Alliance", "Forever-US"), "us.roleplay_pvp.alliance", "the app code roleplay_pvp")
	AssertEq(adapter.SeriesIdOf("Hardcore-Horde", "Forever-HC-US"), "us.hardcore.horde", "Hardcore region is HC-US")
	AssertEq(adapter.SeriesIdOf("PvP-Horde", "Forever-EU"), "eu.pvp.horde", "EU region")
	AssertEq(adapter.SeriesIdOf(nil, "Forever-US"), nil, "no realm, no series")
	AssertEq(adapter.SeriesIdOf("Normal-Horde", nil), nil, "no region, no series")
	AssertEq(adapter.SeriesIdOf("Normal-Horde", "Forever"), nil, "a bare Forever region is not a series")
	AssertEq(adapter.SeriesIdOf("Horde", "Forever-US"), nil, "a realm scope needs a ruleset")
end)

Test("Series: two series never mix in the store; the core latest prices hold the active series only", function()
	Fresh()
	local today, now = H.TodayKey(), H.HourKey()
	InSeries(HORDE, function()
		H.RecordSnapshot("i:7201", 1000, nil, nil, today)
		H.BufferHourly("i:7201", 1000, now - 1)
	end)
	InSeries(ALLIANCE, function()
		H.RecordSnapshot("i:7201", 2000, nil, nil, today)
		H.BufferHourly("i:7201", 2000, now - 1)
	end)
	H.FlushHourly()

	Db()
	AssertEq(Min(HORDE, "prices", "i:7201", today), 1000, "horde day stored in horde")
	AssertEq(Min(ALLIANCE, "prices", "i:7201", today), 2000, "alliance day stored in alliance")
	AssertEq(Min(HORDE, "hourly", "i:7201", now - 1), 1000, "horde hour stored in horde")
	AssertEq(Min(ALLIANCE, "hourly", "i:7201", now - 1), 2000, "alliance hour stored in alliance")

	InSeries(HORDE, function()
		AssertEq(Agio.PriceLatest.Get("i:7201").lowest, 1000, "the latest price is the horde one")
		AssertEq(H.GetSeries("i:7201", "30D", today, now)[1].lowest, 1000, "GetSeries 30D reads horde")
		AssertEq(H.GetSeries("i:7201", "1D", today, now)[23].typical, 1000, "GetSeries 1D reads horde at now-1 (slot 23 of 24)")
		WithoutProvider(function()
			AssertEq(PE.GetPrice("i:7201", today).lowest, 1000, "PriceEngine reads horde")
		end)
	end)
	InSeries(ALLIANCE, function()
		AssertEq(H.GetSeries("i:7201", "30D", today, now)[1].lowest, 2000, "GetSeries 30D reads alliance")
		AssertEq(H.GetSeries("i:7201", "1D", today, now)[23].typical, 2000, "GetSeries 1D reads alliance at now-1 (slot 23 of 24)")
		AssertEq(Agio.PriceLatest.Get("i:7201"), nil, "the core map is the horde series: nothing for alliance here")
	end)
end)

Test("Series: the decoded cache keeps one table per series and item", function()
	Fresh()
	local today = H.TodayKey()
	InSeries(HORDE, function()
		H.RecordSnapshot("i:7202", 1000, nil, nil, today)
		AssertEq(H.GetSeries("i:7202", "30D", today)[1].lowest, 1000, "horde decoded first")
	end)
	InSeries(ALLIANCE, function()
		AssertEq(#H.GetSeries("i:7202", "30D", today), 0, "alliance does not see the horde decoded table")
		H.RecordSnapshot("i:7202", 2500, nil, nil, today)
		AssertEq(H.GetSeries("i:7202", "30D", today)[1].lowest, 2500, "alliance decodes its own record")
	end)
	InSeries(HORDE, function()
		AssertEq(H.GetSeries("i:7202", "30D", today)[1].lowest, 1000, "horde still reads its own record")
	end)
end)

Test("Series: while unresolved nothing is recorded or read, and one warn says so", function()
	Fresh()
	local today, now = H.TodayKey(), H.HourKey()
	local warns = CaptureLogs("warn", function()
		InSeries(nil, function()
			H.RecordSnapshot("i:7601", 1000, 1200, nil, today)
			H.RecordScan("i:7601", 900, 3, 2, today)
			H.BufferHourly("i:7601", 800, now - 1)
			local live = _G.C_Timer
			_G.C_Timer = nil
			H.RecordLiveMin("i:7601", 700, "Test Item", 1, 1)
			_G.C_Timer = live

			AssertEq(H.FlushHourly().items, 0, "no reading was buffered")
			AssertEq(Agio.PriceLatest.Get("i:7601"), nil, "the latest price is empty")
			AssertEq(#H.GetSeries("i:7601", "1D", today, now), 0, "1D is empty")
			AssertEq(#H.GetSeries("i:7601", "7D", today, now), 0, "7D is empty")
			AssertEq(#H.GetSeries("i:7601", "30D", today, now), 0, "30D is empty")
			WithoutProvider(function()
				local pe = PE.GetPrice("i:7601", today)
				AssertEq(pe.lowest, nil, "PriceEngine has no lowest")
				AssertEq(pe.typical, nil, "PriceEngine has no market")
			end)
		end)
	end)
	AssertEq(CountEvents(warns, "series.unresolved"), 1, "one warn per session")

	local db = Db()
	AssertEq(next(db.prices), nil, "no daily record was written")
	AssertEq(next(db.hourly), nil, "no hourly record was written")
end)

Test("Series: an hourly reading taken in one series is flushed into that series after a switch", function()
	Fresh()
	local now = H.HourKey()
	InSeries(HORDE, function()
		H.BufferHourly("i:7203", 1000, now - 1)
	end)
	InSeries(ALLIANCE, function()
		H.BufferHourly("i:7203", 3000, now - 1)
		H.BufferHourly("i:7204", 4000, now - 1)
		-- The flush happens while alliance is active: the horde reading must still land in horde.
		local stored = H.FlushHourly()
		AssertEq(stored.items, 3, "three item series are stored")
	end)
	Db()
	AssertEq(Min(HORDE, "hourly", "i:7203", now - 1), 1000, "the horde reading lands in horde")
	AssertEq(Min(ALLIANCE, "hourly", "i:7203", now - 1), 3000, "the alliance reading lands in alliance")
	AssertEq(H.ReadRecords("hourly", HORDE, "i:7204")[now - 1], nil, "the alliance-only item is not in horde")
	AssertEq(Min(ALLIANCE, "hourly", "i:7204", now - 1), 4000, "and it is in alliance")
end)

Test("Series: the purge runs per series: each keeps its own recent records and drops its old ones", function()
	Fresh()
	local today, now = H.TodayKey(), H.HourKey()
	InSeries(HORDE, function()
		H.RecordSnapshot("i:7501", 1000, nil, nil, today - 400) -- past the 90 days
		H.RecordSnapshot("i:7501", 1100, nil, nil, today - 10)
		H.BufferHourly("i:7501", 900, now - 200) -- past the 8-day retention: squashed into its day
		H.BufferHourly("i:7501", 950, now - 5)
		H.FlushHourly()
	end)
	InSeries(ALLIANCE, function()
		H.RecordSnapshot("i:7501", 2000, nil, nil, today - 400)
		H.RecordSnapshot("i:7501", 2100, nil, nil, today - 10)
		H.BufferHourly("i:7501", 1900, now - 200)
		H.BufferHourly("i:7501", 1950, now - 5)
		H.FlushHourly()
	end)

	-- The flush of each series already applied the retention to its own item: nothing is left for the purge.
	local removed = H.PurgeOld(today, true, now)
	AssertEq(removed, 0, "the flush already squashed and dropped the old records of each series")

	Db()
	AssertEq(H.ReadRecords("prices", HORDE, "i:7501")[today - 400], nil, "horde's old day is gone")
	AssertEq(H.ReadRecords("hourly", HORDE, "i:7501")[now - 200], nil, "horde's old hour is squashed away")
	AssertEq(H.ReadRecords("prices", ALLIANCE, "i:7501")[today - 400], nil, "alliance's old day is gone")
	AssertEq(H.ReadRecords("hourly", ALLIANCE, "i:7501")[now - 200], nil, "alliance's old hour is squashed away")

	InSeries(HORDE, function()
		AssertEq(H.GetSeries("i:7501", "30D", today, now)[1].lowest, 1100, "horde keeps its recent day")
		AssertEq(H.GetSeries("i:7501", "1D", today, now)[19].typical, 950, "horde keeps its recent hour (now-5, slot 19 of 24)")
	end)
	InSeries(ALLIANCE, function()
		AssertEq(H.GetSeries("i:7501", "30D", today, now)[1].lowest, 2100, "alliance keeps its recent day")
		AssertEq(H.GetSeries("i:7501", "1D", today, now)[19].typical, 1950, "alliance keeps its recent hour (now-5, slot 19 of 24)")
	end)
end)
end
