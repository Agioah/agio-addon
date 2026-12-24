-- Offline tests of the price refresh routing and waits: PriceRefresh.Dispatch (an answer goes to the run with its batch in
-- flight, a second listener in the same frame is taken once, a later frame is not), run.StartWhenFree (waits while the client
-- is busy and starts when it is free; a newer request, a stop or a start replaces the wait; refusals that are not waits fail at
-- once) and run.Reprioritise (the queued entries move to the front in their order; answered and in-flight entries stay).
-- The clock, the timers and the client are faked. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PR = Agio.MODULES.PriceRefresh

	-- A fake run for `owner`: the deps of PriceRefresh.New over a clock and a timer list. h.batches holds the item keys of every
	-- batch the run sent, h.applied the entries it priced. h.guardReason is what the guard answers; h.Advance(sec) moves the clock
	-- and runs the timers that are due.
	local function Harness(owner)
		local h = { clock = 100, timers = {}, batches = {}, applied = {} }
		h.guardReason = nil
		h.deps = {
			owner = owner,
			now = function() return h.clock end,
			after = function(sec, fn) h.timers[#h.timers + 1] = { at = h.clock + sec, fn = fn } end,
			send = function(itemKeys)
				local keys = {}
				for i = 1, #itemKeys do
					keys[i] = itemKeys[i].key
				end
				h.batches[#h.batches + 1] = keys
				return true
			end,
			apply = function(entry, copper) h.applied[#h.applied + 1] = { key = entry.key, copper = copper } end,
			guard = function() return h.guardReason end,
		}
		h.run = PR.New(h.deps)
		function h.Advance(sec)
			h.clock = h.clock + sec
			local ran = true
			while ran do
				ran = false
				local due, keep = {}, {}
				for _, t in ipairs(h.timers) do
					if t.at <= h.clock then due[#due + 1] = t else keep[#keep + 1] = t end
				end
				h.timers = keep
				for _, t in ipairs(due) do
					ran = true
					t.fn()
				end
			end
		end
		return h
	end

	-- `n` list entries with keys prefix1..prefixN, the shape PriceRefresh.Entries gives.
	local function Items(prefix, n)
		local list = {}
		for i = 1, n do
			list[i] = { key = prefix .. i, itemKey = { key = prefix .. i }, name = "Item " .. i }
		end
		return list
	end

	-- The browse results of a batch: every key with a minimum buyout of 100 copper.
	local function Browse(keys)
		local out = {}
		for i = 1, #keys do
			out[i] = { key = keys[i], minPrice = 100 }
		end
		return out
	end

	local function Joined(keys)
		return table.concat(keys, ",")
	end

	-- Runs fn(runs) and stops the runs it created, so no run stays on for the next test (also when fn fails).
	local function Scoped(fn)
		local runs = {}
		local ok, err = pcall(fn, runs)
		for _, r in ipairs(runs) do
			r.Stop("test_end")
		end
		if not ok then
			error(err, 0)
		end
	end

	Test("PriceRefresh.Dispatch: an answer goes to the run with its batch in flight and only that run prices it", function()
		Scoped(function(runs)
			local buy, quick = Harness("buy"), Harness("quick")
			runs[#runs + 1] = buy.run
			runs[#runs + 1] = quick.run
			AssertTrue(buy.run.Start(Items("b:", 3), "buy-tab"), "the buy run starts")
			AssertTrue(quick.run.Start(Items("q:", 2), "quick"), "the quick run starts")

			AssertEq(PR.Dispatch(Browse(quick.batches[1]), 100), true, "the quick batch answer is taken")
			AssertEq(#quick.applied, 2, "the quick run prices its two entries")
			AssertEq(#buy.applied, 0, "the buy run prices nothing from the quick answer")

			AssertEq(PR.Dispatch(Browse(buy.batches[1]), 101), true, "the buy batch answer is taken in a later frame")
			AssertEq(#buy.applied, 3, "the buy run prices its three entries")
			AssertEq(#quick.applied, 2, "the quick run is not priced again")
		end)
	end)

	Test("PriceRefresh.Dispatch: a second listener in the same frame gets true without pricing again; a later frame does not", function()
		Scoped(function(runs)
			local h = Harness("quick")
			runs[#runs + 1] = h.run
			AssertTrue(h.run.Start(Items("q:", 2), "quick"))
			AssertEq(PR.Dispatch(Browse(h.batches[1]), 100), true, "the first listener takes the answer")
			AssertEq(PR.Dispatch(Browse(h.batches[1]), 100), true, "the same frame: already taken")
			AssertEq(#h.applied, 2, "the answer is priced once")
			AssertEq(PR.Dispatch(Browse(h.batches[1]), 101), false, "a later frame is not the same answer")
		end)
	end)

	Test("PriceRefresh.Dispatch: an answer that no run waits for is not taken", function()
		Scoped(function()
			AssertEq(PR.Dispatch(Browse({ "nobody:1" }), 50), false, "no run on: the Categories list reads the answer")
			AssertEq(PR.Dispatch(Browse({ "nobody:1" }), nil), false, "no frame time and no run: not taken")
		end)
	end)

	Test("PriceRefresh.Dispatch: an empty answer and a foreign answer are never taken, not even in the frame of a taken answer", function()
		Scoped(function(runs)
			local h = Harness("quick")
			runs[#runs + 1] = h.run
			AssertTrue(h.run.Start(Items("q:", 2), "quick"), "the run starts")
			AssertEq(PR.Dispatch({}, 100), false, "an empty answer is not taken: the Buy tab's empty search keeps it")
			AssertEq(PR.Dispatch(Browse({ "buy:search" }), 100), false, "a foreign answer (a Buy tab text search) is not taken")
			AssertEq(#h.applied, 0, "nothing is priced by either")
			AssertEq(PR.Dispatch(Browse(h.batches[1]), 100), true, "the batch's own answer is taken")
			AssertEq(#h.applied, 2, "the batch is priced")
			AssertEq(PR.Dispatch(Browse({ "buy:search" }), 100), false, "a foreign answer in the same frame is not taken")
			AssertEq(PR.Dispatch({}, 100), false, "an empty answer in the same frame is not taken")
			AssertEq(PR.Dispatch(Browse(h.batches[1]), 100), true, "the same answer again in the same frame is still true")
			AssertEq(#h.applied, 2, "and is not priced again")
		end)
	end)

	Test("PriceRefresh.StartWhenFree: waits while the client is busy and starts by itself when it is free", function()
		Scoped(function(runs)
			local h = Harness("quick")
			runs[#runs + 1] = h.run
			h.guardReason = "fullscan"
			local result, reason = h.run.StartWhenFree(Items("q:", 2), "quick")
			AssertEq(result, "waiting", "the request waits")
			AssertEq(reason, nil, "a wait has no reason")
			AssertEq(h.run.IsWaiting(), true, "the run reports the wait")
			AssertEq(#h.batches, 0, "nothing is sent while the client is busy")

			h.Advance(0.5)
			AssertEq(h.run.IsWaiting(), true, "still waiting after 0.5 s while the scan goes on")
			AssertEq(#h.batches, 0, "still nothing sent")

			h.guardReason = nil
			h.Advance(0.5)
			AssertEq(h.run.IsWaiting(), false, "the wait ends when the run starts")
			AssertEq(h.run.IsRunning(), true, "the run is on")
			AssertEq(#h.batches, 1, "the first batch is sent")
			AssertEq(Joined(h.batches[1]), "q:1,q:2", "the batch is the requested list")
		end)
	end)

	Test("PriceRefresh.StartWhenFree: a refusal that is not a wait, an empty list and a run on fail at once", function()
		Scoped(function(runs)
			local h = Harness("quick")
			runs[#runs + 1] = h.run
			h.guardReason = "other_scan"
			local result, reason = h.run.StartWhenFree(Items("q:", 2), "quick")
			AssertEq(result, false, "a refusal that does not wait fails")
			AssertEq(reason, "other_scan", "the reason is the guard's")
			AssertEq(h.run.IsWaiting(), false, "no wait is kept")

			h.guardReason = nil
			result, reason = h.run.StartWhenFree({}, "quick")
			AssertEq(result, false, "an empty list does not start")
			AssertEq(reason, "empty", "the reason is empty")

			AssertTrue(h.run.Start(Items("q:", 2), "quick"), "the run starts")
			result, reason = h.run.StartWhenFree(Items("z:", 2), "quick")
			AssertEq(result, false, "a run on does not wait")
			AssertEq(reason, "running", "the reason is running")
			AssertEq(h.run.IsWaiting(), false, "no wait while a run is on")
		end)
	end)

	Test("PriceRefresh.StartWhenFree: a newer request replaces the waiting one; a stop and a start cancel the wait", function()
		Scoped(function(runs)
			local a = Harness("quick")
			runs[#runs + 1] = a.run
			a.guardReason = "buy_tab"
			a.run.StartWhenFree(Items("old:", 2), "quick")
			a.run.StartWhenFree(Items("new:", 3), "quick")
			a.guardReason = nil
			a.Advance(0.5)
			AssertEq(#a.batches, 1, "one batch is sent")
			AssertEq(Joined(a.batches[1]), "new:1,new:2,new:3", "only the newer request is sent")

			local b = Harness("quick")
			runs[#runs + 1] = b.run
			b.guardReason = "sniper"
			b.run.StartWhenFree(Items("q:", 2), "quick")
			b.run.Stop("stopped")
			AssertEq(b.run.IsWaiting(), false, "a stop drops the wait")
			b.guardReason = nil
			b.Advance(1)
			AssertEq(#b.batches, 0, "nothing is sent after a stop")

			local c = Harness("quick")
			runs[#runs + 1] = c.run
			c.guardReason = "fullscan"
			c.run.StartWhenFree(Items("q:", 2), "quick")
			local started, reason = c.run.Start(Items("s:", 2), "quick")
			AssertEq(started, false, "a start refused by the guard fails")
			AssertEq(reason, "fullscan", "the start reports the guard")
			AssertEq(c.run.IsWaiting(), false, "a start replaces the wait")
			c.guardReason = nil
			c.Advance(1)
			AssertEq(#c.batches, 0, "the replaced request is never sent")
		end)
	end)

	Test("PriceRefresh.Reprioritise: queued entries move to the front in their order; answered and in-flight entries stay", function()
		Scoped(function(runs)
			local h = Harness("quick")
			runs[#runs + 1] = h.run
			local list = Items("q:", 60)
			AssertEq(h.run.Reprioritise({ ["q:55"] = true }), 0, "no run on: nothing moves")

			AssertTrue(h.run.Start(list, "quick"))
			AssertEq(#h.batches[1], 50, "the first batch of 50 is in flight")
			AssertEq(h.run.Reprioritise({ ["q:55"] = true, ["q:57"] = true, ["q:3"] = true }), 2,
				"two queued entries move; the in-flight q:3 does not")

			AssertEq(PR.Dispatch(Browse(h.batches[1]), 100), true, "the first batch is answered")
			h.Advance(0.1)
			AssertEq(Joined(h.batches[2]), "q:55,q:57,q:51,q:52,q:53,q:54,q:56,q:58,q:59,q:60",
				"the next batch starts with the moved entries, the others keep their order")
			AssertEq(h.run.Reprioritise({ ["q:1"] = true }), 0, "an answered entry is not moved")
			AssertEq(list[51].key, "q:51", "the list the caller gave is not reordered in place")
		end)
	end)
end
