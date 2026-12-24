-- Offline tests for the retention of the price history (Agio.HistoryCodec.Retain): hourly points older than 7 days are
-- squashed into their day, daily records older than 90 days are dropped. The edges are tested on both sides: the record
-- exactly at the limit is kept, the one just past it is not. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio

Test("Retention: an hourly point exactly 168 h old is kept, one hour older is squashed into its day", function()
	local C = Agio.HistoryCodec
	local nowDay = 21000
	local nowHour = nowDay * 24 + 5
	local cut = nowHour - C.HOURLY_RETENTION_HOURS
	AssertEq(C.HOURLY_RETENTION_HOURS, 168, "the hourly retention is 7 days")
	local daily = {}
	local hourly = { [cut] = C.PackMarket(1000), [cut - 1] = C.PackMarket(3000) }
	local stats = C.Retain(daily, hourly, nowDay, nowHour)
	AssertTrue(hourly[cut] ~= nil, "the hour at the 168 h limit is kept")
	AssertEq(hourly[cut - 1], nil, "the hour one step past the limit is removed")
	AssertEq(stats.squashedHours, 1, "one hour squashed")
	AssertEq(stats.purgedDays, 0, "no day dropped")
	local day = math.floor((cut - 1) / 24)
	local _, dailyMarket = C.Unpack(daily[day])
	AssertEq(dailyMarket, 3000, "the squashed hour's market price lands in its day")
end)

Test("Retention: a daily record exactly 90 days old is kept, one day older is dropped", function()
	local C = Agio.HistoryCodec
	local nowDay = 21000
	AssertEq(C.DAILY_RETENTION_DAYS, 90, "the daily retention is 90 days")
	local daily = {
		[nowDay - 90] = C.Pack(1, 2, 3),
		[nowDay - 91] = C.Pack(4, 5, 6),
		[nowDay] = C.Pack(7, 8, 9),
	}
	local stats = C.Retain(daily, {}, nowDay, nowDay * 24)
	AssertTrue(daily[nowDay - 90] ~= nil, "the day at the 90 day limit is kept")
	AssertEq(daily[nowDay - 91], nil, "the day one step past the limit is dropped")
	AssertTrue(daily[nowDay] ~= nil, "today is kept")
	AssertEq(stats.purgedDays, 1, "one day dropped")
end)

Test("Retention: a fresh item keeps every record and reports nothing squashed or dropped", function()
	local C = Agio.HistoryCodec
	local nowDay = 21000
	local nowHour = nowDay * 24
	local daily = { [nowDay - 1] = C.Pack(1, 2, 3) }
	local hourly = { [nowHour - 2] = C.PackMarket(500) }
	local stats = C.Retain(daily, hourly, nowDay, nowHour)
	AssertEq(stats.squashedHours, 0, "no hour squashed")
	AssertEq(stats.purgedDays, 0, "no day dropped")
	AssertTrue(hourly[nowHour - 2] ~= nil, "the recent hour is kept as it is")
end)
end
