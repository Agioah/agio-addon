-- Offline tests of the usual price (Agio_History/UsualPrice.lua, PriceEngine.GetUsualPrice / GetScanDays / GetMarketValue /
-- HasMarketData) and of the Sniper's reference and data notice (SniperEngine): only a complete Full Scan writes the usual price,
-- the reference is the market value else the usual price (never the latest lowest), the median of the last 14 days, the 14-day
-- limit, the same-day replace, the neutral house apart, and the two notices by the number of scan days.
-- Loaded by tests/run.lua: assert(loadfile("../tests/usual_price.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local UP = Agio.UsualPrice
	local PE = Agio.PriceEngine
	local Engine = Agio.MODULES.SniperEngine
	local Bridge = Agio.MarketProvider
	local AH = Agio.AH
	local Scanner = Agio.AuctionScanner

	local DAY = 86400
	local DAY0 = 20440 -- the UTC day key of NOW
	local NOW = DAY0 * DAY + 43200
	local SCOPE = "us.normal"
	local NEUTRAL, HORDE = "neutral", "horde"
	local KEY = "i:990100"
	local BUCKET = SCOPE .. "." .. NEUTRAL

	-- The stamp of a reading `ago` days before today (mid-day, UTC).
	local function Stamp(ago)
		return (DAY0 - ago) * DAY + 3600
	end

	-- Runs fn with a fresh saved global of the history addon (AgioHistoryUsual), a fixed clock, the active scope, the open house
	-- and the player's house stubbed, all restored after. `open` is the open house (nil when closed).
	local function WithEnv(open, fn)
		local savedStore, savedTime = _G.AgioHistoryUsual, _G.time
		local savedScope, savedOpen, savedPlayer = Bridge.GetActiveRegionRuleset, AH.GetOpenHouseKey, AH.PlayerHouseKey
		_G.AgioHistoryUsual = {}
		-- The Full Scan cooldown of the previous test (its stamp) would refuse this one: cleared here, restored after.
		local meta = Agio.History365.EnsureDB().meta
		local savedLast = meta.lastFullScanAt
		meta.lastFullScanAt = nil
		_G.time = function() return NOW end
		Bridge.GetActiveRegionRuleset = function() return SCOPE end
		AH.GetOpenHouseKey = function() return open end
		AH.PlayerHouseKey = function() return HORDE end
		UP.ResetForTests()
		local ok, err = pcall(fn)
		_G.AgioHistoryUsual, _G.time = savedStore, savedTime
		meta.lastFullScanAt = savedLast
		Bridge.GetActiveRegionRuleset, AH.GetOpenHouseKey, AH.PlayerHouseKey = savedScope, savedOpen, savedPlayer
		UP.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with one PriceEngine function replaced, restored after.
	local function WithStub(name, replacement, fn)
		local saved = PE[name]
		PE[name] = replacement
		local ok, err = pcall(fn)
		PE[name] = saved
		if not ok then
			error(err, 0)
		end
	end

	Test("Usual price: the median of the lowest prices of the last days (odd and even count)", function()
		WithEnv(NEUTRAL, function()
			UP.RecordFor(NEUTRAL, KEY, 1000, Stamp(2))
			UP.RecordFor(NEUTRAL, KEY, 3000, Stamp(1))
			UP.RecordFor(NEUTRAL, KEY, 2000, Stamp(0))
			local copper, days = PE.GetUsualPrice(KEY, { house = NEUTRAL })
			AssertEq(copper, 2000, "three days: the middle value")
			AssertEq(days, 3, "three days counted")
			UP.RecordFor(NEUTRAL, KEY, 4000, Stamp(3))
			copper, days = PE.GetUsualPrice(KEY, { house = NEUTRAL })
			AssertEq(copper, 2500, "four days: the mean of the two middle values")
			AssertEq(days, 4, "four days counted")
		end)
	end)

	Test("Usual price: a single day is enough, and a lot under it is found and passes the check", function()
		WithEnv(NEUTRAL, function()
			UP.RecordFor(NEUTRAL, KEY, 1000, Stamp(0))
			AssertEq(Engine.ResolveMarketPriceForTests(KEY), 1000, "the reference is the usual price of the one day")
			local ok, reason = Engine.CheckBuy({ unitPrice = 700, count = 1, typical = 1000, buyout = 700 }, { maxPct = 80 })
			AssertEq(ok, true, "70 % of the usual price passes the 80 % threshold: " .. tostring(reason))
		end)
	end)

	Test("Usual price: a browse never becomes its own reference (the latest lowest is not the reference)", function()
		WithEnv(NEUTRAL, function()
			Agio.HouseLatest.RouteReading(KEY, 500)
			AssertEq(Engine.ResolveMarketPriceForTests(KEY), 0, "a browse alone gives no reference")
			AssertEq(UP.ScanDays(NEUTRAL), 0, "a browse is not a scan day")
			UP.RecordFor(NEUTRAL, KEY, 1000, Stamp(0))
			Agio.HouseLatest.RouteReading(KEY, 300)
			AssertEq(Engine.ResolveMarketPriceForTests(KEY), 1000, "a browse at a lower price does not move the reference")
		end)
	end)

	Test("Usual price: the market value (typical) wins over the usual price", function()
		WithEnv(NEUTRAL, function()
			UP.RecordFor(NEUTRAL, KEY, 1000, Stamp(0))
			WithStub("GetMarketValue", function() return 1500, 0 end, function()
				AssertEq(Engine.ResolveMarketPriceForTests(KEY), 1500, "typical first")
			end)
			WithStub("GetMarketValue", function() return nil, nil end, function()
				AssertEq(Engine.ResolveMarketPriceForTests(KEY), 1000, "no typical: the usual price")
			end)
		end)
	end)

	Test("Usual price: at most 14 days per item; the oldest day drops and a later scan of a day replaces its copper", function()
		WithEnv(NEUTRAL, function()
			for ago = 14, 0, -1 do
				UP.RecordFor(NEUTRAL, KEY, 100 + ago, Stamp(ago))
			end
			local text = _G.AgioHistoryUsual.usualLow[BUCKET][KEY]
			local entries = 0
			for _ in string.gmatch(text, "[^,]+") do
				entries = entries + 1
			end
			AssertEq(entries, 14, "fifteen days written, fourteen kept")
			-- The oldest day (copper 114) is the one that dropped: the kept values are 100 to 113, their median 106.
			local copper, days = PE.GetUsualPrice(KEY, { house = NEUTRAL })
			AssertEq(copper, 106, "the oldest day dropped: the median of 100 to 113")
			AssertEq(days, 14, "fourteen days in the window")
		end)
	end)

	Test("Usual price: a later complete scan of the same day replaces that day's copper", function()
		WithEnv(NEUTRAL, function()
			UP.RecordFor(NEUTRAL, KEY, 1000, Stamp(0))
			UP.RecordFor(NEUTRAL, KEY, 800, Stamp(0) + 600)
			local copper, days = PE.GetUsualPrice(KEY, { house = NEUTRAL })
			AssertEq(copper, 800, "the same day keeps one value, the later one")
			AssertEq(days, 1, "one day")
		end)
	end)

	Test("Usual price: a day older than 14 days is ignored and counts as no scan day", function()
		WithEnv(NEUTRAL, function()
			UP.RecordFor(NEUTRAL, KEY, 1000, Stamp(14))
			AssertEq(PE.GetUsualPrice(KEY, { house = NEUTRAL }), nil, "the 15th day back is outside the window")
			AssertEq(UP.ScanDays(NEUTRAL), 0, "no scan day in the window")
			UP.MarkScanDay(NEUTRAL, Stamp(13))
			AssertEq(UP.ScanDays(NEUTRAL), 1, "the 14th day back is inside the window")
		end)
	end)

	Test("Usual price: the neutral house and the faction house never mix", function()
		WithEnv(NEUTRAL, function()
			UP.RecordFor(NEUTRAL, KEY, 1000, Stamp(0))
			UP.MarkScanDay(NEUTRAL, Stamp(0))
			AssertEq(PE.GetUsualPrice(KEY, { house = HORDE }), nil, "the faction house has no usual price")
			AssertEq(PE.GetScanDays(HORDE), 0, "the faction house has no scan day")
			AssertEq(PE.GetScanDays(NEUTRAL), 1, "the neutral house has its scan day")
		end)
	end)

	Test("Usual price: browses, searches and reads never write it (only a complete Full Scan does)", function()
		WithEnv(NEUTRAL, function()
			Agio.HouseLatest.RouteReading(KEY, 500)
			Agio.HouseLatest.RouteAbsent(KEY)
			local store = _G.AgioHistoryUsual
			AssertEq(store.usualLow == nil or store.usualLow[BUCKET] == nil, true, "no usual price after browses and searches")
			AssertEq(store.usualLowDays == nil or store.usualLowDays[BUCKET] == nil, true, "no scan day after browses and searches")
		end)
	end)

	Test("Usual price: a complete Full Scan writes the usual price and the scan day of its house", function()
		WithEnv(NEUTRAL, function()
			Agio.AH.Gate.SetStateForTests(true, false)
			local ok, err = pcall(function()
				local res = Scanner.ProcessReplicateItemsForTests({
					{ itemID = 990100, count = 2, buyoutPrice = 2000 },
					{ itemID = 990101, count = 1, buyoutPrice = 600 },
				}, Stamp(5))
				AssertEq(res.ok, true, "the complete scan runs")
			end)
			if not ok then
				error(err, 0)
			end
			AssertEq(PE.GetUsualPrice(KEY, { house = NEUTRAL }), 1000, "the unit price of the complete scan")
			AssertEq(PE.GetScanDays(NEUTRAL), 1, "the scan day is counted")
			AssertEq(PE.GetScanDays(HORDE), 0, "the faction house gets nothing")
		end)
	end)

	Test("Usual price: while the history addon is not loaded the reads give nil and 0", function()
		WithEnv(NEUTRAL, function()
			UP.RecordFor(NEUTRAL, KEY, 1000, Stamp(0))
			UP.MarkScanDay(NEUTRAL, Stamp(0))
			local saved = Agio.UsualPrice
			Agio.UsualPrice = nil
			local ok, err = pcall(function()
				local copper, days = PE.GetUsualPrice(KEY, { house = NEUTRAL })
				AssertEq(copper, nil, "no usual price without the addon")
				AssertEq(days, 0, "no days without the addon")
				AssertEq(PE.GetScanDays(NEUTRAL), 0, "no scan days without the addon")
			end)
			Agio.UsualPrice = saved
			if not ok then
				error(err, 0)
			end
			AssertEq(PE.GetScanDays(NEUTRAL), 1, "the addon's data is back when it is loaded")
		end)
	end)

	Test("Usual price: a neutral Full Scan loads the history addon before it writes", function()
		WithEnv(NEUTRAL, function()
			local savedEnsure = Agio.HistoryStore.Ensure
			local reasons = {}
			Agio.HistoryStore.Ensure = function(reason)
				reasons[#reasons + 1] = reason
				return true
			end
			Agio.AH.Gate.SetStateForTests(true, false)
			local ok, err = pcall(function()
				local res = Scanner.ProcessReplicateItemsForTests({ { itemID = 990100, count = 1, buyoutPrice = 900 } }, Stamp(6))
				AssertEq(res.ok, true, "the complete scan runs")
			end)
			Agio.HistoryStore.Ensure = savedEnsure
			if not ok then
				error(err, 0)
			end
			AssertEq(reasons[1], "fullscan.replicate", "the scan asks for the addon before the first row")
			AssertEq(PE.GetUsualPrice(KEY, { house = NEUTRAL }), 900, "the neutral price is written")
		end)
	end)

	Test("Sniper data notice: none without a scan, a short one with one or two days, none with three or with market data", function()
		WithEnv(NEUTRAL, function()
			WithStub("HasMarketData", function() return false end, function()
				AssertEq(Engine.GetDataNotice(), "first", "no scan day: the Full Scan hint")
				UP.MarkScanDay(NEUTRAL, Stamp(1))
				AssertEq(Engine.GetDataNotice(), "few", "one day: the imprecise-data line")
				UP.MarkScanDay(NEUTRAL, Stamp(0))
				AssertEq(Engine.GetDataNotice(), "few", "two days: still the imprecise-data line")
				UP.MarkScanDay(NEUTRAL, Stamp(2))
				AssertEq(Engine.GetDataNotice(), nil, "three days: no text")
			end)
			WithStub("HasMarketData", function() return true end, function()
				AssertEq(Engine.GetDataNotice(), nil, "market data active: no text, even with no scan day")
			end)
		end)
		WithEnv(nil, function()
			AssertEq(Engine.GetDataNotice(), nil, "the Auction House closed: no text")
		end)
	end)
end
