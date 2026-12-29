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
end
