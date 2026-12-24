-- Offline tests for the local price data: full-scan facts, the 5-field day record, per-field provenance,
-- the price engine contract, the no-provider run and the source guard. Nothing is estimated here: a value is real
-- (a local scan, a stored record, the Agio Sync provider or the pricebook history), or it is nil.
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local PE = Agio.PriceEngine
local H = Agio.History365
local S = Agio.AuctionScanner

local function Fresh()
	_G.AgioHistoryStore = nil
	Agio.historyDB = nil
	H.ResetLRU()
end

-- The latest record of an item (the core keeps it: Agio.PriceLatest), lowest, totalQty, listings, market, longTerm.
local function LatestOf(key)
	return Agio.PriceLatest.Get(key)
end

-- Runs fn with no provider prices, then restores them. The adapter stays: it names the active price series, and the local
-- history is recorded in that series; only its price reads are silenced.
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

-- Runs fn with the client's item data of one item giving the NPC sell price `sell` (the 11th result of GetItemInfo).
local function WithSellPrice(itemId, sell, fn)
	local item = _G.C_Item or {}
	_G.C_Item = item
	local prev = item.GetItemInfo
	item.GetItemInfo = function(id, ...)
		if id == itemId then
			return "Vendor Test", nil, nil, nil, nil, nil, nil, nil, nil, nil, sell
		end
		if prev then
			return prev(id, ...)
		end
		return nil
	end
	local ok, err = pcall(fn)
	item.GetItemInfo = prev
	if not ok then
		error(err, 0)
	end
end

Test("Day records: 3-field days decode, the 5-field scan form adds units and listings", function()
	Fresh()
	-- Records of the store are base-36 (a value is written as text of its digits in base 36).
	local a, b, c, q, n = H.Unpack(H.Pack(100, 200, nil))
	AssertEq(a, 100, "lowest")
	AssertEq(b, 200, "typical")
	AssertEq(c, nil, "longTerm absent")
	AssertEq(q, nil, "no units")
	AssertEq(n, nil, "no listings")

	local _, mk, _, qty, auc = H.Unpack(H.Pack(100, nil, nil, 7, 3))
	AssertEq(mk, nil, "5-field day with no market")
	AssertEq(qty, 7, "units decoded")
	AssertEq(auc, 3, "listings decoded")

	AssertEq(H.Pack(100, nil, nil, 7, 3), "2s;;;7;3", "5-field form packs the scan facts in base 36")
	AssertEq(H.Pack(1, 2, 3), "1;2;3", "small values pack unchanged")
	AssertEq(H.Unpack("1;2"), nil, "a malformed record decodes to nil")
end)

Test("Full scan facts: the day keeps the latest scan's minimum and units and listings, and no market", function()
	Fresh()
	local today = 21000
	H.RecordScan("i:9201", 4000, 3, 2, today)
	H.RecordScan("i:9201", 4500, 5, 4, today)
	local l = LatestOf("i:9201")
	AssertEq(l.lowest, 4500, "the latest reading replaces the day's minimum, even when it is higher")
	AssertEq(l.totalQty, 5, "units of the latest scan")
	AssertEq(l.listings, 4, "listings of the latest scan")
	AssertEq(l.typical, nil, "a scan writes no market")
	AssertEq(l.longTerm, nil, "a scan writes no longTerm")

	H.RecordScan("i:9201", 3900, 6, 5, today)
	AssertEq(LatestOf("i:9201").lowest, 3900, "a lower reading replaces it too")

	H.RecordSnapshot("i:9201", nil, 5000, nil, today)
	H.RecordScan("i:9201", 3900, 7, 6, today)
	local kept = LatestOf("i:9201")
	AssertEq(kept.typical, 5000, "a later scan keeps the market value stored from the provider snapshot")
	AssertEq(kept.totalQty, 7, "and still records its own units")
end)

local REPLICATE_ROWS = {
	{ itemID = 9301, count = 1, buyoutPrice = 5000 },
	{ itemID = 9301, count = 2, buyoutPrice = 8000 }, -- unit 4000
	{ itemID = 9301, count = 4, buyoutPrice = 0 }, -- bid-only: ignored
	{ itemID = 9302, count = 20, buyoutPrice = 4000 }, -- unit 200
}

-- Runs one Full Scan of the rows through the real replicate handler, with the Auction House open and no provider.
-- fn (optional) runs after the scan, while the Auction House is still open. The fakes are put back afterwards.
local function RunReplicateScan(rows, fn)
	local realAH, realTimer = _G.C_AuctionHouse, _G.C_Timer
	_G.C_Timer = nil
	_G.C_AuctionHouse = {
		ReplicateItems = function() end,
		GetNumReplicateItems = function() return #rows end,
		GetReplicateItemInfo = function(i)
			local r = rows[i + 1]
			return nil, nil, r.count, nil, nil, nil, nil, nil, nil, r.buyoutPrice, nil, nil, nil, nil, nil, nil, r.itemID
		end,
	}
	local ok, err = pcall(function()
		WithoutProvider(function()
			Agio.AH.Gate.SetStateForTests(true, false)
			S.ResetForTests()
			local started = S.StartFullScan()
			AssertEq(started, true, "the full scan starts with the AH open and idle")
			S.HandleReplicateListForTests()
			if fn then
				fn()
			end
		end)
	end)
	_G.C_AuctionHouse, _G.C_Timer = realAH, realTimer
	Agio.AH.Gate.SetStateForTests(false, false)
	if not ok then
		error(err, 0)
	end
end

-- Runs fn with the Agio.Log entries recorded: returns the event names in the order they were written.
local function RecordEvents(fn)
	local realLog = Agio.Log
	local events = {}
	Agio.Log = function(level, mod, evt, msg, data, ...)
		events[#events + 1] = evt
		return realLog(level, mod, evt, msg, data, ...)
	end
	local ok, err = pcall(fn)
	Agio.Log = realLog
	if not ok then
		error(err, 0)
	end
	return events
end

Test("Full scan through the real replicate handler: min, units and listings are stored, no market is invented", function()
	Fresh()
	RunReplicateScan(REPLICATE_ROWS)

	local today = H.TodayKey()
	local a = LatestOf("i:9301")
	AssertEq(a.lowest, 4000, "lowest unit price (buyout / count) of the item")
	AssertEq(a.totalQty, 3, "units across the counted listings")
	AssertEq(a.listings, 2, "listings with a buyout")
	AssertEq(a.typical, nil, "no market is derived from the scan")
	local b = LatestOf("i:9302")
	AssertEq(b.lowest, 200, "unit price of a stack of 20")
	AssertEq(b.totalQty, 20, "all 20 units counted")
	AssertEq(b.listings, 1, "one listing")
end)

Test("Full Scan flush: the scan's hourly samples are stored before it is announced, while the Auction House is open", function()
	Fresh()
	local auctionOpen, storedHours = nil, nil
	local events = RecordEvents(function()
		RunReplicateScan(REPLICATE_ROWS, function()
			auctionOpen = Agio.AH.Gate.IsAHOpen()
			-- The test series of the offline runs (see tests/run.lua): the hourly records of each item, decoded.
			storedHours = {
				["i:9301"] = H.ReadRecords("hourly", "us.normal.horde", "i:9301"),
				["i:9302"] = H.ReadRecords("hourly", "us.normal.horde", "i:9302"),
			}
		end)
	end)
	AssertEq(auctionOpen, true, "the Auction House is still open when the samples are stored")

	local flushAt, doneAt = nil, nil
	for i, evt in ipairs(events) do
		if evt == "hourly.flush" and not flushAt then flushAt = i end
		if evt == "fullscan.done" and not doneAt then doneAt = i end
	end
	AssertTrue(flushAt ~= nil, "the end of the scan logs hourly.flush")
	AssertTrue(doneAt ~= nil and flushAt < doneAt, "the flush comes before fullscan.done is logged")

	local hour = H.HourKey()
	-- An hourly point holds the market price only, and the scan reads no market price: no hourly point, an empty 1D chart.
	AssertEq(next(storedHours["i:9301"] or {}), nil, "a scan without a market price stores no hourly point")
	AssertEq(next(storedHours["i:9302"] or {}), nil, "a scan without a market price stores no hourly point (second item)")
	AssertEq(#H.GetSeries("i:9301", "1D", H.TodayKey(), hour), 0, "the 1D chart is empty without a market price")
end)

Test("Latest reading wins: a second scan of the day with a higher price stores the second price", function()
	Fresh()
	WithoutProvider(function()
		local today = 21102
		H.RecordScan("i:9403", 4000, 2, 1, today)
		H.RecordScan("i:9403", 4600, 2, 1, today)
		AssertEq(LatestOf("i:9403").lowest, 4600, "the second, higher price is the day's minimum")
	end)
end)

Test("Latest reading wins: a live reading after a scan with a higher price replaces it", function()
	Fresh()
	WithoutProvider(function()
		-- RecordLiveMin writes the day of the clock, so the scan is recorded on that day too.
		local today = H.TodayKey()
		H.RecordScan("i:9402", 1000, 2, 1, today)
		local live = _G.C_Timer
		_G.C_Timer = nil -- the live commit is written at once instead of on the next frame
		local ok, err = pcall(H.RecordLiveMin, "i:9402", 1600, "Test Item", 1, 1)
		_G.C_Timer = live
		if not ok then
			error(err, 0)
		end
		AssertEq(LatestOf("i:9402").lowest, 1600, "the live reading, higher than the scan, is the day's minimum")
	end)
end)

Test("Latest reading wins: PriceEngine.GetPrice returns the latest reading of the day", function()
	Fresh()
	WithoutProvider(function()
		local today = 21104
		H.RecordScan("i:9404", 4000, 2, 1, today)
		H.RecordScan("i:9404", 4600, 2, 1, today)
		local pe = PE.GetPrice("i:9404", today)
		AssertEq(pe.lowest, 4600, "GetPrice reads the latest reading")
		AssertEq(pe.lowestAgeDays, 0, "the reading is from today")
	end)
end)

Test("Scan-only data: lowest is the reference with tag lowest; market, longTerm and demand stay nil", function()
	Fresh()
	WithoutProvider(function()
		local today = H.TodayKey()
		H.RecordScan("i:9311", 2500, 4, 2, today)
		local pe = PE.GetPrice("i:9311", today)
		AssertEq(pe.lowest, 2500, "lowest from the local scan")
		AssertEq(pe.lowestAgeDays, 0, "lowest age is 0 (today)")
		AssertEq(pe.typical, nil, "no market value")
		AssertEq(pe.typicalSource, nil, "no market source")
		AssertEq(pe.longTerm, nil, "no longTerm value")
		AssertEq(pe.longTermSource, nil, "no longTerm source")
		AssertEq(pe.demand, nil, "no demand")
		AssertEq(pe.demandSource, nil, "no demand source")
		AssertEq(pe.ageDays, 0, "ageDays is the age of the value used: lowest")
		AssertEq(pe.quantity, 4, "units of the local scan")
		AssertEq(pe.listings, 2, "listings of the local scan")

		local ref, age, tag = PE.GetReference("i:9311", { nowDay = today })
		AssertEq(ref, 2500, "reference falls back to lowest")
		AssertEq(age, 0, "reference age")
		AssertEq(tag, "lowest", "the fallback is tagged lowest")

		local sell, channel, sellAge = PE.GetSellValue("i:9311", { nowDay = today })
		AssertEq(sell, 2500, "sale value on the auction channel")
		AssertEq(channel, "auction", "channel auction")
		AssertEq(sellAge, 0, "sale value age")
	end)
end)

Test("No provider and no pricebook history: nothing is estimated and no call errors", function()
	Fresh()
	WithoutProvider(function()
		local today = H.TodayKey()
		H.RecordScan("i:9601", 2000, 4, 2, today)
		for _, key in ipairs({ "i:9601", 9601, { itemID = 9601 }, "i:9602" }) do
			local ok, err = pcall(PE.GetPrice, key, today)
			AssertTrue(ok, "GetPrice never errors: " .. tostring(err))
		end
		local pe = PE.GetPrice("i:9601", today)
		AssertEq(pe.typical, nil, "market nil")
		AssertEq(pe.longTerm, nil, "longTerm nil")
		AssertEq(pe.demand, nil, "demand nil")
		AssertEq(pe.salesPerDay, nil, "salesPerDay nil")
		local salesPerDay, demandSource = PE.GetDemand("i:9601")
		AssertEq(salesPerDay, nil, "GetDemand nil without a source")
		AssertEq(demandSource, nil, "GetDemand has no source")
		AssertTrue(type(PE.GetSeries("i:9601", "30D", today)) == "table", "GetSeries returns a table")

		local av = PE.GetAvailability()
		AssertEq(av.provider, false, "no provider")
		AssertEq(av.providerAgeDays, nil, "no provider age")
		AssertEq(av.pricebookHistory, false, "no pricebook history")
		AssertEq(av.typical, false, "no market source")
		AssertEq(av.demand, false, "no demand source")
		AssertEq(av.longTerm, false, "no longTerm source")

		local vendor = PE.GetVendorInfo("i:9699")
		AssertEq(vendor.sell, 0, "unknown NPC sell is 0")
		AssertEq(vendor.buy, 0, "unknown NPC buy is 0")
		local cost, costChannel = PE.GetCostValue("i:9699")
		AssertEq(cost, 0, "no cost")
		AssertEq(costChannel, nil, "no cost channel")
		local value, valueChannel, valueAge = PE.GetSellValue("i:9699")
		AssertEq(value, 0, "no sale value")
		AssertEq(valueChannel, nil, "no sale channel")
		AssertEq(valueAge, nil, "no sale age")
	end)
end)

Test("Stored data: market and longTerm come from the provider snapshot stored for the day, and demand needs the provider", function()
	Fresh()
	WithoutProvider(function()
		local today = H.TodayKey()
		H.RecordSnapshot("i:9401", 3000, 4500, 4200, today)
		local pe = PE.GetPrice("i:9401", today)
		AssertEq(pe.lowest, 3000, "lowest from the stored day")
		AssertEq(pe.typical, 4500, "market from the stored day")
		AssertEq(pe.typicalSource, "stored", "market source stored")
		AssertEq(pe.typicalAgeDays, 0, "market age")
		AssertEq(pe.longTerm, 4200, "longTerm from the stored day")
		AssertEq(pe.longTermSource, "stored", "longTerm source stored")
		AssertEq(pe.demand, nil, "no demand without the provider")
		AssertEq(pe.demandSource, nil, "no demand source without the provider")
		AssertEq(pe.ageDays, 0, "ageDays is the age of the reference: the lowest")
		local ref, age, tag = PE.GetReference("i:9401", { nowDay = today })
		AssertEq(ref, 3000, "reference is the latest lowest; the market is only the fallback")
		AssertEq(age, 0, "reference age")
		AssertEq(tag, "lowest", "tagged lowest")
	end)
end)

Test("Stale local data: a day older than 14 days feeds nothing, and a reference past maxAgeDays is ignored", function()
	Fresh()
	WithoutProvider(function()
		local today = H.TodayKey()
		H.RecordScan("i:9501", 2000, 4, 2, today - 20)
		H.RecordSnapshot("i:9502", 1000, 1500, 1200, today - 20)
		local old = PE.GetPrice("i:9501", today)
		AssertEq(old.lowest, nil, "a 20-day-old scan feeds no lowest")
		AssertEq(PE.GetPrice("i:9502", today).typical, nil, "a 20-day-old stored day feeds no market")
		AssertEq(PE.GetReference("i:9502", { nowDay = today }), nil, "no reference from it")

		H.RecordScan("i:9503", 2000, 4, 2, today - 10)
		AssertEq(PE.GetReference("i:9503", { nowDay = today, maxAgeDays = 7 }), nil, "10-day-old reference past a 7-day limit")
		local ref, age, tag = PE.GetReference("i:9503", { nowDay = today, maxAgeDays = 30 })
		AssertEq(ref, 2000, "the same value is used within the limit")
		AssertEq(age, 10, "its age is 10 days")
		AssertEq(tag, "lowest", "tagged lowest")
	end)
end)

Test("Provider data: typical comes from the pricebook, the reference is the latest lowest and typical keeps its own age", function()
	Fresh()
	local adapter = Agio.MarketProvider
	adapter.ResetForTests()
	local now = _G.time()
	TestAddonNs.PricebookClientStatus = { last_sync_unix = now - 2 * 86400 }
	TestPricebook.Set(TestAddonNs, { [9701] = { typical = 1024 } })
	local today = H.TodayKey()
	H.RecordScan("i:9701", 2000, 4, 2, today)
	local pe = PE.GetPrice("i:9701", today)
	AssertEq(pe.typical, 1024, "typical from the pricebook")
	AssertEq(pe.typicalSource, "provider", "typical source provider")
	AssertEq(pe.lowest, 2000, "lowest from the local scan")
	AssertEq(pe.lowestAgeDays, 0, "lowest is from today")
	AssertEq(pe.typicalAgeDays, 2, "the pricebook was synced 2 days ago")
	AssertEq(pe.typicalAgeDays, PE.ProviderAgeDays(), "typical age is the pricebook's age")
	AssertEq(pe.ageDays, pe.lowestAgeDays, "ageDays follows the reference it reports: the lowest")
	AssertEq(pe.quantity, 4, "local units kept alongside")
	local ref, age, tag = PE.GetReference("i:9701", { nowDay = today })
	AssertEq(ref, 2000, "reference is the latest lowest (today's scan), not the typical")
	AssertEq(age, pe.lowestAgeDays, "reference age is the lowest age")
	AssertEq(tag, "lowest", "tagged lowest")
	TestAddonNs.PricebookClientStatus = nil
	TestPricebook.Clear(TestAddonNs)
	adapter.ResetForTests()
end)

Test("GetAvailability: reports the provider and the pricebook history when present, and nothing when absent", function()
	Fresh()
	local now = _G.time()
	WithoutProvider(function()
		TestPricebookHistory.Clear(TestAddonNs)
		local none = PE.GetAvailability()
		AssertEq(none.provider, false, "provider absent")
		AssertEq(none.pricebookHistory, false, "history absent")
		AssertEq(none.typical, false, "market absent")

		TestPricebookHistory.Set(TestAddonNs, { [9803] = { daily = { { key = H.TodayKey(), lowest = 1000, typical = 1100 } } } })
		local withHistory = PE.GetAvailability()
		AssertEq(withHistory.pricebookHistory, true, "history present")
		AssertEq(withHistory.typical, true, "market available from the history")
		AssertEq(withHistory.demand, false, "demand is not in the history")
		AssertEq(withHistory.longTerm, false, "longTerm is not in the history")
		AssertEq(withHistory.provider, false, "provider still absent")
		TestPricebookHistory.Clear(TestAddonNs)
	end)

	local adapter = Agio.MarketProvider
	adapter.ResetForTests()
	TestAddonNs.PricebookClientStatus = { last_sync_unix = now - 2 * 86400 }
	TestPricebook.Set(TestAddonNs, { [9802] = { typical = 1024 } })
	local withProvider = PE.GetAvailability()
	AssertEq(withProvider.provider, true, "provider present")
	AssertEq(withProvider.providerAgeDays, 2, "pricebook synced 2 days ago")
	AssertEq(withProvider.typical, true, "typical available from the pricebook")
	TestAddonNs.PricebookClientStatus = nil
	TestPricebook.Clear(TestAddonNs)
	adapter.ResetForTests()
end)

Test("Cost and sell values: the cheaper of the NPC price and the reference; NPC alone; nothing when none", function()
	Fresh()
	WithoutProvider(function()
		local today = H.TodayKey()
		Agio.VendorItems.Record(9901, 500, 1, false)
		H.RecordScan("i:9901", 2000, 4, 2, today)
		local cost, channel, age = PE.GetCostValue("i:9901", { nowDay = today })
		AssertEq(cost, 500, "NPC cheaper than the reference")
		AssertEq(channel, "npc", "channel npc")
		AssertEq(age, nil, "NPC has no age")

		Agio.VendorItems.Record(9902, 900, 1, false)
		H.RecordScan("i:9902", 100, 4, 2, today)
		cost, channel, age = PE.GetCostValue("i:9902", { nowDay = today })
		AssertEq(cost, 100, "reference cheaper than the NPC")
		AssertEq(channel, "auction", "channel auction")
		AssertEq(age, 0, "reference age")

		Agio.VendorItems.Record(9903, 700, 1, false)
		cost, channel = PE.GetCostValue("i:9903", { nowDay = today })
		AssertEq(cost, 700, "only the NPC exists")
		AssertEq(channel, "npc", "channel npc")

		cost, channel = PE.GetCostValue("i:9901", { nowDay = today, vendorBuyFallback = 300 })
		AssertEq(cost, 300, "a cheaper fallback NPC price wins")
		AssertEq(channel, "npc", "still the NPC channel")

		WithSellPrice(9904, 300, function()
			local sell, sellChannel = PE.GetSellValue("i:9904", { nowDay = today })
			AssertEq(sell, 300, "NPC sell price when there is no reference")
			AssertEq(sellChannel, "npc", "channel npc")
			H.RecordScan("i:9904", 400, 1, 1, today)
			sell, sellChannel, age = PE.GetSellValue("i:9904", { nowDay = today })
			AssertEq(sell, 400, "the reference beats the NPC sell price")
			AssertEq(sellChannel, "auction", "channel auction")
			AssertEq(age, 0, "reference age")
			AssertEq(PE.GetVendorInfo("i:9904").sell, 300, "NPC sell is still reported")
		end)

		cost, channel, age = PE.GetCostValue("i:9905", { nowDay = today })
		AssertEq(cost, 0, "no cost when nothing exists")
		AssertEq(channel, nil, "no channel")
		AssertEq(age, nil, "no age")
		sell, channel, age = PE.GetSellValue("i:9905", { nowDay = today })
		AssertEq(sell, 0, "no sale value when nothing exists")
		AssertEq(channel, nil, "no channel")
		AssertEq(age, nil, "no age")

		H.RecordScan("i:9906", 100, 1, 1, today - 10)
		cost, channel = PE.GetCostValue("i:9906", { nowDay = today, maxAgeDays = 7 })
		AssertEq(cost, 0, "a reference past the age limit is not a cost")
		AssertEq(channel, nil, "no channel")
	end)
end)

Test("Vendor sell price: the client's item data (GetItemInfo, 11th result) through PriceEngine; 0 is no NPC sale", function()
	Fresh()
	WithoutProvider(function()
		local today = H.TodayKey()
		AssertEq(Agio.ItemCatalog.Get(7101), nil, "the item catalog does not hold 7101, so the client's item data is the source")

		WithSellPrice(7101, 2500, function()
			AssertEq(PE.GetVendorInfo("i:7101").sell, 2500, "the 11th result of GetItemInfo is the NPC sell price")
			local sell, channel, age = PE.GetSellValue("i:7101", { nowDay = today })
			AssertEq(sell, 2500, "with no reference the NPC sell price is the value")
			AssertEq(channel, "npc", "channel npc")
			AssertEq(age, nil, "the NPC price has no age")
		end)

		WithSellPrice(7102, 0, function()
			AssertEq(PE.GetVendorInfo("i:7102").sell, 0, "0 means the NPC does not buy the item")
			local sell, channel, age = PE.GetSellValue("i:7102", { nowDay = today })
			AssertEq(sell, 0, "no NPC sale and no reference: no value")
			AssertEq(channel, nil, "no channel")
			AssertEq(age, nil, "no age")
		end)

		AssertEq(PE.GetVendorInfo("i:7103").sell, 0, "an item the client does not know has no NPC sell price")
	end)
end)

Test("Source guard: the price engine reaches the provider only through ProviderAdapter", function()
	local f = assert(io.open("Agio/Core/PriceEngine.lua", "r"), "cannot open PriceEngine.lua")
	local src = f:read("*a")
	f:close()
	local named = 0
	for _ in src:gmatch("Agio%.MarketProvider") do
		named = named + 1
	end
	AssertEq(named, 1, "PriceEngine names the market provider on exactly one line")
	AssertTrue(src:find("local function ProviderAdapter()", 1, true) ~= nil, "the single adapter-access function exists")
end)

end
