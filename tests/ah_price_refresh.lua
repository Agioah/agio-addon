-- Offline tests of the Buy tab's price refresh: the batches of PriceRefresh (up to 50 item keys per SearchForItemKeys, one
-- batch in flight, the answer priced by item key, the timeout of a batch, late answers, every stop, the refusals and the
-- waits), Query.SearchItemKeys (one request per batch, the gate's "refresh" kind), the refresh icon in every skin layer and
-- the wiring the view keeps (sources checked as text, like the other guards). The clock, the timers, the client and Agio.Log
-- are faked. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PR = Agio.MODULES.PriceRefresh
	local Gate = Agio.AH.Gate
	local Api = Agio.AH.Api
	local Query = Agio.AH.Query
	local Refusal = Agio.Enums.PurchaseRefusal

	local realLog = Agio.Log
	local realReady = Api.IsMessageSystemReady

	-- A fake run: the deps of PriceRefresh.New over a clock, a timer list and a scripted client. h.batches holds the item keys
	-- of every batch the run sent, h.applied the prices it recorded (copper nil for an item with no offers).
	local function Harness()
		local h = { clock = 100, timers = {}, batches = {}, applied = {}, progress = {}, stops = {}, absent = {} }
		h.ledger = { sent = 0, answered = 0, clean = true }
		h.guardReason = nil
		h.waitingNow = false
		h.sendResult = nil -- function(keys) -> ok, refusal; nil means every batch is sent
		h.deps = {
			now = function() return h.clock end,
			after = function(sec, fn) h.timers[#h.timers + 1] = { at = h.clock + sec, fn = fn } end,
			send = function(itemKeys)
				local keys = {}
				for i = 1, #itemKeys do
					keys[i] = itemKeys[i].key
				end
				h.batches[#h.batches + 1] = keys
				local ok, refusal = true, nil
				if h.sendResult then
					ok, refusal = h.sendResult(keys)
				end
				if ok ~= false then
					h.Sent()
				end
				return ok, refusal
			end,
			browse = function()
				return { sent = h.ledger.sent, answered = h.ledger.answered, clean = h.ledger.clean, gap = h.ledger.gap }
			end,
			apply = function(entry, copper) h.applied[#h.applied + 1] = { key = entry.key, copper = copper } end,
			settle = function() h.ledger.answered = h.ledger.sent end,
			absent = function(keys)
				for i = 1, #keys do
					h.absent[#h.absent + 1] = keys[i]
				end
			end,
			guard = function() return h.guardReason end,
			waiting = function() return h.waitingNow end,
			onProgress = function(done, total) h.progress[#h.progress + 1] = { done = done, total = total } end,
			onStop = function(reason, done, total) h.stops[#h.stops + 1] = { reason = reason, done = done, total = total } end,
		}
		-- A browse query went out (a batch, or a player's search): counted as Query.SearchItemKeys and Query.Browse count it.
		function h.Sent()
			h.ledger.clean = h.ledger.answered >= h.ledger.sent
			h.ledger.sent = h.ledger.sent + 1
			h.ledger.gap = h.ledger.at and h.clock - h.ledger.at or nil
			h.ledger.at = h.clock
		end
		-- A browse answer arrives: counted once, as the query service's listener counts it, then offered to the run.
		function h.Reply(run, items, complete)
			h.ledger.answered = h.ledger.answered + 1
			return run.Answer(items, complete)
		end
		-- Runs the timers that are due at the new clock, until none is due.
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

	local function Items(n)
		local list = {}
		for i = 1, n do
			list[i] = { key = "i:" .. i, itemKey = { key = "i:" .. i }, name = "Item " .. i }
		end
		return list
	end

	-- The browse results of a batch: one row per key that has offers, with its minimum buyout (keys not in it have none).
	local function Browse(keys, priceOf)
		local out = {}
		for i = 1, #keys do
			local copper = priceOf and priceOf(keys[i]) or 100
			if copper then
				out[#out + 1] = { key = keys[i], minPrice = copper }
			end
		end
		return out
	end

	local function WithLogs(fn)
		local logs = {}
		Agio.Log = function(level, module, evt, msg, data)
			logs[#logs + 1] = { level = level, module = module, evt = evt, data = data }
		end
		local ok, err = pcall(fn, logs)
		Agio.Log = realLog
		AssertTrue(ok, tostring(err))
	end

	local function EventCount(logs, evt)
		local n = 0
		for _, l in ipairs(logs) do
			if l.evt == evt then n = n + 1 end
		end
		return n
	end

	local function KeysOf(n, first)
		local keys = {}
		for i = 1, n do
			keys[i] = { key = "k:" .. (first + i - 1) }
		end
		return keys
	end

	Test("PriceRefresh.Entries: the first 50 rows of a list, each item once, a row that cannot be searched is left out", function()
		local rows = Items(60)
		local capped = PR.Entries(rows, PR.CAP)
		AssertEq(#capped, 50, "the cap keeps 50 rows")
		AssertEq(capped[1].key, "i:1", "the first row comes first")
		AssertEq(capped[50].key, "i:50", "the 50th row is the last")
		AssertEq(#PR.Entries(rows, nil), 60, "no cap keeps every row (favorites)")
		local messy = {
			{ key = "i:1", itemKey = { itemID = 1 } },
			{ key = "i:1", itemKey = { itemID = 1 } },
			{ key = "i:2" },
			{ key = "i:3", id = 3 },
		}
		local out = PR.Entries(messy, nil)
		AssertEq(#out, 2, "i:1 once, i:2 has no way to be searched, i:3 is searched by its id")
		AssertEq(out[2].key, "i:3", "the row searched by id is kept")
		AssertTrue(out[2].itemKey.itemID == 3, "its item key is built from the id")
	end)

	Test("PriceRefresh: a run sends one batch of up to 50 keys at a time, the next after its answer, and ends done", function()
		WithLogs(function(logs)
			local h = Harness()
			local run = PR.New(h.deps)
			local ok = run.Start(PR.Entries(Items(120), nil), "lists")
			AssertEq(ok, true, "the run starts")
			AssertEq(#h.batches, 1, "only the first batch goes out")
			AssertEq(#h.batches[1], 50, "a batch carries 50 keys")
			AssertEq(h.batches[1][1], "i:1", "in list order")
			h.Advance(0.5)
			AssertEq(#h.batches, 1, "no second batch while the first waits for its answer")
			AssertEq(run.Answer(Browse(h.batches[1])), true, "the answer of the batch in flight is taken")
			AssertEq(#h.applied, 50, "every item of the batch is priced")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.batches, 2, "the next batch goes after the answer")
			AssertEq(h.batches[2][1], "i:51", "the second batch starts where the first ended")
			run.Answer(Browse(h.batches[2]))
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.batches, 3, "three batches for 120 items")
			AssertEq(#h.batches[3], 20, "the last batch carries the rest")
			run.Answer(Browse(h.batches[3]))
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.stops, 1, "the run ends once")
			AssertEq(h.stops[1].reason, "done", "it ends as done")
			AssertEq(h.stops[1].done, 120, "all 120 items are done")
			AssertEq(run.IsRunning(), false, "the run is over")
			AssertEq(h.progress[1].total, 120, "the progress starts with the total")
			AssertEq(h.progress[#h.progress].done, 120, "the progress ends at the total")
			AssertEq(EventCount(logs, "refresh.start"), 1, "the start is logged")
			AssertEq(EventCount(logs, "refresh.batch"), 3, "every answered batch is logged")
			AssertEq(EventCount(logs, "refresh.done"), 1, "the finish is logged once")
		end)
	end)

	Test("PriceRefresh: an answer prices the items it names with a price; in an incomplete answer an item it leaves out keeps its price", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(3), nil), "lists")
			local answer = {}
			for _, row in ipairs({ { key = "i:1", minPrice = 500 }, { key = "i:3", minPrice = 900 } }) do
				answer[#answer + 1] = row
			end
			AssertEq(run.Answer(answer, false), true, "the batch is answered")
			AssertEq(#h.applied, 2, "only the two priced items are passed to apply")
			AssertEq(h.applied[1].key, "i:1", "the first priced item comes first")
			AssertEq(h.applied[1].copper, 500, "the first item takes its minimum buyout")
			AssertEq(h.applied[2].key, "i:3", "the third item takes its minimum buyout")
			AssertEq(h.applied[2].copper, 900, "and its price is 900")
			for _, call in ipairs(h.applied) do
				AssertTrue(call.copper ~= nil and call.copper > 0, "apply never receives nil or 0")
			end
			AssertEq(h.stops[1], nil, "the run is not over before its next step")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(h.stops[1].done, 3, "the batch counts all three items as done, the unpriced one included")
			AssertEq(#h.absent, 0, "an incomplete answer records no absence: the left-out item keeps its price")
		end)
	end)

	Test("PriceRefresh: an empty answer that is not complete is not the batch's answer: nothing is priced, and the batch times out writing nothing", function()
		WithLogs(function(logs)
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(3), nil), "lists")
			AssertEq(h.Reply(run, {}, false), false, "an empty incomplete answer is not taken")
			AssertEq(run.IsRunning(), true, "the batch is still in flight")
			AssertEq(#h.applied, 0, "nothing is priced")
			AssertEq(#h.batches, 1, "no new batch goes out")
			AssertEq(EventCount(logs, "refresh.empty"), 1, "the empty answer is logged")
			h.Advance(PR.STEP_TIMEOUT_SEC)
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.applied, 0, "the timeout writes nothing")
			AssertEq(h.stops[1].reason, "done", "the run ends with its batch skipped")
			AssertEq(h.stops[1].done, 3, "the three items are counted as done")
		end)
	end)

	Test("PriceRefresh: a refresh never replaces a known price with 0 or nothing (zero and partial answers)", function()
		WithLogs(function()
			local map = { ["i:1"] = 500, ["i:2"] = 700, ["i:3"] = 900 }
			local h = Harness()
			h.deps.apply = function(entry, copper) map[entry.key] = copper end
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(3), nil), "quick")
			AssertEq(run.Answer({}, true), false, "an empty answer nobody attributes to the batch changes nothing, complete or not")
			AssertEq(map["i:1"] .. "/" .. map["i:2"] .. "/" .. map["i:3"], "500/700/900", "every known price is kept")
			AssertEq(run.Answer({ { key = "i:1", minPrice = 0 }, { key = "i:3", minPrice = 1200 } }, false), true, "a zero and a price are answered")
			AssertEq(map["i:1"], 500, "a zero answer does not replace the known price")
			AssertEq(map["i:2"], 700, "an item an incomplete answer leaves out keeps its price")
			AssertEq(#h.absent, 0, "an incomplete answer records nothing absent")
			AssertEq(map["i:3"], 1200, "the priced item takes its new minimum")
		end)
	end)

	
	
	Test("PriceRefresh: a complete answer records the batch's items it does not hold as absent; a named item without a buyout and a priced one are not", function()
		WithLogs(function()
			local map = { ["i:1"] = 500, ["i:2"] = 700, ["i:3"] = 900 }
			local h = Harness()
			h.deps.apply = function(entry, copper) map[entry.key] = copper end
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(3), nil), "buy-tab")
			-- i:1 is priced, i:2 is named without a buyout, i:3 is not in the answer at all.
			AssertEq(h.Reply(run, { { key = "i:1", minPrice = 600 }, { key = "i:2", minPrice = 0 } }, true), true, "the complete answer is the batch's")
			AssertEq(map["i:1"], 600, "the priced item takes its minimum buyout")
			AssertEq(map["i:2"], 700, "a named item without a buyout keeps its price")
			AssertEq(#h.absent, 1, "one item is recorded absent")
			AssertEq(h.absent[1], "i:3", "the item the complete answer does not hold")
			AssertEq(map["i:3"], 900, "its price is not written by the refresh: the absence is recorded by the owner's absent")
			AssertEq(h.stops[1], nil, "the run goes on to its next step")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(h.stops[1].done, 3, "all three items count as done")
		end)
	end)

	Test("PriceRefresh: a single-item batch that a complete empty answer does not hold is recorded absent, and the run ends done", function()
		WithLogs(function(logs)
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(1), nil), "quick")
			AssertEq(h.Reply(run, {}, true), true, "the empty complete answer is the batch's and is taken")
			AssertEq(#h.absent, 1, "the one item of the batch is recorded absent")
			AssertEq(h.absent[1], "i:1", "it is the batch's item")
			AssertEq(#h.applied, 0, "no price is written from an empty answer")
			AssertEq(h.stops[1], nil, "the run goes on to its next step")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(h.stops[1].reason, "done", "the run ends done")
			AssertEq(h.stops[1].done, 1, "the item counts as done")
			AssertEq(EventCount(logs, "refresh.absent_recorded"), 1, "the absence is logged once")
		end)
	end)

	Test("PriceRefresh: a complete empty answer to a batch of 50 records all 50 absent, and the next batch goes out", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(60), nil), "lists")
			AssertEq(h.Reply(run, {}, true), true, "the empty complete answer is the batch's")
			AssertEq(#h.absent, 50, "all 50 items of the batch are recorded absent")
			AssertEq(h.absent[1], "i:1", "from the first item")
			AssertEq(h.absent[50], "i:50", "to the last item of the batch")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.batches, 2, "the next batch goes out after the answer")
			AssertEq(#h.batches[2], 10, "it carries the 10 rest keys")
			AssertEq(h.batches[2][1], "i:51", "and starts where the first batch ended")
		end)
	end)

	Test("PriceRefresh: an empty answer that is not complete keeps every price: the batch times out and records nothing", function()
		WithLogs(function()
			local map = { ["i:1"] = 500, ["i:2"] = 700, ["i:3"] = 900 }
			local h = Harness()
			h.deps.apply = function(entry, copper) map[entry.key] = copper end
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(3), nil), "buy-tab")
			AssertEq(h.Reply(run, {}, false), false, "an empty incomplete answer is not taken")
			AssertEq(run.IsRunning(), true, "the batch still waits for its answer")
			AssertEq(#h.absent, 0, "nothing is recorded absent")
			h.Advance(PR.STEP_TIMEOUT_SEC)
			AssertEq(#h.absent, 0, "the timeout records nothing")
			AssertEq(map["i:1"] .. "/" .. map["i:2"] .. "/" .. map["i:3"], "500/700/900", "every known price is kept")
		end)
	end)

	Test("PriceRefresh: an empty complete answer of a player's search sent during the batch is not the batch's: the prices are kept", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(3), nil), "buy-tab")
			h.Sent() -- the player's search goes out after the batch
			AssertEq(h.Reply(run, {}, true), false, "the player's empty answer is not the batch's, so it is not taken")
			AssertEq(#h.absent, 0, "nothing is recorded absent from it")
			AssertEq(run.IsRunning(), true, "the batch still waits")
			h.Advance(PR.STEP_TIMEOUT_SEC)
			AssertEq(#h.absent, 0, "the timeout records nothing")
		end)
	end)

	Test("PriceRefresh: a late empty complete answer of a timed-out batch keeps the prices of the next batch", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(60), nil), "lists")
			h.Advance(PR.STEP_TIMEOUT_SEC)
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.batches, 2, "the second batch went out after the first timed out")
			AssertEq(h.Reply(run, {}, true), false, "the late empty answer is not the second batch's")
			AssertEq(#h.absent, 0, "nothing is recorded absent")
			AssertEq(run.IsRunning(), true, "the second batch still waits for its own answer")
			h.Advance(PR.STEP_TIMEOUT_SEC)
			AssertEq(#h.absent, 0, "the second batch's timeout records nothing either")
		end)
	end)

	Test("PriceRefresh: a batch with no answer does not stop the absences of the next ones", function()
		local h = Harness()
		local run = PR.New(h.deps)
		run.Start(Items(150))
		h.Advance(PR.STEP_TIMEOUT_SEC)
		h.Advance(PR.NEXT_STEP_SEC)
		AssertEq(#h.batches, 2, "the lost batch timed out and the second one went out")
		h.Reply(run, { { key = "i:51", minPrice = 100 } }, true)
		AssertEq(#h.absent, 49, "an answer that names only the batch's items is the batch's: the others have no offers")
		h.Advance(PR.NEXT_STEP_SEC)
		AssertEq(#h.batches, 3, "the third batch went out")
		AssertEq(h.Reply(run, {}, true), true, "the ledger is settled: an empty complete answer is the third batch's")
		AssertEq(#h.absent, 99, "its 50 items are recorded absent")
	end)

	Test("PriceRefresh: the late answer of a search sent just before the batch records nothing absent", function()
		local h = Harness()
		local run = PR.New(h.deps)
		h.Sent()
		h.Advance(1)
		run.Start(Items(50))
		h.Reply(run, { { key = "i:1", minPrice = 100 } }, true)
		AssertEq(#h.absent, 0, "a text search that finds one item of the batch says nothing about the others")
	end)

	Test("PriceRefresh: with no absent dep, a single item that nobody sells goes to Query.RecordBrowseAbsent, whose absent rows leave the Arbitrage list", function()
		local realRecord = Query.RecordBrowseAbsent
		local recorded = {}
		Query.RecordBrowseAbsent = function(keys)
			for i = 1, #keys do
				recorded[#recorded + 1] = keys[i]
			end
			return #keys
		end
		local ok, err = pcall(function()
			local h = Harness()
			h.deps.absent = nil
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(1), nil), "quick")
			AssertEq(h.Reply(run, {}, true), true, "the empty complete answer is the batch's")
			AssertEq(#recorded, 1, "the default absent path records the item")
			AssertEq(recorded[1], "i:1", "the item of the batch")
		end)
		Query.RecordBrowseAbsent = realRecord
		AssertTrue(ok, tostring(err))
	end)

	Test("Query.BrowseLedger: a browse query counts once it is accepted, an answer counts once, and a query sent after a batch takes its answer away", function()
		local realGetTime = _G.GetTime
		local realHas, realSearch, realBrowse = Api.Has, Api.SearchForItemKeys, Api.SendBrowseQuery
		Api.Has = function(name)
			if name == "SearchForItemKeys" or name == "SendBrowseQuery" then return true end
			return realHas(name)
		end
		Api.SearchForItemKeys = function() return true end
		Api.SendBrowseQuery = function() return true end
		Gate.ResetForTests()
		Api.IsMessageSystemReady = function() return true end
		Gate.SetStateForTests(true, false)
		local ok, err = pcall(function()
			-- The ledger is shared by every test of the process: the queries an earlier test left unanswered are answered first.
			local pending = Query.BrowseLedger()
			for _ = 1, pending.sent - pending.answered do
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			end
			local start = Query.BrowseLedger()
			AssertEq(start.answered >= start.sent, true, "every query sent so far is answered")
			AssertEq(Query.SearchItemKeys(KeysOf(3, 1)), true, "a batch is sent")
			local afterBatch = Query.BrowseLedger()
			AssertEq(afterBatch.sent, start.sent + 1, "one browse query is counted")
			AssertEq(afterBatch.answered, start.answered, "no answer has come yet")
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			AssertEq(Query.BrowseLedger().answered, start.answered + 1, "the answer is counted once")
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			AssertEq(Query.SearchItemKeys(KeysOf(3, 4)), true, "the next batch is sent")
			AssertEq(Query.BrowseLedger().clean, true, "every earlier query was answered when this one went out")
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			AssertEq(Query.Browse("linen", nil, nil, "buy"), true, "a player's text search is sent")
			AssertEq(Query.BrowseLedger().clean, false, "the batch of before is not answered: the text search is not clean")
			-- A lost answer does not spoil the ledger: the wait ends it, and so does the Auction House closing.
			local function SendAt(at)
				_G.GetTime = function() return at end
				Gate.ResetForTests()
				Gate.SetStateForTests(true, false)
				AssertEq(Query.SearchItemKeys(KeysOf(3, 1)), true, "a batch is sent")
				return Query.BrowseLedger()
			end
			local base = realGetTime and realGetTime() or 0
			AssertEq(SendAt(base + 6).clean, false, "6 s later the lost query still counts")
			AssertEq(SendAt(base + 30).clean, true, "after 15 s with no answer it is given up")
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			local settled = Query.BrowseLedger()
			AssertEq(settled.answered, settled.sent, "a repeated event of the same answer adds nothing")
			SendAt(base + 31)
			AssertEq(SendAt(base + 32).clean, false, "a query right after an unanswered one is not clean")
			Query.SettleBrowse()
			AssertEq(SendAt(base + 33).clean, true, "a settled ledger is clean again")
		end)
		_G.GetTime = realGetTime
		Api.Has, Api.SearchForItemKeys, Api.SendBrowseQuery = realHas, realSearch, realBrowse
		Gate.ResetForTests()
		Api.IsMessageSystemReady = realReady
		AssertTrue(ok, tostring(err))
	end)

	Test("PriceRefresh: an answer that no batch waits for is not taken: before a start, after a stop", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			AssertEq(run.Answer(Browse({ "i:1" })), false, "no run: the answer is not taken, the Categories list keeps it")
			run.Start(PR.Entries(Items(2), nil), "lists")
			run.Stop("mode_changed")
			AssertEq(run.Answer(Browse(h.batches[1])), false, "a stopped run takes no answer")
			AssertEq(#h.applied, 0, "nothing is priced")
		end)
	end)

	Test("PriceRefresh: a start is refused while a Full Scan or the Sniper runs, and for an empty list", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			h.guardReason = "fullscan"
			local ok, reason = run.Start(PR.Entries(Items(2), nil), "lists")
			AssertEq(ok, false, "refused during a Full Scan")
			AssertEq(reason, "fullscan", "the reason names the Full Scan")
			AssertEq(#h.batches, 0, "nothing is sent")
			h.guardReason = "sniper"
			ok, reason = run.Start(PR.Entries(Items(2), nil), "lists")
			AssertEq(reason, "sniper", "refused while the Sniper runs")
			h.guardReason = nil
			ok, reason = run.Start({}, "categories")
			AssertEq(reason, "empty", "an empty list is refused")
			ok, reason = run.Start(PR.Entries(Items(2), nil), "lists")
			AssertEq(ok, true, "a free client starts the run")
			ok, reason = run.Start(PR.Entries(Items(2), nil), "lists")
			AssertEq(reason, "running", "a second start while running is refused")
		end)
	end)

	Test("PriceRefresh: a batch whose answer times out is skipped, and the run goes on with the next batch", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(60), nil), "categories")
			h.Advance(PR.STEP_TIMEOUT_SEC)
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.batches, 2, "the timed out batch is skipped and the next one goes")
			AssertEq(h.batches[2][1], "i:51", "the next batch starts after the skipped one")
			AssertEq(#h.batches[2], 10, "and carries the rest")
			AssertEq(run.Answer(Browse(h.batches[2])), true, "the answer of the next batch is taken")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(h.stops[1].reason, "done", "the run finishes with the skipped batch counted")
			AssertEq(h.stops[1].done, 60, "all 60 items are done")
		end)
	end)

	Test("PriceRefresh: a late answer of a timed-out batch is not taken, even while the next batch is in flight", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(60), nil), "categories")
			h.Advance(PR.STEP_TIMEOUT_SEC)
			AssertEq(run.Answer(Browse(h.batches[1])), false, "nothing waits for the answer of the skipped batch yet")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.batches, 2, "the next batch is in flight")
			AssertEq(run.Answer(Browse(h.batches[1])), false, "the late answer of the skipped batch is not the next batch's answer")
			AssertEq(#h.applied, 0, "a late answer prices nothing")
		end)
	end)

	Test("PriceRefresh: every stop reason ends the run at once, with its reason, and nothing is sent after it", function()
		local reasons = { "mode_changed", "tab_changed", "view_hidden", "ah_closed", "fullscan_started", "sniper_started", "second_click" }
		for _, reason in ipairs(reasons) do
			WithLogs(function()
				local h = Harness()
				local run = PR.New(h.deps)
				run.Start(PR.Entries(Items(5), nil), "topsellers")
				AssertEq(run.Stop(reason), true, reason .. ": the run was on")
				AssertEq(h.stops[1].reason, reason, reason .. ": the stop names its reason")
				AssertEq(h.stops[1].done, 0, reason .. ": nothing was answered")
				h.Advance(PR.STEP_TIMEOUT_SEC + 1)
				AssertEq(#h.batches, 1, reason .. ": no batch goes after the stop")
				AssertEq(run.Stop(reason), false, reason .. ": a second stop does nothing")
			end)
		end
	end)

	Test("PriceRefresh: a Full Scan or the Sniper that starts while a run is on ends it at its next check", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			run.Start(PR.Entries(Items(3), nil), "lists")
			h.guardReason = "sniper"
			AssertEq(run.Answer(Browse(h.batches[1])), true, "the batch in flight is answered")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(h.stops[1].reason, "sniper", "the run stops with the reason of the guard")
			AssertEq(#h.batches, 1, "no batch is sent while the Sniper runs")
		end)
	end)

	Test("PriceRefresh: a refused batch waits and is tried again until the client takes it, it is not dropped", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			local refusing = true
			h.sendResult = function()
				if refusing then return false, Refusal.BUSY end
				return true
			end
			run.Start(PR.Entries(Items(1), nil), "lists")
			AssertEq(#h.stops, 0, "a refused batch does not end the run")
			h.Advance(PR.RETRY_SEC)
			h.Advance(PR.RETRY_SEC)
			refusing = false
			h.Advance(PR.RETRY_SEC)
			AssertEq(#h.batches, 4, "the batch was tried again until the client took it")
			AssertEq(run.Answer(Browse(h.batches[4])), true, "the resumed batch is answered")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(h.stops[1].reason, "done", "the run finishes")
		end)
	end)

	Test("PriceRefresh: a waiting player request goes first, the run sends its batch once it is gone", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			h.waitingNow = true
			run.Start(PR.Entries(Items(1), nil), "lists")
			AssertEq(#h.batches, 0, "no batch while a player request waits")
			h.Advance(PR.RETRY_SEC)
			AssertEq(#h.batches, 0, "still none while it waits")
			h.waitingNow = false
			h.Advance(PR.RETRY_SEC)
			AssertEq(#h.batches, 1, "the batch goes once the player request has been sent")
		end)
	end)

	Test("PriceRefresh: a refusal that is not a wait skips its batch; a closed auction house ends the run", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			h.sendResult = function(keys)
				if keys[1] == "i:1" then return false, "call_failed" end
				if keys[1] == "i:51" then return false, Refusal.AH_CLOSED end
				return true
			end
			run.Start(PR.Entries(Items(60), nil), "categories")
			AssertEq(#h.batches, 1, "the first batch was refused for good")
			h.Advance(PR.NEXT_STEP_SEC)
			AssertEq(#h.batches, 2, "the run goes on with the next batch")
			AssertEq(h.stops[1].reason, "ah_closed", "the closed auction house ends the run")
			AssertEq(h.stops[1].done, 50, "the skipped batch is counted, the refused one is not answered")
		end)
	end)

	Test("PriceRefresh: a Pump from the client's readiness sends the held batch at once", function()
		WithLogs(function()
			local h = Harness()
			local run = PR.New(h.deps)
			local refusing = true
			h.sendResult = function()
				if refusing then return false, Refusal.THROTTLED end
				return true
			end
			run.Start(PR.Entries(Items(1), nil), "lists")
			refusing = false
			run.Pump()
			AssertEq(#h.batches, 2, "the readiness sends the batch without waiting for the retry timer")
			run.Stop("second_click")
			run.Pump()
			AssertEq(#h.batches, 2, "a pump after the run ended sends nothing")
		end)
	end)

	Test("Query.SearchItemKeys: one request per batch of up to 50 keys, refused above 50 and while a purchase holds the client", function()
		local realHas, realSearch = Api.Has, Api.SearchForItemKeys
		local sent = {}
		Api.Has = function(name)
			if name == "SearchForItemKeys" then return true end
			return realHas(name)
		end
		Api.SearchForItemKeys = function(keys)
			sent[#sent + 1] = #keys
			return true
		end
		Gate.ResetForTests()
		Api.IsMessageSystemReady = function() return true end
		Gate.SetStateForTests(true, false)
		local ok, reason = Query.SearchItemKeys(KeysOf(50, 1))
		AssertEq(ok, true, "a batch of 50 keys is sent")
		AssertEq(reason, nil, "no refusal")
		AssertEq(select(1, Query.SearchItemKeys(KeysOf(51, 1))), false, "more than 50 keys is refused")
		Gate.BeginPurchaseHold("commodity")
		local held, why = Query.SearchItemKeys(KeysOf(3, 1))
		AssertEq(held, false, "a purchase in flight holds the refresh batch")
		AssertEq(why, Refusal.BUSY, "the refusal is busy, so the batch waits")
		Gate.EndPurchaseHold("result")
		AssertEq(#sent, 1, "one request went out")
		AssertEq(sent[1], 50, "it carried the 50 keys")
		Api.Has, Api.SearchForItemKeys = realHas, realSearch
		Gate.ResetForTests()
		Api.IsMessageSystemReady = realReady
	end)

	Test("PriceRefresh: the gate holds a refresh batch while a purchase is in flight, and sends it once the purchase ends", function()
		Gate.ResetForTests()
		Api.IsMessageSystemReady = function() return true end
		Gate.SetStateForTests(true, false)
		local okNow = Gate.CanSend("refresh")
		AssertEq(okNow, true, "a refresh batch goes when nothing holds the client")
		Gate.BeginPurchaseHold("commodity")
		local ok, reason = Gate.CanSend("refresh")
		AssertEq(ok, false, "a purchase in flight holds the refresh batch")
		AssertEq(reason, Refusal.BUSY, "the refusal is busy, so the batch waits")
		Gate.EndPurchaseHold("result")
		AssertEq(Gate.CanSend("refresh"), true, "the batch goes when the purchase ends")
		Gate.ResetForTests()
		Api.IsMessageSystemReady = realReady
	end)

	Test("PriceRefresh: the Buy view wires the refresh to its stops, the batch answers and the batch search (source)", function()
		local h = io.open("Agio_AH/UI/BuyView.lua", "rb")
		local src = h:read("*a")
		h:close()
		AssertTrue(src:find('refresh.Stop("view_hidden")', 1, true) ~= nil, "the hidden view stops the refresh")
		AssertTrue(src:find('refresh.Stop(reason)', 1, true) ~= nil, "a tab change stops the refresh")
		AssertTrue(src:find('refresh.Stop("ah_closed")', 1, true) ~= nil, "closing the Auction House stops the refresh")
		AssertTrue(src:find('refresh.Stop("mode_changed")', 1, true) ~= nil, "a mode change stops the refresh")
		AssertTrue(src:find('"fullscan_started"', 1, true) ~= nil and src:find('"sniper_started"', 1, true) ~= nil,
			"a Full Scan or a Sniper that starts stops the refresh")
		AssertTrue(src:find('refresh.Answer(fresh)', 1, true) ~= nil, "the browse results are offered to the refresh first")
		AssertTrue(src:find('Agio.AH.Query.SearchItemKeys(itemKeys)', 1, true) ~= nil, "every batch is one item-key search through the gate")
		AssertTrue(src:find('"ITEM_SEARCH_RESULTS_UPDATED", ForSelectedItem(HandleSearchResults))', 1, true) ~= nil,
			"the selected item's own search answer is drawn by HandleSearchResults")
		AssertTrue(src:find('"ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)', 1, true) == nil,
			"no batch answer is read from the item search events")
	end)
end
