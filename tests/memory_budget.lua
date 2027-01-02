-- Offline tests of the memory budget (AGENTS.md, "game memory"): a pass over a whole catalogue keeps little in memory. Synthetic
-- items only. Loaded by tests/run.lua:
--   assert(loadfile("../tests/memory_budget.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local FIRST_ID, ITEMS = 960001, 2000
	local BUDGET_KB = 6 * 1024 -- what a pass over the catalogue may leave in memory

	local function UsedKB()
		collectgarbage("collect")
		collectgarbage("collect")
		return collectgarbage("count")
	end

	-- Runs fn with a history of ITEMS items, 80 points each (about 25 MB if every item stayed decoded).
	local function WithHistory(fn)
		local ns = _G.TestAddonNs
		local before = ns.PricebookHistory
		local daily, hourly = {}, {}
		for i = 1, 56 do
			daily[i] = { key = 20000 + i, lowest = 1000 + i, typical = 1200 + i, listings = i }
		end
		for i = 1, 24 do
			hourly[i] = { key = 480000 + i, lowest = 1000 + i, typical = 1200 + i, listings = i }
		end
		local items = {}
		for i = 1, ITEMS do
			items[FIRST_ID + i - 1] = { hourly = hourly, daily = daily }
		end
		_G.TestPricebookHistory.Set(ns, items, nil, { all_items = true })
		local ok, err = pcall(fn)
		ns.PricebookHistory = before
		if not ok then
			error(err, 0)
		end
	end

	Test("Memory: reading the history of every item keeps only a few decoded", function()
		WithHistory(function()
			local before = UsedKB()
			for i = 1, ITEMS do
				local points = Agio.MarketProvider.GetHistoryPoints("i:" .. (FIRST_ID + i - 1))
				assert(points and #points.daily == 56, "the history is read")
			end
			local grown = UsedKB() - before
			AssertTrue(grown < BUDGET_KB, string.format("a pass over %d items keeps %.0f KB (limit %d)", ITEMS, grown, BUDGET_KB))
		end)
	end)

	Test("Memory: the prices a list orders by keep no history", function()
		WithHistory(function()
			local before = UsedKB()
			for i = 1, ITEMS do
				Agio.PriceEngine.GetListPrices("i:" .. (FIRST_ID + i - 1))
			end
			local grown = UsedKB() - before
			AssertTrue(grown < BUDGET_KB / 2, string.format("the pass keeps %.0f KB (limit %d)", grown, BUDGET_KB / 2))
		end)
	end)

	-- A real install: three houses of 57,600 rows (49,700 of them variants) and the history of 7,900 items.
	local PARTS_LIMIT_MB = 10

	Test("Memory: the prices of three houses and the history take under 10 MB once they are packed", function()
		local Rows = Agio.PriceRows
		local seed = 11
		local function Random(n)
			seed = (seed * 48271) % 2147483647
			return seed % n
		end
		local function Row()
			local low = 1 + Random(900000)
			return string.format("%d,%d,%d,%.1f,%d,%d,%d,%d", low, low + Random(90000), low + Random(90000), Random(500) / 10, 1 + Random(60),
				20818 - Random(30), low + Random(9000), 499650 - Random(700))
		end
		local function House()
			local data = {}
			for i = 1, 7900 do
				data[20 + i * 31] = Row()
			end
			for i = 1, 49700 do
				data[(20 + (1 + i % 1500) * 31) .. ":" .. (1000 + i)] = Row()
			end
			return data
		end
		local function History()
			local items = {}
			for i = 1, 7900 do
				local low, parts = 1 + Random(900000), { {}, {} }
				for list = 1, 2 do
					for k = 1, list == 1 and 13 or 64 do
						low = math.max(1, low + Random(2001) - 1000)
						parts[list][k] = string.format("%d,%d,%d,%d", (list == 1 and 499600 or 20720) + k, low, low + Random(3000), Random(60))
					end
				end
				items[20 + i * 31] = table.concat(parts[1], ";") .. "|" .. table.concat(parts[2], ";")
			end
			return items
		end
		local function Step() end
		-- Packing makes many short texts, and Lua's own table of texts only halves once per collection: it is counted when it is
		-- back to its size, with the raw rows gone.
		local function SettledMB()
			for _ = 1, 12 do
				collectgarbage("collect")
			end
			return collectgarbage("count") / 1024
		end
		local raw, all, empty = 0, {}, SettledMB()
		for part = 1, 4 do
			local history = part == 4
			local before = SettledMB()
			local data = history and History() or House()
			raw = raw + SettledMB() - before
			local rows = history and Rows.PackHistory(data, Step) or not history and Rows.Pack(data, 8, Step)
			AssertTrue(Rows.IsPacked(rows) and Rows.Count(rows) == (history and 7900 or 57600), "part " .. part .. " is packed whole")
			all[part] = rows
		end
		local packed = SettledMB() - empty
		AssertEq(#all, 4, "the four parts are in memory")
		AssertTrue(raw > PARTS_LIMIT_MB, string.format("the same data as Agio Sync writes it is over the limit (%.1f MB)", raw))
		AssertTrue(packed < PARTS_LIMIT_MB, string.format("packed it takes %.1f MB (limit %d)", packed, PARTS_LIMIT_MB))
	end)
end
