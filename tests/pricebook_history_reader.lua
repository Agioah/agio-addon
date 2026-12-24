-- Offline tests for the reader of the Agio Sync pricebook history (ns.PricebookHistory) through Agio.PriceEngine only: it fills
-- the empty fields of a price, a chart day or an hour, never replaces the player's own scans, comes after the provider in
-- the order (own scans, provider, pricebook history), is never stored in the player's own records and is read only for the
-- active series. Loaded by tests/run.lua, which passes its helpers in (TestPricebookHistory, TestPricebook, TestAddonNs).
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local PE = Agio.PriceEngine
local H = Agio.History365

local function Fresh()
	_G.AgioHistoryStore = nil
	Agio.historyDB = nil
	H.ResetLRU()
	Agio.MarketProvider.ResetForTests()
end

Test("Pricebook history reader: with no data of the player it fills the market and the minimum, tagged as history", function()
	Fresh()
	local today = H.TodayKey()
	TestPricebookHistory.Set(TestAddonNs, { [9811] = { daily = { { key = today, lowest = 1000, typical = 1100 } } } })
	local pe = PE.GetPrice("i:9811", today)
	AssertEq(pe.lowest, 1000, "the minimum comes from the history")
	AssertEq(pe.typical, 1100, "the market comes from the history")
	AssertEq(pe.typicalSource, "pricebook_history", "the market is tagged as pricebook history")
	AssertEq(pe.typicalAgeDays, 0, "the market age is the age of the history day")
	AssertEq(pe.longTerm, nil, "the history has no long-term average")
	AssertEq(pe.demand, nil, "the history has no demand")
	TestPricebookHistory.Clear(TestAddonNs)
end)

Test("Pricebook history reader: the player's own scan wins, the history fills only the market the scan lacks", function()
	Fresh()
	local today = H.TodayKey()
	TestPricebookHistory.Set(TestAddonNs, { [9812] = { daily = { { key = today, lowest = 1000, typical = 1100 } } } })
	H.RecordScan("i:9812", 2000, 3, 2, today)
	local pe = PE.GetPrice("i:9812", today)
	AssertEq(pe.lowest, 2000, "the own scan's minimum is not replaced by the history's 1000")
	AssertEq(pe.typical, 1100, "the empty market is filled from the history")
	AssertEq(pe.typicalSource, "pricebook_history", "and tagged as history")
	TestPricebookHistory.Clear(TestAddonNs)
end)

Test("Pricebook history reader: the provider's price comes before the history", function()
	Fresh()
	local today = H.TodayKey()
	TestPricebookHistory.Set(TestAddonNs, { [9813] = { daily = { { key = today, lowest = 1000, typical = 1100 } } } })
	-- The pricebook was made today: its row and the history point of today are both today's, and on a tie the provider wins.
	local asOf = os.date("!%Y-%m-%d", _G.time())
	TestPricebook.Set(TestAddonNs, { [9813] = { lowest = 900, typical = 1500 } }, asOf)
	local pe = PE.GetPrice("i:9813", today)
	AssertEq(pe.lowest, 900, "the provider's minimum wins over the history on a tie of day")
	AssertEq(pe.typical, 1500, "the provider's market wins over the history")
	AssertEq(pe.typicalSource, "provider", "tagged as the provider")
	TestPricebookHistory.Clear(TestAddonNs)
	TestPricebook.Clear(TestAddonNs)
end)

Test("Pricebook history reader: a history value is never stored in the player's own records", function()
	Fresh()
	local today = H.TodayKey()
	TestPricebookHistory.Set(TestAddonNs, { [9814] = { daily = { { key = today, lowest = 1000, typical = 1100 } } } })
	AssertEq(PE.GetPrice("i:9814", today).typical, 1100, "the history is read")
	AssertEq(next(H.ReadRecords("prices", "us.normal.horde", "i:9814")), nil, "no daily record is written for it")
	AssertEq(Agio.PriceLatest.Get("i:9814"), nil, "the latest price of the player stays empty")
	TestPricebookHistory.Clear(TestAddonNs)
end)

Test("Pricebook history reader: the daily chart takes empty days from the history and keeps the player's own minimum", function()
	Fresh()
	local today = H.TodayKey()
	TestPricebookHistory.Set(TestAddonNs, { [9815] = { daily = {
		{ key = today - 2, lowest = 700, typical = 800 },
		{ key = today - 1, lowest = 710, typical = 820 },
	} } })
	H.RecordSnapshot("i:9815", 650, nil, nil, today - 1)
	local series = PE.GetSeries("i:9815", "30D", today)
	AssertEq(#series, 2, "two days: one from the history, one the player has")
	AssertEq(series[1].lowest, 700, "the day without own data comes from the history")
	AssertEq(series[2].lowest, 650, "the player's own minimum of the day wins")
	AssertEq(series[2].typical, 820, "the history fills the day's empty market")
	TestPricebookHistory.Clear(TestAddonNs)
end)

Test("Pricebook history reader: the hourly chart takes the history's hourly market price", function()
	Fresh()
	local today = H.TodayKey()
	local hour = H.HourKey()
	TestPricebookHistory.Set(TestAddonNs, { [9816] = { hourly = { { key = hour - 1, typical = 900 } } } })
	local series = PE.GetSeries("i:9816", "1D", today, hour)
	AssertEq(#series, 24, "the 24 hourly slots of 1D")
	local readings = {}
	for _, pt in ipairs(series) do
		if pt.typical ~= nil then
			readings[#readings + 1] = pt
		end
	end
	AssertEq(#readings, 1, "one hour from the history holds a reading, the others are gaps")
	AssertEq(readings[1].at, hour - 1, "the reading sits at its hour")
	AssertEq(readings[1].typical, 900, "its market price")
	AssertEq(series[24].typical, nil, "the current hour has no reading: a gap, never an invented value")
	TestPricebookHistory.Clear(TestAddonNs)
end)

Test("Pricebook history reader: the history of another series is ignored", function()
	Fresh()
	local today = H.TodayKey()
	TestPricebookHistory.Set(TestAddonNs, { [9817] = { daily = { { key = today, lowest = 1000, typical = 1100 } } } },
		{ region = "EU", ruleset = "Normal", faction = "Alliance" })
	local pe = PE.GetPrice("i:9817", today)
	AssertEq(pe.typical, nil, "no market from a history of another series")
	AssertEq(pe.lowest, nil, "no minimum from a history of another series")
	AssertEq(PE.GetAvailability().pricebookHistory, false, "the other series is not reported as available")
	TestPricebookHistory.Clear(TestAddonNs)
end)
end
