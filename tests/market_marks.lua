-- Offline tests for market marks (#216, #215, #217, #224).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PE = Agio.PriceEngine
	local DealsModel = Agio.Deals.Model

	-- #216: PriceEngine.IsSlowSeller
	Test("market marks #216: IsSlowSeller marks only known positive rates below 1", function()
		AssertEq(PE.SLOW_SALES_PER_DAY, 1, "SLOW_SALES_PER_DAY")
		AssertEq(PE.IsSlowSeller(nil), false, "nil is unknown, not slow")
		AssertEq(PE.IsSlowSeller(0), false, "0 is unknown, not slow")
		AssertEq(PE.IsSlowSeller(-0.5), false, "negative is not slow")
		AssertEq(PE.IsSlowSeller(0.01), true, "0.01 is slow")
		AssertEq(PE.IsSlowSeller(0.99), true, "0.99 is slow")
		AssertEq(PE.IsSlowSeller(1), false, "1 is not slow")
		AssertEq(PE.IsSlowSeller(4.2), false, "4.2 is not slow")
	end)

	-- #215: DealsModel.EstimateDeposit reuses Sell deposit rule ONLY when destHouse is open
	Test("market marks #215: DealsModel.EstimateDeposit requires destination to be open house", function()
		AssertEq(DealsModel.DEPOSIT_HOURS, 8, "DEPOSIT_HOURS is 8")
		local prevAH = Agio.AH
		local prevItemInfo = Agio.ItemInfo
		local openHouse = nil
		local called = nil
		local keyInfo = {}
		Agio.ItemInfo = {
			MaxStack = function(id)
				return id == 70002 and 1 or 20
			end,
		}
		Agio.AH = {
			GetOpenHouseKey = function()
				return openHouse
			end,
			Api = {
				MakeItemKey = function(id, lvl, suf)
					return { itemID = id, itemLevel = lvl or 0, itemSuffix = suf or 0 }
				end,
				GetItemKeyInfo = function(key)
					return keyInfo[key.itemID]
				end,
			},
			Post = {
				CalculateDeposit = function(loc, isComm, itemID, dur, qty)
					called = { loc = loc, isComm = isComm, itemID = itemID, dur = dur, qty = qty }
					if isComm then
						return 47500, true
					end
					if itemID == 70003 then
						return 1200, true
					end
					return 100, false
				end,
			},
		}
		local ok, err = pcall(function()
			-- No house open -> nil
			openHouse = nil
			AssertEq(DealsModel.EstimateDeposit({ id = 70001 }, "neutral"), nil, "no house open returns nil")
			AssertEq(called, nil, "CalculateDeposit not called when closed")

			-- Other house open -> nil
			openHouse = "horde"
			AssertEq(DealsModel.EstimateDeposit({ id = 70001 }, "neutral"), nil, "other house open returns nil")
			AssertEq(called, nil, "CalculateDeposit not called for another house")

			openHouse = "neutral"
			-- 1) Stackable commodity (client says isCommodity = true)
			keyInfo[70001] = { isCommodity = true }
			local commDep = DealsModel.EstimateDeposit({ id = 70001 }, "neutral")
			AssertEq(commDep, 47500, "commodity deposit returned when client reports isCommodity = true")
			AssertTrue(called ~= nil and called.isComm == true and called.dur == 8 and called.qty == 1, "called CalculateDeposit(nil, true, id, 8, 1)")

			-- 2) Stackable non-commodity (maxStack == 20, client says isCommodity = false)
			called = nil
			keyInfo[70003] = { isCommodity = false }
			local stackNonCommDep = DealsModel.EstimateDeposit({ id = 70003 }, "neutral")
			AssertEq(stackNonCommDep, 1200, "stackable non-commodity deposit uses isCommodity = false")
			AssertTrue(called ~= nil and called.isComm == false and called.dur == 8 and called.qty == 1, "stackable non-commodity passed false")

			-- 3) Unknown (client returns nil) -> nil, then known -> returns deposit
			called = nil
			keyInfo[70004] = nil
			AssertEq(DealsModel.EstimateDeposit({ id = 70004 }, "neutral"), nil, "unknown commodity status returns nil")
			AssertEq(called, nil, "CalculateDeposit not called while commodity status is unknown")
			keyInfo[70004] = { isCommodity = true }
			AssertEq(DealsModel.EstimateDeposit({ id = 70004 }, "neutral"), 47500, "returns deposit once client knows isCommodity")
			AssertTrue(called ~= nil and called.isComm == true, "passed true once known")

			-- Non-stackable item (maxStack == 1) is known not to be a commodity -> asks CalculateDeposit(nil, false, id, 8, 1)
			called = nil
			local gearDep = DealsModel.EstimateDeposit({ id = 70002 }, "neutral")
			AssertEq(gearDep, nil, "unknown deposit returns nil")
			AssertTrue(called ~= nil and called.isComm == false and called.dur == 8 and called.qty == 1, "non-commodity passed false")

			AssertEq(DealsModel.EstimateDeposit(nil, "neutral"), nil, "nil row returns nil")
		end)
		Agio.AH = prevAH
		Agio.ItemInfo = prevItemInfo
		if not ok then
			error(err, 0)
		end
	end)

	-- #217: PriceEngine.GetBestTime minimum days, weekday >= 2 dates, 3% spread, UTC day weekday
	Test("market marks #217: GetBestTime enforces thresholds, spread and stored weekday", function()
		local prevGetSeries = PE.GetSeries
		local nowDay = 20000
		local nowHour = nowDay * 24 + 12

		-- Case 1: too little data (5 daily points, 2 local days of hourly buckets)
		PE.GetSeries = function(_, range)
			if range == "90D" then
				local out = {}
				for i = 1, 5 do
					out[i] = { at = nowDay - i, typical = 1000 + i * 100 }
				end
				return out
			elseif range == "7D" then
				return {
					{ at = (nowDay - 1) * 24 + 6, typical = 900 },
					{ at = (nowDay - 1) * 24 + 12, typical = 1200 },
					{ at = nowDay * 24 + 6, typical = 950 },
				}
			end
			return {}
		end
		local ok1, err1 = pcall(function()
			local bt = PE.GetBestTime("i:71001", nowDay, nowHour)
			AssertEq(bt.hasDays, false, "5 days < 14")
			AssertEq(bt.daysFlat, false, "not flat when insufficient data")
			AssertEq(bt.dayCount, 5, "dayCount 5")
			AssertEq(bt.hasHours, false, "2 days < 3")
			AssertEq(bt.hoursFlat, false, "not flat when insufficient hour data")
			AssertEq(bt.hourDayCount, 2, "hourDayCount 2")
		end)

		-- Case 2: enough data with clear spread (>= 3%)
		PE.GetSeries = function(_, range)
			if range == "90D" then
				local out = {}
				for i = 0, 13 do
					local day = nowDay - i
					local wday = ((day + 4) % 7) + 1
					local p = (wday == 3) and 800 or ((wday == 1) and 1200 or 1000)
					out[#out + 1] = { at = day, typical = p }
				end
				return out
			elseif range == "7D" then
				local out = {}
				for d = 0, 2 do
					local base = (nowDay - d) * 24
					out[#out + 1] = { at = base + 6, typical = 1000 }
					out[#out + 1] = { at = base + 12, typical = 800 }
					out[#out + 1] = { at = base + 18, typical = 1200 }
				end
				return out
			end
			return {}
		end
		local ok2, err2 = pcall(function()
			local bt = PE.GetBestTime("i:71001", nowDay, nowHour)
			AssertEq(bt.hasDays, true, "14 days enables weekdays")
			AssertEq(bt.dayCount, 14, "dayCount 14")
			AssertEq(bt.buyDay, 3, "Tuesday cheapest (stored UTC weekday)")
			AssertEq(bt.sellDay, 1, "Sunday highest (stored UTC weekday)")
			AssertTrue(bt.buyDayPct < 0, "buyDayPct negative")
			AssertTrue(bt.sellDayPct > 0, "sellDayPct positive")
			AssertEq(bt.hasHours, true, "3 days enables hours")
			AssertEq(bt.hourDayCount, 3, "hourDayCount 3")
			AssertTrue(bt.buyBucketPct < 0, "buyBucketPct negative")
		end)

		-- Case 3: enough data, but spread < 3% -> flat flags set, no recommendation
		PE.GetSeries = function(_, range)
			if range == "90D" then
				local out = {}
				for i = 0, 13 do
					out[#out + 1] = { at = nowDay - i, typical = 1000 + (i % 2) * 10 }
				end
				return out
			elseif range == "7D" then
				local out = {}
				for d = 0, 2 do
					local base = (nowDay - d) * 24
					out[#out + 1] = { at = base + 6, typical = 1000 }
					out[#out + 1] = { at = base + 12, typical = 1010 }
					out[#out + 1] = { at = base + 18, typical = 1005 }
				end
				return out
			end
			return {}
		end
		local ok3, err3 = pcall(function()
			local bt = PE.GetBestTime("i:71001", nowDay, nowHour)
			AssertEq(bt.hasDays, false, "flat days do not recommend")
			AssertEq(bt.daysFlat, true, "daysFlat is true")
			AssertEq(bt.hasHours, false, "flat hours do not recommend")
			AssertEq(bt.hoursFlat, true, "hoursFlat is true")
		end)

		-- Case 4: single outlier day on a weekday with only 1 date cannot win
		PE.GetSeries = function(_, range)
			if range == "90D" then
				local out = {}
				-- 14 days total: 6 weekdays x 2 dates + 1 outlier Tuesday with only 1 date
				for i = 0, 13 do
					local day = nowDay - i
					local wday = ((day + 4) % 7) + 1
					if wday ~= 3 then
						out[#out + 1] = { at = day, typical = 1000 }
					end
				end
				-- Add 2 more non-Tuesday days to reach 14 days, then exactly 1 Tuesday outlier
				local d = nowDay - 14
				while #out < 13 do
					if (((d + 4) % 7) + 1) ~= 3 then
						out[#out + 1] = { at = d, typical = 1000 }
					end
					d = d - 1
				end
				local oneTuesday = nowDay
				while (((oneTuesday + 4) % 7) + 1) ~= 3 do
					oneTuesday = oneTuesday - 1
				end
				out[#out + 1] = { at = oneTuesday, typical = 100 }
				return out
			end
			return {}
		end
		local ok4, err4 = pcall(function()
			local bt = PE.GetBestTime("i:71001", nowDay, nowHour)
			AssertTrue(bt.buyDay ~= 3, "weekday with only 1 date cannot win")
			AssertEq(bt.daysFlat, true, "remaining weekdays are flat")
		end)

		PE.GetSeries = prevGetSeries
		if not ok1 then error(err1, 0) end
		if not ok2 then error(err2, 0) end
		if not ok3 then error(err3, 0) end
		if not ok4 then error(err4, 0) end
	end)

	-- #224: PriceEngine.GetOwnSalesPerDay counts every ledger sale row (including same-second identical sales)
	Test("market marks #224: GetOwnSalesPerDay counts every sale row and enforces 3-sale threshold", function()
		local nowSec = 20000 * 86400 + 43200
		local fakeEntries = {
			{ kind = "sale", itemKey = "i:72001", qty = 10, total = 1000, ts = nowSec - 1000, char = "Alt", buyer = "B1" },
			-- Second real sale in the same second with same item, amount and buyer: both count!
			{ kind = "sale", itemKey = "i:72001", qty = 10, total = 1000, ts = nowSec - 1000, char = "Alt", buyer = "B1" },
			-- Non-sale entry: ignored
			{ kind = "buy", itemKey = "i:72001", qty = 20, total = 1500, ts = nowSec - 6000, char = "Alt", buyer = "B3" },
		}
		local askedFrom, askedTo = nil, nil
		PE.RegisterOwnSalesReader(function(fromDay, toDay)
			askedFrom, askedTo = fromDay, toDay
			return fakeEntries
		end)
		local ok, err = pcall(function()
			-- 2 sale rows -> nil, 2
			local rate, count = PE.GetOwnSalesPerDay("i:72001", nowSec)
			AssertEq(rate, nil, "below 3 sales returns nil")
			AssertEq(count, 2, "both same-second sales counted")
			AssertEq(askedTo - askedFrom, 13, "14-day inclusive range")

			-- Add a 3rd sale (total 28 units / 14 days = 2.0/day)
			fakeEntries[#fakeEntries + 1] = {
				kind = "sale", itemKey = "i:72001", qty = 8, total = 800, ts = nowSec - 5000, char = "Alt", buyer = "B2",
			}
			rate, count = PE.GetOwnSalesPerDay("i:72001", nowSec)
			AssertEq(count, 3, "3 sales counted")
			AssertEq(rate, 2, "28 units / 14 days = 2")
		end)
		PE.RegisterOwnSalesReader(nil)
		if not ok then
			error(err, 0)
		end
	end)
end
