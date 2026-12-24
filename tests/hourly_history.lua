-- Offline tests for the intraday price history: hourly samples are appended per hour, a re-reading only updates its
-- own hour, nothing is stored before the Auction House flush, 1D/7D are hourly and 30D/90D daily, fewer than two
-- real samples give fewer than two points, hours past the 7-day retention are squashed into their day, 1A is no longer offered and
-- an existing saved database keeps working. Nothing is estimated: a stored point is a real reading.
-- Loaded by tests/run.lua before the sandbox seals io (the wiring test reads the module sources):
--   assert(loadfile("../tests/hourly_history.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local H = Agio.History365
	local PE = Agio.PriceEngine
	assert(H and H.FlushHourly and PE, "hourly_history: History365 and PriceEngine must load first")

	local ioOpen = io.open -- captured here: the sandbox removes io after the files load

	local function ReadSource(path)
		local fh = assert(ioOpen(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	local function Fresh()
		_G.AgioHistoryStore = nil
		Agio.historyDB = nil
		H.ResetLRU()
	end

	-- Any history read runs EnsureDB, which creates the saved store (and its tables).
	local function Db()
		H.GetSeries("i:0", "7D", H.TodayKey(), H.HourKey())
		return Agio.historyDB
	end

	-- The hourly records of one item in the test series, decoded (key = hour number, value = packed record).
	local SERIES = "us.normal.horde"
	local function HourlyStore(db, key)
		local records = H.ReadRecords("hourly", SERIES, key)
		if next(records) == nil then
			return nil
		end
		return records
	end

	-- The stored hour decoded as lowest, market, longTerm (nil when the hour is not stored).
	local function Hourly(db, key, hour)
		local store = HourlyStore(db, key)
		if not store or not store[hour] then
			return nil
		end
		return Agio.HistoryCodec.UnpackMarket(store[hour])
	end

	local function CountHours(db, key)
		local n = 0
		for h in pairs(HourlyStore(db, key) or {}) do
			if type(h) == "number" then
				n = n + 1
			end
		end
		return n
	end

	-- The chart axis reads the client's local clock (date). This file pins it to UTC so the expected hours and days are exact on
	-- any machine (a local offset is covered by tests/chart_series_ranges.lua). Restored at the end of the file.
	local savedDate = _G.date
	_G.date = function(fmt, t)
		return os.date("!" .. fmt, t or 0)
	end

	-- The slots of a chart series that carry a reading: a gap slot has neither lowest nor typical.
	local function Valued(series)
		local out = {}
		for _, pt in ipairs(series) do
			if pt.lowest ~= nil or pt.typical ~= nil then
				out[#out + 1] = pt
			end
		end
		return out
	end

	-- A fixed hour (10:00 UTC of 2026-12-03): the 1D and 7D windows and their buckets are exact.
	local FIXED_NOW = 24 * 20790 + 10

	Test("Hourly: samples append hour by hour, one market price per hour", function()
		Fresh()
		local key, now = "i:7001", H.HourKey()
		H.BufferHourly(key, 1100, now - 3)
		H.FlushHourly()
		H.BufferHourly(key, 1500, now - 1)
		H.FlushHourly()

		local db = Db()
		AssertEq(Hourly(db, key, now - 3), 1100, "the earlier hour keeps its market price")
		AssertEq(Hourly(db, key, now - 1), 1500, "the later hour is appended")
		AssertEq(CountHours(db, key), 2, "two hourly records, one per hour")

		local d1 = H.GetSeries(key, "1D", H.TodayKey(), now)
		AssertEq(#d1, 24, "1D is always 24 hourly slots")
		local v1 = Valued(d1)
		AssertEq(#v1, 2, "1D holds the two readings, the other 22 hours are gaps")
		AssertEq(v1[1].typical, 1100, "oldest reading first")
		AssertEq(v1[2].typical, 1500, "newest reading last")
		AssertEq(v1[2].at, now - 1, "the newest reading sits at its own hour")
		AssertEq(v1[1].lowest, nil, "an hourly point carries the market price only")
		local d7 = H.GetSeries(key, "7D", H.TodayKey(), now)
		AssertEq(#d7, 28, "7D is always 28 six-hour buckets")
		AssertTrue(#Valued(d7) >= 1 and #Valued(d7) <= 2, "the two readings fall in one or two buckets")
	end)

	Test("Hourly: a newer reading of the same hour updates only that hour", function()
		Fresh()
		local key, now = "i:7002", H.HourKey()
		H.BufferHourly(key, 1000, now - 2)
		H.BufferHourly(key, 1500, now - 1)
		H.FlushHourly()

		-- A later session re-reads the hour that is now-2.
		H.BufferHourly(key, 1200, now - 2)
		H.FlushHourly()
		local db = Db()
		AssertEq(Hourly(db, key, now - 2), 1200, "the re-read hour takes the newer market price")
		AssertEq(Hourly(db, key, now - 1), 1500, "the other hour is not altered")
	end)

	Test("Hourly: inside one session the latest reading of an hour is its sample, even when higher", function()
		Fresh()
		local key, now = "i:7010", H.HourKey()
		H.BufferHourly(key, 1100, now)
		H.BufferHourly(key, 1050, now)
		H.BufferHourly(key, 1200, now)
		H.FlushHourly()
		AssertEq(Hourly(Db(), key, now), 1200, "the session keeps the latest reading of its hour")
	end)

	Test("Hourly: the current hour's sample is the latest market price read in it", function()
		Fresh()
		local key, now = "i:7011", H.HourKey()
		H.BufferHourly(key, 1000, now)
		H.BufferHourly(key, 1400, now)
		H.FlushHourly()
		AssertEq(Hourly(Db(), key, now), 1400, "the later reading of the hour is its sample")

		H.BufferHourly(key, 1250, now)
		H.FlushHourly()
		AssertEq(Hourly(Db(), key, now), 1250, "a later reading replaces the hour's sample, even when lower")
	end)

	Test("Hourly: nothing is stored until the Auction House flush, daily entries are written at once", function()
		Fresh()
		local key = "i:7003"
		local today = H.TodayKey()
		H.RecordSnapshot(key, 2000, 2600, nil, today)
		H.RecordScan(key, 1900, 5, 2, today)

		local db = Db()
		AssertEq(HourlyStore(db, key), nil, "no hourly record before the flush")
		AssertEq(#H.GetSeries(key, "1D", today, H.HourKey()), 0, "1D is empty before the flush")
		local latest = Agio.PriceLatest.Get(key)
		AssertTrue(latest ~= nil, "the daily entry is written at once")
		AssertEq(latest.lowest, 1900, "daily minimum unchanged by the hourly buffer")

		local stored = H.FlushHourly()
		AssertEq(stored.items, 1, "the flush stores one item")
		AssertEq(CountHours(Db(), key), 1, "the flush stores the hour")
		AssertEq(#Valued(H.GetSeries(key, "1D", today, H.HourKey())), 1, "1D shows the stored hour after the flush")
	end)

	Test("Hourly: an empty flush stores nothing and emits no change", function()
		Fresh()
		local stored = H.FlushHourly()
		AssertEq(stored.items, 0, "nothing buffered, nothing stored")
		AssertEq(stored.hours, 0, "no hours written")
	end)

	Test("Hourly: the flush emits the history change event that open charts listen to", function()
		Fresh()
		local heard = 0
		Agio.Events.On(H.CHANGED_EVENT, function(count)
			heard = heard + (count or 0)
		end)
		H.BufferHourly("i:7011", 1000, nil, nil, nil, nil, H.HourKey())
		H.FlushHourly()
		AssertEq(heard, 1, "the change event carries the item count")
	end)

	Test("Hourly: 1D is the last 24 hours and 7D the last 7 days, 30D and 90D stay daily", function()
		Fresh()
		local key, now, today = "i:7004", FIXED_NOW, math.floor(FIXED_NOW / 24)
		H.BufferHourly(key, 1300, now - 100) -- only in 7D
		H.BufferHourly(key, 1200, now - 24) -- outside 1D (24 hours back is excluded)
		H.BufferHourly(key, 1100, now - 23) -- first hour of 1D
		H.BufferHourly(key, 1000, now - 2)
		H.FlushHourly(today, now)
		H.RecordSnapshot(key, 900, nil, nil, today - 1)
		H.RecordSnapshot(key, 950, nil, nil, today)

		local d1 = H.GetSeries(key, "1D", today, now)
		AssertEq(#d1, 24, "1D is 24 hourly slots")
		AssertEq(d1[1].at, now - 23, "1D starts at now-23")
		AssertEq(d1[24].at, now, "1D ends at the current hour")
		local v1 = Valued(d1)
		AssertEq(#v1, 2, "1D holds the two readings of the last 24 hours")
		AssertEq(v1[1].typical, 1100, "1D keeps now-23")
		AssertEq(v1[2].typical, 1000, "1D keeps now-2, the now-24 reading is excluded")
		AssertEq(v1[2].label, "08:00", "1D labels are the local hour")

		local d7 = H.GetSeries(key, "7D", today, now)
		AssertEq(#d7, 28, "7D is 28 six-hour buckets")
		local v7 = Valued(d7)
		AssertEq(#v7, 3, "7D holds three buckets with a reading")
		AssertEq(v7[1].typical, 1300, "the oldest bucket keeps now-100")
		AssertEq(v7[2].typical, 1150, "the bucket of now-24 and now-23 holds their average")
		AssertEq(v7[3].typical, 1000, "the current bucket keeps now-2")
		AssertEq(v7[1].label, "d-4 06h", "7D labels for older buckets read d-N HHh (now-100 is 4 days and 4 hours back)")
		AssertEq(v7[3].label, "06:00", "the label of the current bucket is its start hour")
		AssertEq(v7[2].axisLabel, string.format(Agio.Strings.T("core", "chart_days_ago"), 1), "7D axis reads -1d")

		local d30 = H.GetSeries(key, "30D", today, now)
		AssertEq(#d30, 2, "30D is one point per stored day")
		AssertEq(d30[1].lowest, 900, "30D oldest day")
		AssertEq(d30[2].lowest, 950, "30D today")
		local d90 = H.GetSeries(key, "90D", today, now)
		AssertEq(#d90, 2, "90D is one point per stored day")
	end)

	-- Chart axis (7D): FIXED_NOW is 10:00 UTC, the current bucket is [06, 12) of its day.
	Test("Chart axis: 7D points carry axisLabel (day) and label (bucket start); 1D and 30D carry no axisLabel", function()
		Fresh()
		local key, now = "i:7020", FIXED_NOW
		H.BufferHourly(key, 1000, now - 3) -- the current bucket
		H.BufferHourly(key, 1100, now - 48) -- two days back, the 06h bucket
		H.BufferHourly(key, 1200, now - 145) -- six days back, the 06h bucket
		H.BufferHourly(key, 1300, now - 167) -- before the window: the window starts at 12:00 seven days back
		H.BufferHourly(key, 1400, now - 168) -- outside the window
		H.BufferHourly(key, 1350, now - 169) -- past the 7-day retention: squashed into its day
		-- The retention runs with the fixed clock of the test: with the real clock, a fixed point more than 7 days old
		-- was squashed before the chart read it, so the expected buckets changed with the day the suite ran.
		H.FlushHourly(math.floor(now / 24), now)

		local today = math.floor(now / 24)
		local hoy = Agio.Strings.T("core", "chart_today")
		local d7 = H.GetSeries(key, "7D", today, now)
		AssertEq(#d7, 28, "7D is 28 six-hour buckets")
		AssertEq(#Valued(d7), 3, "three buckets hold a reading: the hours 167 and 168 back are outside the window")
		AssertEq(d7[4].axisLabel, string.format(Agio.Strings.T("core", "chart_days_ago"), 6), "six days back reads -6d")
		AssertEq(d7[4].typical, 1200, "six days back keeps its bucket")
		AssertEq(d7[4].label, "d-6 06h", "the label of an older bucket reads d-N HHh")
		AssertEq(d7[20].axisLabel, string.format(Agio.Strings.T("core", "chart_days_ago"), 2), "two days back reads -2d")
		AssertEq(d7[20].typical, 1100, "two days back keeps its bucket")
		AssertEq(d7[28].axisLabel, hoy, "the current day reads Hoy")
		AssertEq(d7[28].typical, 1000, "the current bucket keeps its hour")
		AssertEq(d7[28].label, "06:00", "the label of the current bucket is its start hour")
		for i = 1, #d7 do
			local a = d7[i].axisLabel
			AssertTrue(a == hoy or string.match(a, "^%-%d+d$") ~= nil, "every axisLabel is Hoy or -Nd")
			AssertTrue(not string.find(a, ":", 1, true) and not string.find(a, "h", 1, true), "no hour in axisLabel")
		end

		local d1 = H.GetSeries(key, "1D", today, now)
		AssertEq(#d1, 24, "1D is 24 hourly slots")
		local v1 = Valued(d1)
		AssertEq(#v1, 1, "1D holds only the reading of the last 24 hours")
		AssertEq(v1[1].at, now - 3, "the reading sits at its hour")
		AssertEq(v1[1].axisLabel, nil, "1D points carry no axisLabel")
		AssertEq(v1[1].label, "07:00", "1D label is the local hour")

		H.RecordSnapshot(key, 900, nil, nil, today - 2)
		H.RecordSnapshot(key, 950, nil, nil, today)
		-- The two hours past the 7-day retention (167 and 168 back) were squashed into their day, which 30D shows as -7d.
		local d30 = H.GetSeries(key, "30D", today, now)
		AssertEq(#d30, 3, "30D: the squashed day, -2d and Hoy")
		AssertEq(d30[1].axisLabel, nil, "30D points carry no axisLabel")
		AssertEq(d30[1].label, string.format(Agio.Strings.T("core", "chart_days_ago"), 7), "30D keeps -7d for the squashed day")
		AssertEq(d30[2].label, string.format(Agio.Strings.T("core", "chart_days_ago"), 2), "30D keeps -2d on its axis label")
		AssertEq(d30[3].label, hoy, "30D keeps Hoy for today")
	end)

	Test("Chart axis: a bucket reads the local day arithmetic (UTC here): one day back across midnight", function()
		Fresh()
		local key, now = "i:7021", FIXED_NOW
		-- 23:00 of the previous day is in its 18h bucket, one day back, although it is one hour before the current hour.
		H.BufferHourly(key, 1000, now - 11)
		H.BufferHourly(key, 1100, now)
		-- The flush runs at the test's own clock: at the real clock the fixed hours fall past the 7-day retention.
		H.FlushHourly(math.floor(now / 24), now)
		local s = H.GetSeries(key, "7D", math.floor(now / 24), now)
		AssertEq(#s, 28, "7D is 28 buckets")
		AssertEq(#Valued(s), 2, "two buckets hold a reading")
		AssertEq(s[26].label, "d-1 18h", "23:00 of the previous day sits in its 18h bucket, one day back")
		AssertEq(s[26].axisLabel, string.format(Agio.Strings.T("core", "chart_days_ago"), 1), "the previous day reads -1d")
		AssertEq(s[26].typical, 1000, "the 18h bucket keeps its hour")
		AssertEq(s[28].axisLabel, Agio.Strings.T("core", "chart_today"), "the current day reads Hoy")
		AssertEq(s[28].typical, 1100, "the current bucket keeps the current hour")
	end)

	Test("Chart axis: chart_days_ago is registered in es and en with one %d and no voseo", function()
		local previous = _G.GetLocale
		local function In(locale)
			_G.GetLocale = function() return locale end
			local text = Agio.Strings.T("core", "chart_days_ago")
			_G.GetLocale = previous
			return text
		end
		local es, en = In("esMX"), In("enUS")
		for _, text in ipairs({ es, en }) do
			AssertEq(select(2, string.gsub(text, "%%d", "")), 1, "exactly one %d: " .. text)
			AssertTrue(string.match(text, "^%-%%dd$") ~= nil, "the text reads -%dd: " .. text)
		end
		AssertEq(es, "-%dd", "es text")
		AssertEq(en, "-%dd", "en text")
	end)

	Test("Chart axis: History365 builds no '-N d' axis text in code (the key does)", function()
		local src = ReadSource("Agio_History/History365.lua")
		AssertTrue(string.find(src, '"-" .. tostring', 1, true) == nil, "no '-' .. delta .. 'd' concatenation")
		AssertTrue(string.find(src, 'chart_days_ago', 1, true) ~= nil, "the daily labels use core.chart_days_ago")
	end)

	Test("Hourly: fewer than 2 real samples give fewer than 2 points", function()
		Fresh()
		local now = H.HourKey()
		H.BufferHourly("i:7005", 1000, now - 1)
		H.FlushHourly()
		local one = PE.GetSeries("i:7005", "1D", H.TodayKey(), now)
		AssertEq(#one, 24, "one real hour still gives the 24 hourly slots")
		AssertEq(#Valued(one), 1, "one real hour gives one point with a reading")
		AssertEq(#PE.GetSeries("i:7099", "1D", H.TodayKey(), now), 0, "no sample gives no point")
		AssertEq(#PE.GetSeries("i:7099", "7D", H.TodayKey(), now), 0, "no sample gives no point in 7D")
	end)

	Test("Hourly: the purge squashes hours past the 7-day retention into their day and never deletes them", function()
		Fresh()
		local key, now = "i:7006", H.HourKey()
		local recent, inside, past, oldest = now - 5, now - 167, now - 169, now - 400
		H.BufferHourly(key, 1000, recent)
		H.BufferHourly(key, 1000, inside) -- inside the 7-day retention
		H.BufferHourly(key, 3000, past) -- one hour past the retention
		H.BufferHourly(key, 2000, oldest)
		local flushed = H.FlushHourly()
		AssertEq(flushed.squashed, 2, "the two hours past the retention are squashed")

		local db = Db()
		AssertTrue(HourlyStore(db, key)[recent] ~= nil, "a recent hour is kept")
		AssertTrue(HourlyStore(db, key)[inside] ~= nil, "an hour inside the 7-day retention is kept")
		AssertEq(HourlyStore(db, key)[past], nil, "an hour past the retention leaves the hourly records")
		AssertEq(HourlyStore(db, key)[oldest], nil, "the oldest hour leaves the hourly records")

		local daily = H.ReadRecords("prices", Agio.TestSeriesId, key)
		local minPast = select(2, H.Unpack(daily[math.floor(past / 24)]))
		AssertEq(minPast, 3000, "the squashed hour is averaged into its day")
		local minOldest = select(2, H.Unpack(daily[math.floor(oldest / 24)]))
		AssertEq(minOldest, 2000, "the oldest squashed hour is averaged into its day too")
	end)

	Test("Hourly: no cap on the hours of an item: every hour of the 7-day window is kept, the older ones are squashed", function()
		Fresh()
		local key, now = "i:7007", H.HourKey()
		for i = 0, 204 do
			H.BufferHourly(key, 1000 + i, now - i)
		end
		local stored = H.FlushHourly()
		AssertEq(stored.squashed, 36, "the hours 169 to 204 back are squashed")
		local db = Db()
		AssertEq(CountHours(db, key), 169, "the 169 hours of the 7-day window are kept")
		AssertEq(HourlyStore(db, key)[now - 169], nil, "the first hour past the window is squashed")
		AssertTrue(HourlyStore(db, key)[now - 168] ~= nil, "the last hour of the window is kept")
		AssertTrue(HourlyStore(db, key)[now] ~= nil, "the current hour is kept")
	end)

	Test("Hourly: 1A is no longer offered on price charts", function()
		Fresh()
		local ranges = Agio.UI.SideChartPanel.RANGES
		AssertEq(#ranges, 6, "the side chart offers six ranges")
		AssertEq(ranges[1], "1D", "range 1")
		AssertEq(ranges[2], "7D", "range 2")
		AssertEq(ranges[3], "14D", "range 3")
		AssertEq(ranges[4], "30D", "range 4")
		AssertEq(ranges[5], "60D", "range 5")
		AssertEq(ranges[6], "90D", "range 6")
		for i = 1, #ranges do
			AssertTrue(ranges[i] ~= "1A", "1A is not a price chart range")
		end

		local key, today = "i:7012", H.TodayKey()
		H.RecordSnapshot(key, 1000, nil, nil, today - 1)
		H.RecordSnapshot(key, 1100, nil, nil, today)
		AssertEq(#PE.GetSeries(key, "1A", today, H.HourKey()), 0, "PriceEngine gives no series for 1A")
	end)

	Test("Hourly: the hourly flush and the purge are wired to the Auction House close and to logout", function()
		local src = ReadSource("Agio_History/History365.lua")
		AssertTrue(src:find('RegisterWoWEvent("AUCTION_HOUSE_CLOSED"', 1, true) ~= nil,
			"History365 flushes on AUCTION_HOUSE_CLOSED")
		AssertTrue(src:find('RegisterWoWEvent("PLAYER_LOGOUT"', 1, true) ~= nil,
			"History365 flushes on PLAYER_LOGOUT")
		local panel = ReadSource("Agio_AH/UI/SideChartPanel.lua")
		AssertTrue(panel:find("Agio.HistoryStore.CHANGED_EVENT", 1, true) ~= nil,
			"the side chart reloads when the hourly samples are stored")
	end)

	_G.date = savedDate
end
