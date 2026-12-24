-- Offline tests for the price chart ranges (PriceEngine.GetSeries, with and without Agio_History):
--   1. 1D is the last 24 hours: 24 hourly slots from now-23 to now, the current hour at the right edge.
--   2. 7D is at most 28 six-hour buckets of the local clock (00, 06, 12, 18). A bucket's lowest is the minimum of its hours'
--      lowest and its typical the rounded average of its hours' market prices.
--   3. Gaps are never invented: an hour or a bucket with no reading has no lowest and no typical.
--   4. The History365 path and the pricebook fallback give the same shape; a stored own sample wins the market price.
-- Loaded by tests/run.lua after History365, PriceEngine and the pricebook fixtures.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PE = Agio.PriceEngine
	local H = Agio.History365
	assert(PE and H and Agio.HistoryStore, "chart_series_ranges: PriceEngine and History365 must load first")

	local osDate = os.date -- captured here: the clock stub below formats through it

	-- The client's local clock is UTC plus `offset` seconds, whatever the machine's own time zone is. Restored when fn ends.
	local function WithLocalClock(offset, fn)
		local saved = _G.date
		_G.date = function(fmt, t)
			return osDate("!" .. fmt, (t or 0) + offset)
		end
		local ok, err = pcall(fn)
		_G.date = saved
		if not ok then
			error(err, 0)
		end
	end

	local function Fresh()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		_G.AgioHistoryStore = nil
		Agio.historyDB = nil
		H.ResetLRU()
		Agio.MarketProvider.ResetForTests()
		TestPricebook.Clear(TestAddonNs)
		TestPricebookHistory.Clear(TestAddonNs)
	end

	-- The slots of a series that carry a reading (a gap slot has neither lowest nor typical).
	local function Valued(series)
		local out = {}
		for _, pt in ipairs(series) do
			if pt.lowest ~= nil or pt.typical ~= nil then
				out[#out + 1] = pt
			end
		end
		return out
	end

	-- A fixed hour, 10:00 UTC of 2026-12-03: the 1D window and the 7D buckets are exact (the current bucket is [06, 12)).
	local FIXED_NOW = 24 * 20790 + 10
	local TODAY = math.floor(FIXED_NOW / 24)
	local ITEM = "i:9001"

	-- Runs the pricebook history of one item (hourly points { key, lowest, typical }) for the series reads of this test.
	local function PricebookHourly(itemKey, points)
		local id = tonumber(string.match(itemKey, "(%d+)$"))
		TestPricebookHistory.Set(TestAddonNs, { [id] = { hourly = points } })
	end

	-- Calls fn with Agio.History365 unloaded: the chart then reads the pricebook fallback.
	local function WithoutHistory365(fn)
		local saved = Agio.History365
		Agio.History365 = nil
		local ok, err = pcall(fn)
		Agio.History365 = saved
		if not ok then
			error(err, 0)
		end
	end

	-- 1D: the last 24 hours, one slot per hour; the hour now-24 is outside and the gaps stay empty.
	local function CheckLastDay()
		local now = FIXED_NOW
		PricebookHourly(ITEM, {
			{ key = now - 24, typical = 100 }, -- one hour before the window
			{ key = now - 23, typical = 200 }, -- the first slot
			{ key = now - 2, typical = 250 },
			{ key = now, typical = 300 }, -- the right edge: the current hour
		})
		local s = PE.GetSeries(ITEM, "1D", TODAY, now)
		AssertEq(#s, 24, "1D is 24 hourly slots")
		AssertEq(s[1].at, now - 23, "1D starts at now-23")
		AssertEq(s[24].at, now, "1D ends at the current hour, the right edge")
		AssertEq(s[1].typical, 200, "the first slot is now-23")
		AssertEq(s[24].typical, 300, "the last slot is the current hour")
		AssertEq(#Valued(s), 3, "the now-24 reading is outside the window: three readings")
		AssertEq(s[22].typical, 250, "now-2 is slot 22")
		AssertEq(s[2].typical, nil, "an hour with no sample is a gap")
		AssertEq(s[2].lowest, nil, "a gap has no lowest either")
		AssertEq(s[1].axisLabel, nil, "1D points carry no axisLabel")
	end

	Test("1D: the window is the last 24 hours, one slot per hour, the current hour at the right edge (pricebook history)", function()
		Fresh()
		WithLocalClock(0, function()
			WithoutHistory365(CheckLastDay)
		end)
	end)

	Test("1D: the same window when Agio_History is loaded (History365 path)", function()
		Fresh()
		WithLocalClock(0, CheckLastDay)
	end)

	Test("7D: at most 28 six-hour buckets; the bucket lowest is the minimum and the typical the average of its hours", function()
		Fresh()
		WithLocalClock(0, function()
			local now = FIXED_NOW
			-- The bucket of D-1 [06, 12) holds the hours now-28, now-26, now-24 and now-23; the bucket of D-2 [06, 12) none.
			-- The current bucket [06, 12) of D holds now-3 and now-1.
			PricebookHourly(ITEM, {
				{ key = now - 28, lowest = 500, typical = 1000 },
				{ key = now - 26, lowest = 400, typical = 1200 },
				{ key = now - 24, lowest = 700 }, -- a lowest without a market price
				{ key = now - 23, typical = 1400 }, -- a market price without a lowest
				{ key = now - 3, typical = 1000 },
				{ key = now - 1, typical = 1001 },
			})
			local s = PE.GetSeries(ITEM, "7D", TODAY, now)
			AssertEq(#s, 28, "7D is at most 28 buckets: exactly 28 here")

			local dayBefore = s[24]
			AssertEq(dayBefore.label, "d-1 06h", "the bucket of yesterday's 06h reads d-1 06h")
			AssertEq(dayBefore.axisLabel, string.format(Agio.Strings.T("core", "chart_days_ago"), 1), "yesterday reads -1d")
			AssertEq(dayBefore.lowest, 400, "lowest of the bucket is the minimum of its hours' lowest (500, 400, 700)")
			AssertEq(dayBefore.typical, 1200, "typical of the bucket is the average of its hours' market (1000, 1200, 1400)")

			local current = s[28]
			AssertEq(current.label, "06:00", "the current bucket starts at 06:00")
			AssertEq(current.axisLabel, Agio.Strings.T("core", "chart_today"), "the current bucket reads Hoy")
			AssertEq(current.lowest, nil, "no lowest in the current bucket: a gap for the minimum")
			AssertEq(current.typical, 1001, "average of 1000 and 1001 rounds to the copper")

			-- Gaps are not invented: the empty bucket of yesterday-minus-one keeps no value.
			AssertEq(s[20].lowest, nil, "an empty bucket has no lowest")
			AssertEq(s[20].typical, nil, "an empty bucket has no typical")
			AssertEq(#Valued(s), 2, "only the two buckets with a reading carry values")
		end)
	end)

	Test("7D: a dense week gives 28 buckets, each the minimum and the rounded average of its hours", function()
		Fresh()
		WithLocalClock(0, function()
			local now = FIXED_NOW
			local points, sum, count, least = {}, {}, {}, {}
			for h = now - 167, now do
				local typical = 1000 + (h % 97) * 10
				local lowest = 500 + (h % 89) * 5
				points[#points + 1] = { key = h, lowest = lowest, typical = typical }
				local b = math.floor(h / 6)
				sum[b] = (sum[b] or 0) + typical
				count[b] = (count[b] or 0) + 1
				if least[b] == nil or lowest < least[b] then
					least[b] = lowest
				end
			end
			PricebookHourly(ITEM, points)
			local s = PE.GetSeries(ITEM, "7D", TODAY, now)
			AssertEq(#s, 28, "a full week is 28 buckets, never more")
			AssertEq(#Valued(s), 28, "every bucket of a full week has readings")
			local nowBucket = math.floor(now / 6)
			for k = 1, 28 do
				local b = nowBucket - 28 + k
				AssertEq(s[k].lowest, least[b], "bucket " .. k .. ": lowest is the minimum of its hours")
				AssertEq(s[k].typical, math.floor(sum[b] / count[b] + 0.5), "bucket " .. k .. ": typical is the rounded average")
			end
		end)
	end)

	Test("Hours and buckets with no reading are gaps: no value is invented or interpolated", function()
		Fresh()
		WithLocalClock(0, function()
			local now = FIXED_NOW
			PricebookHourly(ITEM, { { key = now - 50, typical = 700 } })
			local one = PE.GetSeries(ITEM, "1D", TODAY, now)
			AssertEq(#one, 0, "a reading outside the last 24 hours leaves 1D empty")
			local week = PE.GetSeries(ITEM, "7D", TODAY, now)
			AssertEq(#Valued(week), 1, "7D holds the single reading and the other buckets are gaps")
			for _, pt in ipairs(week) do
				if pt.typical == nil then
					AssertEq(pt.lowest, nil, "a gap bucket has neither lowest nor typical")
				end
			end
			AssertEq(#PE.GetSeries("i:9099", "7D", TODAY, now), 0, "no reading at all gives an empty series")
		end)
	end)

	Test("7D buckets follow the local clock: a UTC+3 client puts 20:00 and 22:00 UTC in different buckets", function()
		Fresh()
		WithLocalClock(3 * 3600, function()
			local now = FIXED_NOW
			-- 20:00 UTC of yesterday is 23:00 local: the 18h bucket. 22:00 UTC is 01:00 local today: the 00h bucket.
			PricebookHourly(ITEM, {
				{ key = now - 14, typical = 1000 },
				{ key = now - 12, typical = 2000 },
			})
			local s = PE.GetSeries(ITEM, "7D", TODAY, now)
			AssertEq(#s, 28, "7D is 28 buckets")
			for k = 1, #s do
				local hh = string.match(s[k].label, "^(%d%d):00$") or string.match(s[k].label, "^d%-%d+ (%d%d)h$")
				AssertTrue(hh ~= nil and tonumber(hh) % 6 == 0, "bucket " .. k .. " starts at a local 00, 06, 12 or 18 hour: " .. s[k].label)
			end
			local v = Valued(s)
			AssertEq(#v, 2, "two buckets hold a reading: they are not averaged together")
			AssertEq(v[1].typical, 1000, "the 23:00 local reading keeps its bucket")
			AssertEq(v[1].label, "d-1 18h", "yesterday's 18h local bucket")
			AssertEq(v[2].typical, 2000, "the 01:00 local reading keeps its bucket")
			AssertEq(v[2].label, "00:00", "today's 00h local bucket")
		end)
	end)

	Test("The History365 path and the pricebook fallback give the same shape for the same readings", function()
		Fresh()
		WithLocalClock(0, function()
			local now = FIXED_NOW
			PricebookHourly(ITEM, {
				{ key = now - 2, lowest = 900, typical = 1000 },
				{ key = now - 10, lowest = 1400, typical = 1500 },
				{ key = now - 40, lowest = 700, typical = 800 },
				{ key = now - 100, lowest = 550, typical = 600 },
			})
			for _, range in ipairs({ "1D", "7D" }) do
				local viaHistory = PE.GetSeries(ITEM, range, TODAY, now)
				local viaFallback = nil
				WithoutHistory365(function()
					viaFallback = PE.GetSeries(ITEM, range, TODAY, now)
				end)
				AssertEq(#viaFallback, #viaHistory, range .. ": the same number of slots")
				for i = 1, #viaHistory do
					local a, b = viaHistory[i], viaFallback[i]
					AssertEq(a.at, b.at, range .. " slot " .. i .. ": at")
					AssertEq(a.label, b.label, range .. " slot " .. i .. ": label")
					AssertEq(a.axisLabel, b.axisLabel, range .. " slot " .. i .. ": axisLabel")
					AssertEq(a.lowest, b.lowest, range .. " slot " .. i .. ": lowest")
					AssertEq(a.typical, b.typical, range .. " slot " .. i .. ": typical")
				end
			end
		end)
	end)

	Test("History365 path: a stored own sample wins the market price of its hour, the pricebook still gives the lowest", function()
		Fresh()
		WithLocalClock(0, function()
			local now = FIXED_NOW
			PricebookHourly(ITEM, { { key = now - 2, lowest = 900, typical = 1000 } })
			H.BufferHourly(ITEM, 5000, now - 2)
			-- Flushed at the fixed hour: with the real clock the sample would be older than 7 days and squashed into its day.
			H.FlushHourly(TODAY, now)
			local day = PE.GetSeries(ITEM, "1D", TODAY, now)
			AssertEq(day[22].typical, 5000, "the own sample is the market price of now-2")
			AssertEq(day[22].lowest, 900, "the pricebook still gives the lowest of now-2")
			local week = PE.GetSeries(ITEM, "7D", TODAY, now)
			AssertEq(week[28].typical, 5000, "the current bucket averages the own sample of now-2")
			AssertEq(week[28].lowest, 900, "and keeps the lowest of its hour")
		end)
	end)

	Test("A chart reads one reading as a single slot, below the two-point minimum of a curve", function()
		Fresh()
		WithLocalClock(0, function()
			local now = FIXED_NOW
			PricebookHourly(ITEM, { { key = now - 5, typical = 800 } })
			local s = PE.GetSeries(ITEM, "1D", TODAY, now)
			AssertEq(#s, 24, "the window is still 24 slots")
			AssertEq(#Valued(s), 1, "one reading: the chart shows its empty state")
		end)
	end)
end
