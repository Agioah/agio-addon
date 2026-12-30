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

	-- #215: DealsModel.EstimateDeposit reuses Agio.AH.Post.CalculateDeposit without changing profit
	Test("market marks #215: DealsModel.EstimateDeposit reuses Sell deposit rule", function()
		AssertEq(DealsModel.DEPOSIT_HOURS, 8, "DEPOSIT_HOURS is 8")
		local prevAH = Agio.AH
		local prevItemInfo = Agio.ItemInfo
		local called = nil
		Agio.ItemInfo = {
			MaxStack = function(id)
				return id == 70001 and 20 or 1
			end,
		}
		Agio.AH = {
			Post = {
				CalculateDeposit = function(loc, isComm, itemID, dur, qty)
					called = { loc = loc, isComm = isComm, itemID = itemID, dur = dur, qty = qty }
					if isComm then
						return 47500, true
					end
					return 100, false
				end,
			},
		}
		local ok, err = pcall(function()
			local commDep = DealsModel.EstimateDeposit({ id = 70001 })
			AssertEq(commDep, 47500, "commodity deposit returned")
			AssertTrue(called ~= nil and called.isComm == true and called.dur == 8 and called.qty == 1, "called CalculateDeposit(nil, true, id, 8, 1)")

			local gearDep = DealsModel.EstimateDeposit({ id = 70002 })
			AssertEq(gearDep, nil, "unknown deposit returns nil")
			AssertTrue(called.isComm == false, "non-commodity passed false")

			AssertEq(DealsModel.EstimateDeposit(nil), nil, "nil row returns nil")
		end)
		Agio.AH = prevAH
		Agio.ItemInfo = prevItemInfo
		if not ok then
			error(err, 0)
		end
	end)

	-- #217: PriceEngine.GetBestTime minimum days and real prices only
	Test("market marks #217: GetBestTime enforces 14-day weekday and 3-day hour thresholds", function()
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
					{ at = (nowDay - 1) * 24 + 2, typical = 900 },
					{ at = (nowDay - 1) * 24 + 8, typical = 1200 },
					{ at = nowDay * 24 + 2, typical = 950 },
				}
			end
			return {}
		end
		local ok1, err1 = pcall(function()
			local bt = PE.GetBestTime("i:71001", nowDay, nowHour)
			AssertEq(bt.hasDays, false, "5 days < 14")
			AssertEq(bt.dayCount, 5, "dayCount 5")
			AssertEq(bt.minDays, 14, "minDays 14")
			AssertEq(bt.hasHours, false, "2 days < 3")
			AssertEq(bt.hourDayCount, 2, "hourDayCount 2")
			AssertEq(bt.minHourDays, 3, "minHourDays 3")
		end)

		-- Case 2: enough data (14 daily points, 3 local days of hourly buckets)
		PE.GetSeries = function(_, range)
			if range == "90D" then
				local out = {}
				for i = 0, 13 do
					local day = nowDay - i
					-- Make every Tuesday (wday 3) cheap (800) and every Sunday (wday 1) high (1200), others 1000.
					local wday = ((day + 4) % 7) + 1
					if type(_G.date) == "function" then
						local t = _G.date("*t", day * 86400 + 43200)
						if type(t) == "table" and t.wday then
							wday = t.wday
						end
					end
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
			AssertEq(bt.buyDay, 3, "Tuesday cheapest")
			AssertEq(bt.sellDay, 1, "Sunday highest")
			AssertTrue(bt.buyDayPct < 0, "buyDayPct negative")
			AssertTrue(bt.sellDayPct > 0, "sellDayPct positive")
			AssertEq(bt.hasHours, true, "3 days enables hours")
			AssertEq(bt.hourDayCount, 3, "hourDayCount 3")
			AssertTrue(bt.buyBucketPct < 0, "buyBucketPct negative")
		end)

		PE.GetSeries = prevGetSeries
		if not ok1 then error(err1, 0) end
		if not ok2 then error(err2, 0) end
	end)

	-- #224: PriceEngine.GetOwnSalesPerDay counts each sale once, requires >= 3 sales, reads last 14 days
	Test("market marks #224: GetOwnSalesPerDay deduplicates and enforces 3-sale threshold", function()
		local nowSec = 20000 * 86400 + 43200
		local fakeEntries = {
			{ kind = "sale", itemKey = "i:72001", qty = 10, total = 1000, ts = nowSec - 1000, char = "Alt", buyer = "B1" },
			-- Exact duplicate sale: must be counted once
			{ kind = "sale", itemKey = "i:72001", qty = 10, total = 1000, ts = nowSec - 1000, char = "Alt", buyer = "B1" },
			{ kind = "sale", itemKey = "i:72001", qty = 4, total = 400, ts = nowSec - 5000, char = "Alt", buyer = "B2" },
			-- Non-sale entry: ignored
			{ kind = "buy", itemKey = "i:72001", qty = 20, total = 1500, ts = nowSec - 6000, char = "Alt", buyer = "B3" },
		}
		local askedFrom, askedTo = nil, nil
		PE.RegisterOwnSalesReader(function(fromDay, toDay)
			askedFrom, askedTo = fromDay, toDay
			return fakeEntries
		end)
		local ok, err = pcall(function()
			-- Only 2 distinct sales so far -> nil, 2
			local rate, count = PE.GetOwnSalesPerDay("i:72001", nowSec)
			AssertEq(rate, nil, "below 3 distinct sales returns nil")
			AssertEq(count, 2, "duplicate sale counted once")
			AssertEq(askedTo - askedFrom, 13, "14-day inclusive range")

			-- Add a 3rd distinct sale (total 28 units / 14 days = 2.0/day)
			fakeEntries[#fakeEntries + 1] = {
				kind = "sale", itemKey = "i:72001", qty = 14, total = 1400, ts = nowSec - 9000, char = "Alt", buyer = "B4",
			}
			rate, count = PE.GetOwnSalesPerDay("i:72001", nowSec)
			AssertEq(count, 3, "3 distinct sales")
			AssertEq(rate, 2, "28 units / 14 days = 2")
		end)
		PE.RegisterOwnSalesReader(nil)
		if not ok then
			error(err, 0)
		end
	end)
end
