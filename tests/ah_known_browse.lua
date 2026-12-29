-- Offline tests for the known rows of a Buy category (KnownBrowse, issue #231): a picked category lists the items Agio knows at
-- once, with their last known price, the browse query still goes out, and its answer is merged into those rows in place, spread
-- over frames. The merge rules and the spreading are tested with fake deps; the window is tested against a fake client (as
-- tests/ah_browse_retry.lua does): the browse query is recorded, the answer is fired by hand, C_Timer.After is queued and run
-- by the test. Only synthetic items are used (ids 920001 and up, made-up names). Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local KB = Agio.MODULES.KnownBrowse
	local BI = Agio.MODULES.BrowseIndex
	local Api = Agio.AH.Api
	local Query = Agio.AH.Query
	local Gate = Agio.AH.Gate

	-- ---------------------------------------------------------------------------
	-- The merge rules and the stale answers (no frame)
	-- ---------------------------------------------------------------------------
	Test("Known merge: an answer row updates the row, a full answer without it shows 0, a partial one keeps the price", function()
		local row = { id = 920001, key = "i:920001", minPrice = 500, totalQuantity = 1 }
		AssertEq(KB.MergeRow(row, { minPrice = 300, totalQuantity = 4, itemKey = { itemID = 920001 } }, true), "updated",
			"an item of the answer is updated")
		AssertEq(row.minPrice, 300, "the new price is shown")
		AssertEq(row.totalQuantity, 4, "and the new quantity")
		local absent = { id = 920002, key = "i:920002", minPrice = 700, totalQuantity = 2 }
		AssertEq(KB.MergeRow(absent, nil, true), "no_offers", "absent from a full answer: it has no auctions")
		AssertEq(absent.minPrice, 0, "it shows 0, not nil (issue #220)")
		AssertEq(absent.totalQuantity, 0, "and no stock")
		local partial = { id = 920003, key = "i:920003", minPrice = 900, totalQuantity = 2 }
		AssertEq(KB.MergeRow(partial, nil, false), "kept", "absent from a partial answer: the last known price stays")
		AssertEq(partial.minPrice, 900, "the price is kept")
		AssertEq(partial.totalQuantity, 2, "and the quantity too")
	end)

	Test("Known merge: an answer of another category is stale, an answer with one item of this category is not", function()
		local index = BI.Build({ "i:920001", "i:920002", "i:920003" }, function(id)
			if id == 920001 then return "Alfa", 7, 5 end
			if id == 920002 then return "Beta", 2, 1 end
			return "Gamma", nil, nil
		end)
		local seven = { { classID = 7 } }
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920002 } } }, index, seven), true,
			"only items of another class: a late answer of another category")
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920001 } }, { itemKey = { itemID = 920002 } } }, index, seven), false,
			"one item of this category is enough")
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920003 } } }, index, seven), false,
			"an item with no known class is not evidence against the answer")
	end)

	-- ---------------------------------------------------------------------------
	-- The merge job over frames (fake deps: the list, the conversion, the repaint and the frames)
	-- ---------------------------------------------------------------------------
	local savedMerge, savedConvert, savedAppend = KB.MERGE_ROWS, KB.CONVERT_ENTRIES, KB.APPEND_ROWS

	-- Runs fn with the given frame budgets; the budgets are put back even when fn fails.
	local function WithBudgets(merge, convert, append, fn)
		KB.MERGE_ROWS, KB.CONVERT_ENTRIES, KB.APPEND_ROWS = merge, convert, append
		local ok, err = pcall(fn)
		KB.MERGE_ROWS, KB.CONVERT_ENTRIES, KB.APPEND_ROWS = savedMerge, savedConvert, savedAppend
		if not ok then
			error(err, 0)
		end
	end

	-- A fake window: `known` ids are listed (lazy hits, rows built by materialize), `prices` are their last known prices. The
	-- conversion takes the answer's items as they are (Query.StepBrowseAnswer without the client).
	local function FakeWindow(known, prices)
		local hits = {}
		for i = 1, #known do
			hits[i] = { id = known[i], key = "i:" .. tostring(known[i]), name = "Prueba " .. tostring(known[i]) }
		end
		local w = {
			list = { hits = hits, rows = {} }, prices = prices or {}, queue = {}, repaints = 0, marked = 0,
			noOffersCalls = 0, sorted = false, visFrom = 1, visTo = 3, current = true, clock = 0,
				doneCalls = 0, requests = 0, scrollOffset = 0, timers = {},
		}
		w.deps = {
			list = w.list,
			staleReason = function() return (not w.current) and "list_replaced" or nil end,
			step = function(session, maxEntries)
				local n = 0
				while session.pos < #session.raw and n < maxEntries do
					session.pos = session.pos + 1
					n = n + 1
					session.items[#session.items + 1] = session.raw[session.pos]
				end
				return session.pos >= #session.raw
			end,
			finish = function(session) return session.items end,
			materialize = function(i)
				for k = #w.list.rows + 1, math.min(i, #w.list.hits) do
					local h = w.list.hits[k]
					w.list.rows[k] = { id = h.id, key = h.key, name = h.name, minPrice = w.prices[h.id] or 0, totalQuantity = 0 }
				end
			end,
			markMarket = function(item)
				w.marked = w.marked + 1
				item.marketPrice = 100
			end,
			isVisible = function(i) return i >= w.visFrom and i <= w.visTo end,
			sorted = function() return w.sorted end,
			noOffers = function(keys)
				w.noOffersCalls = w.noOffersCalls + 1
				w.noOffersKeys = keys
			end,
			repaint = function() w.repaints = w.repaints + 1 end,
			done = function(summary) w.summary = summary w.doneCalls = w.doneCalls + 1 end,
			schedule = function(fn) w.queue[#w.queue + 1] = fn end,
			now = function() return w.clock end,
				-- Paging (issue #231): a page is counted when the gate lets it go; the fake client never delivers one.
				displayRows = function() return w.display and w.display() or w.list.rows end,
				scroll = function() return w.scrollOffset end,
				setScroll = function(v) w.scrollOffset = v end,
				requestMore = function()
					if w.refuse then
						return false, w.refuse
					end
					w.requests = w.requests + 1
					return true
				end,
				after = function(sec, fn) w.timers[#w.timers + 1] = { sec = sec, fn = fn } end,
		}
		return w
	end

	-- Runs the queued frames until the job asks for no more; returns how many frames ran.
	local function RunFrames(w, limit)
		local frames = 0
		while #w.queue > 0 and frames < (limit or 200) do
			local fn = table.remove(w.queue, 1)
			fn()
			frames = frames + 1
		end
		return frames
	end

	local function Session(items)
		return { raw = items, pos = 0, items = {} }
	end

	local function Item(id, minPrice, qty)
		return {
			id = id, key = "i:" .. tostring(id), itemKey = { itemID = id }, minPrice = minPrice,
			totalQuantity = qty or 1, name = "Respuesta " .. tostring(id),
		}
	end

	Test("Known merge: the answer merges in place over frames, keeps the order and the row objects, adds the new items last", function()
		WithBudgets(1, 2, 1, function()
			local w = FakeWindow({ 920001, 920002, 920003 }, { [920001] = 500, [920002] = 700, [920003] = 900 })
			w.deps.materialize(3)
			local before = { w.list.rows[1], w.list.rows[2], w.list.rows[3] }
			local job = KB.NewJob(w.deps)
			KB.Answer(job, w.list, Session({ Item(920001, 300, 4), Item(920009, 800, 1) }), true)
			local frames = RunFrames(w)
			AssertTrue(frames >= 5, "the merge is spread over frames, not done in one (" .. frames .. " frames)")
			AssertEq(#w.list.hits, 2, "the two rows with no offers left the list (issue #231): the answered item and the new one")
			AssertTrue(rawequal(w.list.rows[1], before[1]), "the row of the answered item is the same object")
			AssertTrue(w.list.rows[2] ~= before[2], "the row of an item without offers is gone")
			AssertEq(w.list.rows[3], nil, "and so is the last known item, with no offers")
			AssertEq(w.list.rows[1].minPrice, 300, "the answered item shows its new price")
			AssertEq(w.list.rows[1].totalQuantity, 4, "and its new quantity")
			AssertEq(w.list.rows[2].id, 920009, "the item the list did not have is now the second row")
			AssertEq(#w.list.rows, 2, "the rows and the hits stay paired")
			AssertEq(w.list.rows[2].minPrice, 800, "with its price")
			AssertEq(w.summary.hidden, 2, "the two rows with no offers left in one step")
			AssertEq(w.summary.updated, 1, "one row updated")
			AssertEq(w.summary.noOffers, 2, "two rows with no offers")
			AssertEq(w.summary.added, 1, "one row added")
			AssertEq(w.noOffersCalls, 1, "the absences are recorded once")
			AssertEq(#w.noOffersKeys, 2, "for the two items the full answer does not hold")
			AssertEq(w.marked, 1, "only the added row needs its market value")
		end)
	end)

	Test("Known merge: a partial answer keeps the last known price of the items it does not hold", function()
		WithBudgets(2, 5, 60, function()
			local w = FakeWindow({ 920001, 920002 }, { [920001] = 500, [920002] = 700 })
			w.deps.materialize(2)
			KB.Answer(KB.NewJob(w.deps), w.list, Session({ Item(920001, 250, 2) }), false)
			RunFrames(w)
			AssertEq(w.requests, 1, "the next page is asked: the category waits for it")
			w.timers[1].fn() -- the page never comes: the category ends with the rows it has
			AssertEq(w.list.rows[1].minPrice, 250, "the answered item is updated")
			AssertEq(w.list.rows[2].minPrice, 700, "the item the partial answer does not hold keeps its price")
			AssertEq(w.noOffersCalls, 0, "and nothing is recorded as absent")
			AssertEq(w.summary.kept, 1, "one row kept")
		end)
	end)

	Test("Known merge: the list is repainted only in the frame of a row in view; a sorted list is not repainted frame by frame", function()
		WithBudgets(1, 5, 60, function()
			local w = FakeWindow({ 920001, 920002, 920003, 920004 }, { [920004] = 400 })
			w.visFrom, w.visTo = 1, 1
			w.deps.materialize(4)
			KB.Answer(KB.NewJob(w.deps), w.list, Session({ Item(920004, 350, 1) }), true)
			RunFrames(w)
			AssertEq(w.repaints, 1, "only the frame that merged the row in view repaints")
			AssertEq(w.list.rows[1].minPrice, 350, "the row out of view is merged all the same: it is the one left, the others had no offers")
			local sorted = FakeWindow({ 920001, 920002 }, {})
			sorted.sorted = true
			sorted.deps.materialize(2)
			KB.Answer(KB.NewJob(sorted.deps), sorted.list, Session({ Item(920001, 90, 1), Item(920002, 60, 1) }), true)
			RunFrames(sorted)
			AssertEq(sorted.repaints, 0, "a sorted list is drawn once, at the end, not frame by frame")
			AssertEq(sorted.summary.updated, 2, "its rows are still merged")
		end)
	end)

	Test("Known merge: a list that is no longer on screen cancels the merge; no later frame touches it", function()
		WithBudgets(1, 5, 60, function()
			local w = FakeWindow({ 920001, 920002, 920003 }, { [920001] = 500 })
			w.deps.materialize(3)
			local job = KB.NewJob(w.deps)
			KB.Answer(job, w.list, Session({ Item(920001, 300, 1), Item(920002, 200, 1) }), true)
			w.current = false
			RunFrames(w)
			AssertEq(job.cancelled, true, "the job stops when its list is no longer on screen")
			AssertEq(w.summary, nil, "and it does not end as merged")
			AssertEq(w.list.rows[2].minPrice, 0, "no later row is merged")
		end)
	end)

	Test("Known merge: a cancelled job drops the frame that was queued for it", function()
		WithBudgets(1, 5, 60, function()
			local w = FakeWindow({ 920001 }, { [920001] = 500 })
			w.deps.materialize(1)
			local job = KB.NewJob(w.deps)
			KB.Answer(job, w.list, Session({ Item(920001, 300, 1) }), true)
			KB.Cancel(job, "query_changed")
			AssertEq(RunFrames(w), 1, "the queued frame runs once and stops")
			AssertEq(w.list.rows[1].minPrice, 500, "the price of the cancelled merge is never shown")
			AssertEq(w.summary, nil, "and the merge never ends")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The client answer read in steps and the absences (the adapter, with a fake client)
	-- ---------------------------------------------------------------------------
	local realGetBrowse, realHasFull = Api.GetBrowseResults, Api.HasFullBrowseResults
	local realPublish = Agio.PriceFeed.Publish

	local function RestoreAdapter()
		Api.GetBrowseResults, Api.HasFullBrowseResults = realGetBrowse, realHasFull
		Agio.PriceFeed.Publish = realPublish
	end

	-- The item ids of the list, in order (issue #231 tests).
		local function Ids(list)
			local out = {}
			for i = 1, #list.hits do
				out[#out + 1] = tostring(list.hits[i].id)
			end
			return table.concat(out, ",")
		end

		Test("Known merge: hide on full: the rows with no offers and the ones with a total of 0 leave in one step, rows[i] stays the row of hits[i]", function()
			WithBudgets(2, 9, 60, function()
				local w = FakeWindow({ 920001, 920002, 920003, 920004, 920005 }, { [920001] = 500 })
				w.deps.materialize(5)
				local first = w.list.rows[1]
				KB.Answer(KB.NewJob(w.deps), w.list, Session({ Item(920001, 300, 2), Item(920003, 400, 0), Item(920009, 800, 1) }), true)
				RunFrames(w)
				AssertEq(Ids(w.list), "920001,920009", "the rows with no offers and the zero-total one left; the new item comes last")
				AssertEq(#w.list.rows, #w.list.hits, "the rows and the hits stay paired")
				for i = 1, #w.list.hits do
					AssertEq(w.list.rows[i].id, w.list.hits[i].id, "row " .. i .. " is the row of hit " .. i)
				end
				AssertTrue(rawequal(w.list.rows[1], first), "a row that stays is the same object")
				AssertEq(w.summary.hidden, 4, "four rows left: 920002, 920003 (total 0), 920004 and 920005")
				AssertEq(w.summary.remaining, 2, "two rows remain")
				AssertEq(w.summary.reason, "complete", "a full answer ends the category")
				AssertEq(w.noOffersCalls, 1, "the absences are recorded once, as before")
				AssertEq(#w.noOffersKeys, 3, "for the three items with no offers")
				AssertEq(w.doneCalls, 1, "the end is reported once")
			end)
		end)

		Test("Known merge: keep on partial: a partial answer hides nothing; a refused page keeps every row", function()
			WithBudgets(5, 9, 60, function()
				local w = FakeWindow({ 920001, 920002, 920003 }, { [920001] = 500, [920002] = 700, [920003] = 900 })
				w.deps.materialize(3)
				w.refuse = "busy"
				KB.Answer(KB.NewJob(w.deps), w.list, Session({ Item(920001, 250, 2) }), false)
				RunFrames(w)
				AssertEq(Ids(w.list), "920001,920002,920003", "a partial answer hides nothing")
				AssertEq(w.noOffersCalls, 0, "and records nothing as absent")
				AssertEq(w.requests, 0, "the refused page is not counted as sent")
				AssertEq(w.summary.reason, "refused:busy", "the category ends with the rows it has")
				AssertEq(w.summary.hidden, 0, "nothing hidden")
			end)
		end)

		Test("Known merge: paging: a partial answer asks the next page at once; the full page merges again and hides; a late wait does nothing", function()
			WithBudgets(5, 9, 60, function()
				local w = FakeWindow({ 920001, 920002, 920003 }, {})
				w.deps.materialize(3)
				local job = KB.NewJob(w.deps)
				KB.Answer(job, w.list, Session({ Item(920001, 250, 2) }), false)
				RunFrames(w)
				AssertEq(w.requests, 1, "the first page is merged and the next one is asked")
				AssertEq(#w.timers, 1, "the awaited page has its wait")
				AssertEq(w.timers[1].sec, KB.PAGE_WAIT_SEC, "of PAGE_WAIT_SEC")
				AssertEq(Ids(w.list), "920001,920002,920003", "the rows stay while the next page is awaited")
				KB.Answer(job, w.list, Session({ Item(920001, 250, 2), Item(920003, 400, 1), Item(920009, 800, 1) }), true)
				RunFrames(w)
				AssertEq(Ids(w.list), "920001,920003,920009", "the full answer hides the item with no offers")
				AssertEq(w.summary.pages, 2, "two answers merged")
				AssertEq(w.summary.pageRequests, 1, "one page asked")
				AssertEq(w.summary.reason, "complete", "the category ends complete")
				AssertEq(w.requests, 1, "no further page is asked")
				w.timers[1].fn()
				AssertEq(w.doneCalls, 1, "the wait that runs after its answer ends nothing")
			end)
		end)

		Test("Known merge: paging cap: after MAX_EXTRA_PAGES pages the category ends with its rows kept, nothing hidden", function()
			WithBudgets(5, 9, 60, function()
				local w = FakeWindow({ 920001, 920002 }, {})
				w.deps.materialize(2)
				local job = KB.NewJob(w.deps)
				KB.Answer(job, w.list, Session({ Item(920001, 250, 1) }), false)
				RunFrames(w)
				for _ = 1, KB.MAX_EXTRA_PAGES do
					KB.Answer(job, w.list, Session({ Item(920001, 250, 1) }), false)
					RunFrames(w)
				end
				AssertEq(w.requests, KB.MAX_EXTRA_PAGES, "one page asked per partial answer, up to the cap")
				AssertEq(w.summary.reason, "cap", "the cap ends the category")
				AssertEq(w.summary.pageRequests, KB.MAX_EXTRA_PAGES, "the summary counts the pages asked")
				AssertEq(Ids(w.list), "920001,920002", "the rows are kept: a partial answer proves nothing")
				AssertEq(w.summary.hidden, 0, "nothing hidden")
			end)
		end)

		Test("Known merge: paging timeout: a page that does not come ends the category with its rows kept", function()
			WithBudgets(5, 9, 60, function()
				local w = FakeWindow({ 920001, 920002 }, {})
				w.deps.materialize(2)
				KB.Answer(KB.NewJob(w.deps), w.list, Session({ Item(920001, 250, 1) }), false)
				RunFrames(w)
				AssertEq(w.doneCalls, 0, "the category waits for its page")
				w.timers[1].fn()
				AssertEq(w.summary.reason, "page_timeout", "the wait ends the category")
				AssertEq(Ids(w.list), "920001,920002", "its rows are kept")
				AssertEq(w.summary.hidden, 0, "nothing hidden")
			end)
		end)

		Test("Known merge: paging cancel: a cancel while a page is awaited stops it at once; no page is asked and no end is reported", function()
			WithBudgets(5, 9, 60, function()
				local w = FakeWindow({ 920001, 920002 }, {})
				w.deps.materialize(2)
				local job = KB.NewJob(w.deps)
				KB.Answer(job, w.list, Session({ Item(920001, 250, 1) }), false)
				RunFrames(w)
				AssertEq(w.requests, 1, "the page is awaited")
				KB.Cancel(job, "query_changed")
				KB.Answer(job, w.list, Session({ Item(920001, 250, 1), Item(920002, 100, 1) }), true)
				RunFrames(w)
				w.timers[1].fn()
				AssertEq(w.requests, 1, "no further page is asked")
				AssertEq(w.doneCalls, 0, "the cancelled category reports no end")
				AssertEq(Ids(w.list), "920001,920002", "and the late answer hides nothing")
			end)
		end)

		Test("Known merge: hide and scroll: the scroll drops by the hidden rows above the view; the row that stays at the top keeps its place", function()
			WithBudgets(9, 9, 60, function()
				local w = FakeWindow({ 920001, 920002, 920003, 920004, 920005, 920006 }, {})
				w.deps.materialize(6)
				w.scrollOffset = 5 -- the view starts at row 6 (920006)
				KB.Answer(KB.NewJob(w.deps), w.list, Session({ Item(920004, 300, 1), Item(920006, 200, 1) }), true)
				RunFrames(w)
				AssertEq(Ids(w.list), "920004,920006", "four rows with no offers left")
				AssertEq(w.scrollOffset, 1, "the four hidden rows above the view: 5 - 4")
				AssertEq(w.list.rows[w.scrollOffset + 1].id, 920006, "the first visible row is still 920006")
			end)
		end)

		Test("Known merge: hide and scroll: a hidden row above the view moves the scroll up, never below zero", function()
			WithBudgets(9, 9, 60, function()
				local w = FakeWindow({ 920001, 920002, 920003 }, {})
				w.deps.materialize(3)
				w.scrollOffset = 1
				KB.Answer(KB.NewJob(w.deps), w.list, Session({ Item(920002, 300, 1) }), true)
				RunFrames(w)
				AssertEq(Ids(w.list), "920002", "the rows with no offers left")
				AssertEq(w.scrollOffset, 0, "the hidden row above the view: the scroll is 0 and stays there")
			end)
		end)

		Test("Known merge: hide all: when every row has no offers the list is empty and the end says nothing remains", function()
			WithBudgets(9, 9, 60, function()
				local w = FakeWindow({ 920001, 920002 }, {})
				w.deps.materialize(2)
				KB.Answer(KB.NewJob(w.deps), w.list, Session({}), true)
				RunFrames(w)
				AssertEq(#w.list.hits, 0, "no row is left")
				AssertEq(#w.list.rows, 0, "in the rows either")
				AssertEq(w.summary.remaining, 0, "the summary says nothing remains")
				AssertEq(w.summary.hidden, 2, "two rows hidden")
			end)
		end)

		Test("Known merge: hide with a sort: the scroll is read on the displayed order, and the rows stay paired with their hits", function()
			WithBudgets(9, 9, 60, function()
				local w = FakeWindow({ 920001, 920002, 920003 }, {})
				w.deps.materialize(3)
				w.sorted = true
				w.display = function() return { w.list.rows[3], w.list.rows[2], w.list.rows[1] } end
				w.scrollOffset = 2 -- displayed: 920003 and 920002 are above the view
				KB.Answer(KB.NewJob(w.deps), w.list, Session({ Item(920001, 90, 1), Item(920003, 60, 1) }), true)
				RunFrames(w)
				AssertEq(Ids(w.list), "920001,920003", "the survivors keep the manual order of the list")
				AssertEq(w.scrollOffset, 1, "the row 920002 above the view left: the scroll drops by one")
				AssertEq(w.repaints, 0, "a sorted list is drawn once, at the end")
				AssertEq(w.doneCalls, 1, "the end is reported once")
			end)
		end)

		Test("Browse answer in steps: the same rows and one price event as GetBrowseItems", function()
		local raw = {
			{ itemKey = { itemID = 920001, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = 4100, totalQuantity = 3 },
			{ itemKey = { itemID = 920002, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = 0, totalQuantity = 0 },
			{ itemKey = { itemID = 920003, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = 250, totalQuantity = 9 },
		}
		local ok, err = pcall(function()
			Api.GetBrowseResults = function() return raw end
			Api.HasFullBrowseResults = function() return true end
			local events = 0
			Agio.PriceFeed.Publish = function() events = events + 1 end
			local whole = Query.GetBrowseItems()
			AssertEq(events, 1, "GetBrowseItems publishes one price event")
			events = 0
			local session = Query.BeginBrowseAnswer()
			AssertEq(session.full, true, "the session holds what the client says about the results")
			local steps = 0
			while not Query.StepBrowseAnswer(session, 1, 1000) do
				steps = steps + 1
			end
			local stepped = Query.EndBrowseAnswer(session)
			AssertEq(steps, 2, "three entries, one a step")
			AssertEq(events, 1, "the session publishes one price event too")
			AssertEq(#stepped, #whole, "the same number of rows")
			for i = 1, #whole do
				AssertEq(stepped[i].id, whole[i].id, "row " .. i .. " is the same item")
				AssertEq(stepped[i].minPrice, whole[i].minPrice, "row " .. i .. " has the same price")
				AssertEq(stepped[i].totalQuantity, whole[i].totalQuantity, "row " .. i .. " has the same quantity")
			end
		end)
		RestoreAdapter()
		if not ok then
			error(err, 0)
		end
	end)

	Test("Absent items: each gets 0 in one price event, never a nil", function()
		local ok, err = pcall(function()
			local events = {}
			Agio.PriceFeed.Publish = function(map, source) events[#events + 1] = { map = map, source = source } end
			AssertEq(Query.RecordBrowseAbsent({ "i:920002", "i:920003" }), 2, "two items recorded")
			AssertEq(#events, 1, "one price event")
			AssertEq(events[1].map["i:920002"], 0, "the first shows 0")
			AssertEq(events[1].map["i:920003"], 0, "the second shows 0")
			AssertEq(Query.RecordBrowseAbsent({}), 0, "nothing to record for no items")
		end)
		RestoreAdapter()
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------------------
	-- The window: the Buy tab with the category rows, against the fake client
	-- ---------------------------------------------------------------------------
	local realCategories = Query.GetCategories
	local realReference = Agio.PriceEngine.GetReference
	local realListPrices = Agio.PriceEngine.GetListPrices
	local realKeys = Agio.PriceEngine.GetKnownItemKeys
	local realReadKnown = BI.ReadKnown
	local realCreateFrame, realTimer, realGetTime = _G.CreateFrame, _G.C_Timer, _G.GetTime
	local realNotify, realLog = Agio.Kit.Notify, Agio.Log
	local realAuctionHouse = _G.C_AuctionHouse

	local client, loading, captured
	local clock = 5000
	-- The last known prices of the synthetic items (the stored latest price, read through the price engine).
	local PRICES = {}
	-- The synthetic items of the index: class 7 (Alfa, Beta, Gamma) and class 2 (Delta).
	local NAMES = {
		[920001] = { "Alfa", 7, 5 },
		[920002] = { "Beta", 7, 5 },
		[920003] = { "Gamma", 7, 5 },
		[930001] = { "Delta", 2, 1 },
		[920004] = { "Epsilon", 7, 5 },
		[930002] = { "Zeta", 2, 1 },
	}
	local KEYS_ALL = { "i:920001", "i:920002", "i:920003", "i:930001" }
	-- The known keys the index reads (a test grows them the way a scan does: a new table, as the price engine gives).
	local keysNow = KEYS_ALL
	-- Counts BROWSE_INDEX_CHANGED: the list is told once per index change; a price update alone tells nothing (issue #154).
	local indexChanges = 0
	Agio.Events.On("BROWSE_INDEX_CHANGED", function() indexChanges = indexChanges + 1 end)
	local CATS = {
		{ id = "b:7", name = "Armas", filters = { { classID = 7 } }, subCategories = {} },
		{ id = "b:2", name = "Consumibles", filters = { { classID = 2 } }, subCategories = {} },
		{ id = "inv", name = "Por ranura", filters = { { classID = 7 } }, implicitFilter = 4, subCategories = {} },
	}

	local function NewWidget(kind, parent)
		local w = { _kind = kind, _parent = parent, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function(self) return NewWidget("Texture", self) end
				end
				if k == "IsShown" or k == "IsVisible" then
					return function(self) return self._shown end
				end
				if k == "Show" then
					return function(self) self._shown = true end
				end
				if k == "Hide" then
					return function(self) self._shown = false end
				end
				if k == "SetShown" then
					return function(self, v) self._shown = v and true or false end
				end
				if k == "SetText" then
					return function(self, v) self._text = tostring(v or "") end
				end
				if k == "GetText" then
					return function(self) return self._text end
				end
				if k == "SetScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				if k == "GetScript" then
					return function(self, ev) return self._scripts[ev] end
				end
				if k == "GetWidth" or k == "GetHeight" or k == "GetStringWidth" then
					return function() return 200 end
				end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then
					return function() return 100 end
				end
				if k == "GetFrameLevel" or k == "GetID" then
					return function() return 1 end
				end
				if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then
					return function() return 1 end
				end
				if k == "IsEnabled" or k == "HasFocus" or k == "IsMouseOver" then
					return function() return false end
				end
				return function() end
			end,
		})
	end

	-- Runs the queued timers (the index build's frames, the merge's frames, the gate's polls) until none is left.
	local function RunAfters(limit)
		local runs = 0
		while #client.afters > 0 and runs < (limit or 400) do
			local a = table.remove(client.afters, 1)
			a.fn()
			runs = runs + 1
		end
		return runs
	end

	-- Runs the queued merge frames only (not the page waits of PAGE_WAIT_SEC, which a test runs on purpose or never).
		local function RunFramesOnly(limit)
			local runs = 0
			while runs < (limit or 400) do
				local idx = nil
				for i = 1, #client.afters do
					if client.afters[i].sec < KB.PAGE_WAIT_SEC then
						idx = i
						break
					end
				end
				if not idx then
					break
				end
				local a = table.remove(client.afters, idx)
				a.fn()
				runs = runs + 1
			end
			return runs
		end

		local builtViews = {} -- the views of the test: they stay subscribed to the events, so they are hidden and emptied at its end
	local wasOpen = false -- the gate's state before a window test; the later test files rely on it
	-- The kept category tree of the house (Agio.db.ahCategoryCopy) is written by an open Buy window: the later files of the suite
	-- (the Browse window tests read the browse tree from it) get the tree the file last saw, so it is put back at the end.
	local savedCategoryCopy = nil
	local function Begin()
		wasOpen = Gate.IsAHOpen()
		savedCategoryCopy = Agio.db.ahCategoryCopy
		Agio.Events.Emit("AH_CLOSED")
		Gate.SetAHOpen(true)
		client = { sent = {}, afters = {}, more = 0 }
		loading, captured = {}, { events = {}, toasts = {} }
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			SendSearchQuery = function(itemKey) client.sent[#client.sent + 1] = { kind = "search", itemKey = itemKey } end,
			SendBrowseQuery = function(query) client.sent[#client.sent + 1] = { kind = "browse", query = query } end,
			QueryOwnedAuctions = function() return true end,
				RequestMoreBrowseResults = function()
					client.more = client.more + 1
					return true
				end,
		}
		_G.C_Timer = {
			After = function(sec, fn) client.afters[#client.afters + 1] = { sec = sec, fn = fn } end,
			NewTimer = function(sec, fn) return { sec = sec, fn = fn, Cancel = function(self) self.cancelled = true end } end,
		}
		Agio.Kit.Notify = function(message, kind) captured.toasts[#captured.toasts + 1] = { message = message, kind = kind } end
		Agio.Log = function(level, _, evt, msg, data)
			captured.events[#captured.events + 1] = { level = level, evt = evt, data = data or {} }
		end
		Gate.SetStateForTests(nil, false)
		Gate.ResetForTests()
		_G.GetTime = function() return clock end
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		Query.GetCategories = function() return CATS end
		Agio.PriceEngine.GetReference = function(key, opts)
			if opts and opts.market then
				return nil
			end
			if PRICES[key] then
				return PRICES[key], nil, "lowest"
			end
			return nil
		end
		Agio.PriceEngine.GetListPrices = function(key, opts)
			local lowest, _, lowTag = Agio.PriceEngine.GetReference(key, opts)
			local market, _, marketTag = Agio.PriceEngine.GetReference(key, { market = true, house = opts and opts.house })
			return lowTag == "lowest" and lowest or nil, marketTag == "typical" and market or nil
		end
		Agio.MODULES.ListPrices.Forget()
		keysNow = KEYS_ALL
		Agio.PriceEngine.GetKnownItemKeys = function() return keysNow end
		BI.ReadKnown = function(id)
			local n = NAMES[id]
			if not n then
				return nil
			end
			return n[1], n[2], n[3]
		end
		BI.Invalidate("test")
	end

	local function End()
		Agio.db.ahCategoryCopy = savedCategoryCopy
		for i = 1, #builtViews do
			builtViews[i]:SelectItemForTests(nil)
			builtViews[i]:Hide()
		end
		builtViews = {}
		Agio.Events.Emit("AH_CLOSED")
		_G.C_AuctionHouse, _G.C_Timer, _G.CreateFrame, _G.GetTime = realAuctionHouse, realTimer, realCreateFrame, realGetTime
		Agio.Kit.Notify, Agio.Log = realNotify, realLog
		Query.GetCategories = realCategories
		Agio.PriceEngine.GetReference = realReference
		Agio.PriceEngine.GetListPrices = realListPrices
		Agio.MODULES.ListPrices.Forget()
		Agio.PriceEngine.GetKnownItemKeys = realKeys
		BI.ReadKnown = realReadKnown
		RestoreAdapter()
		Gate.SetAHOpen(wasOpen)
		Gate.ResetForTests()
		BI.Invalidate("test")
		PRICES = {}
	end

	-- Runs fn inside a fresh window session; the session is closed even when fn fails.
	local function InWindow(fn)
		Begin()
		local ok, err = pcall(fn)
		End()
		if not ok then
			error(err, 0)
		end
	end

	-- The Buy view in Categories, with the handlers of the browse events captured.
	local function BuildBuy()
		local handlers = {}
		local prevRegister = Agio.Events.RegisterWoWEvent
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		local ok, root = pcall(function()
			return Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
		end)
		Agio.Events.RegisterWoWEvent = prevRegister
		if not ok then
			error(root, 0)
		end
		builtViews[#builtViews + 1] = root
		root:SelectModeForTests("categories")
		return root, handlers
	end

	local function IdsOf(root)
		local ids = {}
		local rows = root:GetBrowseItems() or {}
		for i = 1, #rows do
			ids[#ids + 1] = tostring(rows[i].id)
		end
		return table.concat(ids, ",")
	end

	local function RowOf(root, id)
		local rows = root:GetBrowseItems() or {}
		for i = 1, #rows do
			if rows[i].id == id then
				return rows[i]
			end
		end
		return nil
	end

	local function LastLoading()
		return loading[#loading]
	end

	local function Events(evt)
		local out = {}
		for i = 1, #captured.events do
			if captured.events[i].evt == evt then
				out[#out + 1] = captured.events[i]
			end
		end
		return out
	end

	-- The client's answer: its browse results are `entries`, and its browse event fires.
	local function Answer(handlers, entries, full)
		Api.GetBrowseResults = function() return entries end
		Api.HasFullBrowseResults = function() return full ~= false end
		handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
	end

	local function Entry(id, minPrice, qty)
		return {
			itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
			minPrice = minPrice, totalQuantity = qty or 1,
		}
	end

	-- The loading states of the window are kept while a test runs (the listener is registered once).
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("AH_LOADING_STATE", function(active, text)
			if loading then
				loading[#loading + 1] = { active = active, text = text }
			end
		end)
	end

	Test("Known rows: a picked category lists its known items at once with their last price, and the query still goes out", function()
		InWindow(function()
			PRICES = { ["i:920001"] = 1234, ["i:920002"] = 560 }
			-- The browse open builds the index in frames; the tree's draw never builds it. Built here at once, as the open would.
			local root = BuildBuy()
			AssertEq(BI.IsBuilt(), false, "the tree's first draw does not build the index")
			BI.Get()
			AssertEq(BI.IsBuilt(), true, "the index is built before the click")
			local sentBefore = #client.sent
			root:PickCategoryForTests("b:7")
			AssertEq(#client.sent - sentBefore, 1, "one browse query goes out at the click")
			AssertEq(client.sent[#client.sent].kind, "browse", "it is a browse query")
			AssertEq(IdsOf(root), "920001,920002,920003", "the known items of the category are listed by name")
			AssertEq(RowOf(root, 920001).minPrice, 1234, "the row shows its last known price, before any answer")
			AssertEq(RowOf(root, 920003).minPrice, 0, "an item with no known price shows 0 until its answer")
			AssertEq(LastLoading().text, Agio.Strings.T("ah", "updating_offers"), "while waiting, the non-blocking updating mark shows")
			AssertEq(#Events("browse.known.listed"), 1, "the listing is logged")
		end)
	end)

	Test("Known rows: the list comes in the saved order before the answer, and in the house's prices after it", function()
		InWindow(function()
			PRICES = { ["i:920001"] = 1234, ["i:920002"] = 560, ["i:920003"] = 900 }
			-- The live prices an earlier test left do not count here.
			local live = Agio.PriceFeed.Live()
			for id = 920001, 920009 do
				live["i:" .. id] = nil
			end
			local root, handlers = BuildBuy()
			BI.Get()
			root:SetItemOrderForTests("price")
			local ok, err = pcall(function()
				root:PickCategoryForTests("b:7")
				AssertEq(root:BrowseLoadStateForTests().total, 3, "the whole category is listed at the click")
				AssertEq(IdsOf(root), "920002,920003,920001", "the cheapest first, before any answer")
				Answer(handlers, { Entry(920001, 100, 3), Entry(920002, 700, 1), Entry(920003, 300, 1), Entry(920009, 200, 1) })
				RunAfters()
				AssertEq(IdsOf(root), "920001,920009,920003,920002", "after the answer the house's prices order the list")
				root:SetItemOrderForTests("")
				AssertEq(IdsOf(root), "920001,920002,920003,920009", "a category without a saved order is listed by name")
			end)
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Known rows: the order menu changes the list while the answer is awaited, and the answer still merges", function()
		InWindow(function()
			PRICES = { ["i:920001"] = 1234, ["i:920002"] = 560, ["i:920003"] = 900 }
			-- The live prices an earlier test left do not count here.
			local live = Agio.PriceFeed.Live()
			for id = 920001, 920009 do
				live["i:" .. id] = nil
			end
			local root, handlers = BuildBuy()
			BI.Get()
			root:PickCategoryForTests("b:7")
			local ok, err = pcall(function()
				root:SetItemOrderForTests("price")
				AssertEq(IdsOf(root), "920002,920003,920001", "ordered by the stored prices")
				root:SetItemOrderForTests("name")
				AssertEq(IdsOf(root), "920001,920002,920003", "ordered by name")
				root:SetItemOrderForTests("")
				AssertEq(IdsOf(root), "920001,920002,920003", "with no saved order, the name order again")
				root:SetItemOrderForTests("price")
				Answer(handlers, { Entry(920001, 100, 3), Entry(920002, 700, 1) })
				RunAfters()
				AssertEq(IdsOf(root), "920001,920002", "the answer merged into the list on screen")
				AssertEq(#Events("browse.known.merged"), 1, "once")
			end)
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Known rows: a big category is ordered over several frames, and an answer that comes first waits for it", function()
		InWindow(function()
			local first, count = 930001, 400
			keysNow = {}
			for i = 1, count do
				local id = first + i - 1
				keysNow[i] = "i:" .. id
				PRICES["i:" .. id] = 10000 - i
			end
			BI.ReadKnown = function(id) return string.format("Item %06d", id), 7, 5 end
			BI.Invalidate("test")
			local realStop = _G.debugprofilestop
			local ms = 0
			local root, handlers = BuildBuy()
			BI.Get()
			root:SetItemOrderForTests("price")
			local ok, err = pcall(function()
				-- Every reading of the clock is 2 ms later: a frame ends after a few checks.
				_G.debugprofilestop = function() ms = ms + 2 return ms end
				root:PickCategoryForTests("b:7")
				AssertEq(#Events("browse.known.listed"), 0, "the list is not ready in the frame of the click")
				Answer(handlers, { Entry(first, 5, 1) }, false)
				AssertEq(#Events("browse.known.merged"), 0, "the answer waits for the list")
				RunAfters()
				AssertEq(#Events("browse.known.listed"), 1, "the list is shown once, ordered")
				AssertEq(Events("browse.known.listed")[1].data.results, BI.MAX_RESULTS, "at most the limit of the open house")
				local ids = "," .. IdsOf(root) .. ","
				AssertTrue(ids:find("," .. (first + BI.MAX_RESULTS - 1) .. ",", 1, true) ~= nil, "the cheapest item of the first part is in it")
				AssertTrue(ids:find("," .. (first + count - 1) .. ",", 1, true) == nil, "an item past the first part is not read for the order")
				AssertEq(ids:sub(2, 7), tostring(first), "and the held answer merged: its item is the cheapest now")
			end)
			_G.debugprofilestop = realStop
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Categories: the first opening of the session has none picked and asks for one; the last one stays for the session", function()
		InWindow(function()
			Agio.UI.BuyView.KeepCategoryForTests(nil)
			local root = BuildBuy()
			BI.Get()
			root:Refresh()
			AssertEq(IdsOf(root), "", "nothing is listed")
			AssertEq(root:BrowseLoadStateForTests().empty, Agio.Strings.T("ahnav", "empty_pick_category"), "the list asks for a category")
			AssertEq(#client.sent, 0, "and no query goes out")
			AssertEq(root:IsListLoadingForTests(), false, "no loading rows")
			root:PickCategoryForTests("b:7")
			AssertEq(Agio.Config.GetLayout("ah").buyCategoryId, nil, "the category is not saved for the next session")
			root:ApplyBrowseMode(true)
			AssertEq(IdsOf(root), "920001,920002,920003", "the category picked last is listed again in the same session")
			Agio.UI.BuyView.KeepCategoryForTests(nil)
		end)
	end)

	Test("Categories: a click on the category on screen reads nothing again; another one, a text or a lost query does", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			BI.Get()
			AssertEq(root:IsCategoryListedForTests("b:7"), false, "nothing is listed yet")
			root:PickCategoryForTests("b:7")
			AssertEq(root:IsCategoryListedForTests("b:7"), true, "its answer is on its way: a second click waits for it")
			AssertEq(root:IsCategoryListedForTests("b:2"), false, "another category is read")
			Answer(handlers, { Entry(920001, 100, 3) })
			RunAfters()
			AssertEq(root:IsCategoryListedForTests("b:7"), true, "and once listed it is not read again")
			root:PickCategoryForTests("b:2")
			AssertEq(root:IsCategoryListedForTests("b:7"), false, "after another category it is read again")
			Agio.Events.Emit("AH_CLOSED")
			AssertEq(root:IsCategoryListedForTests("b:2"), false, "a query that lost its answer can be asked again")
		end)
	end)

	Test("Known rows: a big category shows the loading rows while it is ordered, and opens at once the second time", function()
		InWindow(function()
			local count = 400
			keysNow = {}
			local reads = 0
			for i = 1, count do
				keysNow[i] = "i:" .. (940000 + i)
				PRICES[keysNow[i]] = 10000 - i
			end
			BI.ReadKnown = function(id) return string.format("Item %06d", id), 7, 5 end
			BI.Invalidate("test")
			local stub = Agio.PriceEngine.GetListPrices
			Agio.PriceEngine.GetListPrices = function(...) reads = reads + 1 return stub(...) end
			local realStop, ms = _G.debugprofilestop, 0
			local root = BuildBuy()
			BI.Get()
			root:SetItemOrderForTests("price")
			reads = 0
			Agio.MODULES.ListPrices.Forget()
			local ok, err = pcall(function()
				local sawLoading = false
				local After = _G.C_Timer.After
				_G.C_Timer.After = function(sec, fn)
					After(sec, function()
						fn()
						sawLoading = sawLoading or root:IsListLoadingForTests()
					end)
				end
				_G.debugprofilestop = function() ms = ms + 7 return ms end
				root:PickCategoryForTests("b:7")
				RunAfters()
				_G.C_Timer.After = After
				AssertTrue(sawLoading, "the loading rows show while the order is worked out")
				AssertEq(root:IsListLoadingForTests(), false, "and leave with the list")
				AssertEq(#Events("browse.known.listed"), 1, "the list is shown")
				AssertEq(reads, BI.MAX_RESULTS, "only the prices of the first part are read, once each")
				_G.debugprofilestop = realStop
				root:PickCategoryForTests("b:7")
				AssertEq(reads, BI.MAX_RESULTS, "the second time no price is read again")
				Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED, { keys = { "i:940001" } })
				root:PickCategoryForTests("b:7")
				AssertEq(reads, BI.MAX_RESULTS + 1, "a price that changed is read again, and only that one")
			end)
			_G.debugprofilestop = realStop
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Known rows: the answer merges in place; the row objects, the order and the selection are kept", function()
		InWindow(function()
			PRICES = { ["i:920001"] = 1234 }
			local root, handlers = BuildBuy()
			root:PickCategoryForTests("b:7")
			RunAfters()
			local before = root:GetBrowseItems()
			local first, second = before[1], before[2]
			root:SelectItemForTests(first)
			Answer(handlers, { Entry(920001, 900, 3), Entry(920009, 800, 1) })
			RunAfters()
			AssertEq(IdsOf(root), "920001,920009", "the rows with no offers leave in one step (issue #231), the new item comes last")
			AssertTrue(rawequal(root:GetBrowseItems()[1], first), "the row of the answered item is the same object")
			AssertTrue(root:GetBrowseItems()[2].id == 920009 and second.id == 920002, "the next row is the new item: the one after it had no offers")
			AssertEq(RowOf(root, 920001).minPrice, 900, "the answered item shows its new price")
			AssertEq(RowOf(root, 920002), nil, "an item without offers in a full answer leaves the list")
			AssertEq(RowOf(root, 920009).minPrice, 800, "the added item shows its price")
			AssertTrue(root:GetSelectedItem() == first, "the selection is kept")
			AssertEq(LastLoading().active, false, "the updating mark ends with the merge")
			AssertEq(#Events("browse.known.merged"), 1, "the merge is logged once")
		end)
	end)

	Test("Known rows: a partial answer keeps the last known price of the items it does not hold", function()
		InWindow(function()
			PRICES = { ["i:920001"] = 1234, ["i:920002"] = 560 }
			local root, handlers = BuildBuy()
			root:PickCategoryForTests("b:7")
			RunAfters()
			Answer(handlers, { Entry(920001, 900, 3) }, false)
			RunAfters()
			AssertEq(RowOf(root, 920001).minPrice, 900, "the answered item is updated")
			AssertEq(RowOf(root, 920002).minPrice, 560, "an item the partial answer does not hold keeps its last known price")
			AssertEq(Events("browse.known.merged")[1].data.full, false, "the log says the answer was partial")
		end)
	end)

	Test("Known rows: a selected item with no offers leaves the list; its selection and panel stay, and the hidden rows are logged", function()
			InWindow(function()
				PRICES = { ["i:920001"] = 1234, ["i:920002"] = 560 }
				local root, handlers = BuildBuy()
				root:PickCategoryForTests("b:7")
				RunAfters()
				local selected = RowOf(root, 920002)
				root:SelectItemForTests(selected)
				Answer(handlers, { Entry(920001, 900, 3), Entry(920003, 400, 1) })
				RunAfters()
				AssertEq(IdsOf(root), "920001,920003", "the row of the selected item left: it has no offers")
				AssertTrue(root:GetSelectedItem() == selected, "the selected item stays selected, its panel is not closed")
				AssertEq(Events("browse.known.merged")[1].data.hidden, 1, "the log counts the hidden row")
			end)
		end)

		Test("Known rows: a full answer that leaves no row shows the category's empty state", function()
			InWindow(function()
				PRICES = { ["i:920001"] = 1234 }
				local root, handlers = BuildBuy()
				root:PickCategoryForTests("b:7")
				RunAfters()
				Answer(handlers, {})
				RunAfters()
				AssertEq(#(root:GetBrowseItems() or {}), 0, "every row left: nothing is for sale in the category")
				AssertEq(root:BrowseLoadStateForTests().empty, Agio.Strings.T("ahnav", "empty_category_none"),
					"the list shows the category's empty state")
			end)
		end)

		Test("Known rows: a partial answer asks the next page once it is merged; the full page then hides the rows with no offers", function()
			InWindow(function()
				PRICES = { ["i:920001"] = 1234 }
				local root, handlers = BuildBuy()
				root:PickCategoryForTests("b:7")
				RunFramesOnly()
				Answer(handlers, { Entry(920001, 900, 3) }, false)
				RunFramesOnly()
				AssertEq(client.more, 1, "the next page is asked once the first is merged")
				AssertEq(IdsOf(root), "920001,920002,920003", "the rows stay while the page is awaited")
				Api.GetBrowseResults = function() return { Entry(920001, 900, 3), Entry(920003, 400, 1) } end
				Api.HasFullBrowseResults = function() return true end
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_ADDED()
				RunFramesOnly()
				AssertEq(IdsOf(root), "920001,920003", "the full page hides the item with no offers")
				AssertEq(client.more, 1, "no further page is asked")
				AssertEq(Events("browse.known.merged")[1].data.pages, 2, "the log counts the two answers")
			end)
		end)

		Test("Known rows: a tab change stops the paging at once; no page is asked and the rows stay", function()
			InWindow(function()
				PRICES = { ["i:920001"] = 1234 }
				local root, handlers = BuildBuy()
				root:PickCategoryForTests("b:7")
				RunFramesOnly()
				Answer(handlers, { Entry(920001, 900, 3) }, false)
				RunFramesOnly()
				AssertEq(client.more, 1, "the page is awaited")
				root:CancelParkedQuery("tab_changed")
				RunAfters()
				AssertEq(#Events("browse.known.cancelled"), 1, "the merge is cancelled with the tab")
				AssertEq(#Events("browse.known.merged"), 0, "and it reports no end")
				AssertEq(IdsOf(root), "920001,920002,920003", "the rows stay")
			end)
		end)

		Test("Known rows: a category change cancels the merge; the late answer of the previous category never touches the new list", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			root:PickCategoryForTests("b:7")
			RunAfters()
			root:PickCategoryForTests("b:2")
			AssertEq(IdsOf(root), "930001", "the new category lists its own known item at once")
			AssertEq(LastLoading().text, Agio.Strings.T("ah", "updating_offers"), "the new category waits behind the updating mark")
			Answer(handlers, { Entry(920001, 111, 1), Entry(920002, 222, 1) })
			RunAfters()
			AssertEq(IdsOf(root), "930001", "the answer of the previous category does not change the new list")
			AssertEq(RowOf(root, 930001).minPrice, 0, "and its row is not touched by it")
			local cancelled = Events("browse.known.cancelled")
			AssertEq(#cancelled >= 1 and cancelled[1].data.reason, "query_changed", "the previous merge is cancelled, with its reason")
			Answer(handlers, { Entry(930001, 40, 2) })
			RunAfters()
			AssertEq(RowOf(root, 930001).minPrice, 40, "the new category's own answer is merged")
		end)
	end)

	Test("Known rows: hiding the tab cancels the merge; an answer that comes after leaves the list as it is", function()
		InWindow(function()
			PRICES = { ["i:920001"] = 1234 }
			local root, handlers = BuildBuy()
			root:PickCategoryForTests("b:7")
			RunAfters()
			root:CancelParkedQuery("tab_changed")
			Answer(handlers, { Entry(920001, 900, 3) })
			RunAfters()
			AssertEq(RowOf(root, 920001).minPrice, 1234, "the list keeps its last known price")
			AssertTrue(#Events("browse.known.cancelled") >= 1, "the cancel is logged")
		end)
	end)

	Test("Known rows: a list whose answer was cancelled is ordered again by the prices its rows show once one changes", function()
		InWindow(function()
			PRICES = { ["i:920001"] = 100, ["i:920002"] = 200, ["i:920003"] = 300 }
			Agio.PriceFeed.ClearLive("test")
			local root = BuildBuy()
			BI.Get()
			root:SetItemOrderForTests("price")
			local ok, err = pcall(function()
				root:PickCategoryForTests("b:7")
				RunAfters()
				AssertEq(IdsOf(root), "920001,920002,920003", "by the stored prices")
				root:CancelParkedQuery("tab_changed")
				Agio.PriceFeed.Publish({ ["i:920001"] = 900 }, "refresh")
				RunAfters()
				AssertEq(IdsOf(root), "920002,920003,920001", "the new price moves its row")
			end)
			Agio.PriceFeed.ClearLive("test")
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Known rows: a typed search takes the list as it always did; the category merge is cancelled", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			root:PickCategoryForTests("b:7")
			RunAfters()
			root:SearchText("abc")
			AssertEq(#client.sent, 2, "the typed search sends its own browse query")
			Answer(handlers, { Entry(920009, 800, 1) })
			RunAfters()
			AssertEq(IdsOf(root), "920009", "the answer replaces the list, as before")
		end)
	end)

	-- Issue #154: the normal Buy list of a category follows the index it reads. A category picked while the index knew less (or
	-- nothing) lists what a scan gives later, with no query; the rows, the selection and the list's place stay as they are.
	Test("Known rows #154: a category picked while the index is empty lists the items a scan gives later, with no new query", function()
		InWindow(function()
			keysNow = {}
			local root, handlers = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			RunAfters()
			AssertEq(IdsOf(root), "", "the index knows nothing yet: no row")
			Answer(handlers, {}, true)
			RunAfters()
			keysNow = KEYS_ALL
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			RunAfters()
			AssertEq(IdsOf(root), "920001,920002,920003", "the items the scan gave are listed")
			AssertEq(#client.sent, 1, "only the category query went out: none for the new items")
		end)
	end)

	Test("Known rows #154: a category picked when the index was complete lists its items at once", function()
		InWindow(function()
			local root = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			RunAfters()
			AssertEq(IdsOf(root), "920001,920002,920003", "the known items are listed at once")
		end)
	end)

	Test("Known rows #154: an item selected with its category highlighted keeps its row and its selection when the index gains items", function()
		InWindow(function()
			keysNow = { "i:920001" }
			local root = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			RunAfters()
			local row = RowOf(root, 920001)
			root:SelectItemForTests(row)
			keysNow = KEYS_ALL
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			RunAfters()
			AssertEq(IdsOf(root), "920001,920002,920003", "the gained items are listed after the selected one")
			AssertEq(RowOf(root, 920001), row, "the selected row is the same object")
			AssertEq(root:GetSelectedItemId(), 920001, "the selection is kept")
		end)
	end)

	Test("Known rows #154: the rows of a house answer stay, with their prices, when the index gains items after it", function()
		InWindow(function()
			keysNow = {}
			local root, handlers = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			RunAfters()
			Answer(handlers, { Entry(920001, 999, 2) }, true)
			RunAfters()
			AssertEq(IdsOf(root), "920001", "the house row is listed")
			keysNow = KEYS_ALL
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			RunAfters()
			-- The client has no name for the house's row here ("Objeto #920001"): by name it goes last.
			AssertEq(IdsOf(root), "920002,920003,920001", "the known items join it, each in its place by name")
			AssertEq(RowOf(root, 920001).minPrice, 999, "the house row keeps its price")
			AssertEq(#client.sent, 1, "no query is sent for them")
		end)
	end)

	Test("Known rows #154: the items a category gains while its house answer is awaited join the list when the answer comes", function()
		InWindow(function()
			keysNow = {}
			local root, handlers = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			RunAfters()
			keysNow = KEYS_ALL
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			RunAfters()
			AssertEq(IdsOf(root), "", "the answer is still awaited: the list waits for it, no row is drawn over it")
			Answer(handlers, { Entry(920001, 999, 2) }, true)
			RunAfters()
			AssertEq(IdsOf(root), "920002,920003,920001", "the answer's row and the items the index gained are listed, by name")
			AssertEq(RowOf(root, 920001).minPrice, 999, "the answer's price is kept")
			AssertEq(#client.sent, 1, "no query is sent for the gained items")
		end)
	end)

	Test("Known rows #154: a category that gains no items is not merged and its list is not drawn again", function()
		InWindow(function()
			keysNow = { "i:920001", "i:920002" }
			local root = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			RunAfters()
			local row = RowOf(root, 920001)
			local merged, changes = #Events("browse.index.merged"), indexChanges
			keysNow = { "i:920001", "i:920002", "i:930001" }
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			RunAfters()
			AssertEq(#Events("browse.index.joined") > 0, true, "the index did learn the item of the other category")
			AssertEq(IdsOf(root), "920001,920002", "the list is unchanged")
			AssertEq(RowOf(root, 920001), row, "the row object is the same")
			AssertEq(#Events("browse.index.merged"), merged, "no merge is logged")
			AssertEq(indexChanges, changes + 1, "the list is told of the index change, and nothing more")
		end)
	end)

	Test("Known rows #154: a category with no row once the house answered shows the short message, and the loading state while it waits", function()
		InWindow(function()
			keysNow = {}
			local root, handlers = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			RunAfters()
			AssertEq(root:BrowseLoadStateForTests().empty, nil, "while the answer is awaited the list shows no message (the loading label)")
			Answer(handlers, {}, true)
			RunAfters()
			AssertEq(root:BrowseLoadStateForTests().empty, Agio.Strings.T("ahnav", "empty_category_none"), "then the category says nothing is for sale")
		end)
	end)

	Test("Known rows #154: a search that only updates the prices of known items starts no join and does not tell the list", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			RunAfters()
			local row = RowOf(root, 920002)
			local changes, joins, merged, listed = indexChanges, #Events("browse.index.joined"), #Events("browse.index.merged"), #Events("browse.known.listed")
			Answer(handlers, { Entry(920002, 500, 2) })
			-- The price event a search answer sends (HouseLatest): the known item's price changed, no key is new.
			Agio.Events.Emit(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			-- A join is due JOIN_DELAY_SEC (5) after an index event: the frames run one by one, and no such timer may be armed.
			local armed = 0
			local runs = 0
			while #client.afters > 0 and runs < 400 do
				local a = table.remove(client.afters, 1)
				if a.sec == 5 then
					armed = armed + 1
				end
				a.fn()
				runs = runs + 1
			end
			AssertEq(armed, 0, "a price update with no new key arms no join")
			AssertEq(RowOf(root, 920002).minPrice, 500, "the answer's price is merged into the known row")
			AssertEq(indexChanges, changes, "the index did not change, so the list was not told")
			AssertEq(#Events("browse.index.joined"), joins, "no join pass ran")
			AssertEq(#Events("browse.index.merged"), merged, "no index merge ran")
			AssertEq(#Events("browse.known.listed"), listed, "the list was not listed again")
			AssertEq(RowOf(root, 920002), row, "the row object is kept")
		end)
	end)

	Test("Known rows: a category the client alone resolves lists nothing offline: the loading label and the answer, as before", function()
		InWindow(function()
			local root = BuildBuy()
			root:PickCategoryForTests("inv")
			AssertEq(IdsOf(root), "", "no row is listed offline")
			AssertEq(LastLoading().text, Agio.Strings.T("ah", "loading_search"), "the loading label shows, as it always did")
			AssertEq(#client.sent, 1, "the query goes out")
			AssertEq(#Events("browse.known.listed"), 0, "nothing is logged as listed")
		end)
	end)

	Test("Known rows: the index is never built on the click; the rows come when it is ready, then the answer merges", function()
		InWindow(function()
			PRICES = { ["i:920002"] = 560 }
			local root, handlers = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			AssertEq(BI.IsBuilt(), false, "the index is still not built: the click never builds it")
			AssertEq(IdsOf(root), "", "no row is listed on the click")
			AssertEq(LastLoading().text, Agio.Strings.T("ah", "loading_search"), "the loading label shows meanwhile")
			AssertEq(#client.sent, 1, "the query goes out at once")
			RunAfters()
			AssertEq(BI.IsBuilt(), true, "the index is built on the frames after the click")
			AssertEq(IdsOf(root), "920001,920002,920003", "then the known rows are listed")
			AssertEq(RowOf(root, 920002).minPrice, 560, "with their last known price")
			AssertEq(LastLoading().text, Agio.Strings.T("ah", "updating_offers"), "and the updating mark replaces the loading label")
			Answer(handlers, { Entry(920002, 500, 2) })
			RunAfters()
			AssertEq(RowOf(root, 920002).minPrice, 500, "the answer is merged into them")
		end)
	end)

	Test("Known rows: an answer that comes before the index is ready: nothing is listed over it", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			Answer(handlers, { Entry(920009, 800, 1) })
			RunAfters()
			AssertEq(IdsOf(root), "920009", "the answer shows its own rows")
			AssertEq(BI.IsBuilt(), true, "the index was still built, in the background")
		end)
	end)

	-- ---------------------------------------------------------------------------
		-- The category tree of the browse mode (issue #266): the client's tree while a house is open, kept for the browse mode
		-- (AgioDB.ahCategoryCopy); the live tree of the session, then the copy of the same language, then the index's tree.
		-- Synthetic categories only; the client's language and build are set by the test and put back at its end.
		-- ---------------------------------------------------------------------------
		local function Tree()
			return {
				{ id = "1", name = "Armas", filters = { { classID = 7 } }, subCategories = {
					{ id = "1:1", name = "Espadas", filters = { { classID = 7, subClassID = 5 } }, subCategories = {} },
					{ id = "1:2", name = "Hachas", filters = { { classID = 7, subClassID = 6 } }, subCategories = {} },
				} },
				{ id = "2", name = "Consumibles", filters = { { classID = 2 } }, subCategories = {} },
				{ id = "3", name = "Sin objetos", filters = {}, implicitFilter = 4, subCategories = {} },
			}
		end
		local TREE_TEXT = "1 Armas, 1:1 Espadas, 1:2 Hachas, 2 Consumibles, 3 Sin objetos"

		-- The rows of a category list as "id name, ..." (the order is part of what the tests check).
		local function TreeText(rows)
			local out = {}
			for i = 1, #rows do
				out[#out + 1] = rows[i].id .. " " .. rows[i].name
			end
			return table.concat(out, ", ")
		end

		-- True when a value holds plain data only (no function, no frame): what the saved copy must be.
		local function PlainOnly(v)
			local t = type(v)
			if t == "function" or t == "userdata" or t == "thread" then
				return false
			end
			if t == "table" then
				for k, x in pairs(v) do
					if not PlainOnly(k) or not PlainOnly(x) then
						return false
					end
				end
			end
			return true
		end

		-- Runs fn in a window session with the client's language (esES) and build (1.2.3.1) and the saved copy `opts.copy`;
		-- all of them are put back after it, also when fn fails.
		local function InTreeSession(opts, fn)
			local savedCopy = Agio.db.ahCategoryCopy
			local savedLocale, savedBuild = _G.GetLocale, Agio.ItemCatalog.ClientBuild
			_G.GetLocale = function() return "esES" end
			Agio.ItemCatalog.ClientBuild = function() return "1.2.3.1" end
			Agio.db.ahCategoryCopy = opts.copy
			local ok, err = pcall(function()
				InWindow(fn)
			end)
			Agio.db.ahCategoryCopy = savedCopy
			_G.GetLocale = savedLocale
			Agio.ItemCatalog.ClientBuild = savedBuild
			if not ok then
				error(err, 0)
			end
		end

		Test("Category tree: the browse mode lists the client's tree with the same ids, names and order as the house does", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return Tree() end
				local root = BuildBuy()
				local house = TreeText(root:CategoryRowsForTests())
				AssertEq(house, TREE_TEXT, "the house shows the client's tree, in its order")
				root:ApplyBrowseMode(true)
				AssertEq(TreeText(root:CategoryRowsForTests()), house, "the browse mode live tree is the same tree")
			end)
		end)

		Test("Category tree: the kept copy serves the browse mode when no house is open, with the same rows as the house", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return Tree() end
				local root = BuildBuy()
				AssertEq(TreeText(root:CategoryRowsForTests()), TREE_TEXT, "the house shows the client's tree")
				local copy = Agio.db.ahCategoryCopy
				AssertTrue(type(copy) == "table" and copy.locale == "esES" and copy.build == "1.2.3.1",
					"the house kept its tree, tagged with the client's language and build")
				Query.GetCategories = function() return {} end
				root:ApplyBrowseMode(true)
				AssertEq(TreeText(root:CategoryRowsForTests()), TREE_TEXT, "the browse mode reads the kept copy, the same rows")
				Query.GetCategories = function() return Tree() end
				root:ApplyBrowseMode(false)
				AssertEq(TreeText(root:CategoryRowsForTests()), TREE_TEXT, "the house lists the same rows again")
			end)
		end)

		Test("Category tree: the choice order is the live tree, the copy of this build, the copy of another build, then the index", function()
			local index = function() return { { id = "b:7", name = "Indice", filters = {}, subCategories = {} } } end
			local older = { locale = "esES", build = "1.2.2.1", tree = BI.CopyCategoryTree(Tree()) }
			InTreeSession({ copy = { locale = "esES", build = "1.2.3.1", tree = BI.CopyCategoryTree(Tree()) } }, function()
				local _, s1 = BI.PickCategoryTree(Tree(), "esES", "1.2.3.1", index)
				AssertEq(s1, "live", "a live tree of this session wins")
				local _, s2 = BI.PickCategoryTree({}, "esES", "1.2.3.1", index)
				AssertEq(s2, "kept", "then the copy of this build")
				Agio.db.ahCategoryCopy = older
				local _, s3 = BI.PickCategoryTree({}, "esES", "1.2.3.1", index)
				AssertEq(s3, "kept_build", "then the copy of another build of the same language")
				Agio.db.ahCategoryCopy = nil
				local tree, s4 = BI.PickCategoryTree({}, "esES", "1.2.3.1", index)
				AssertEq(s4, "index", "the index's tree is the fallback before the first visit")
				AssertEq(tree[1].id, "b:7", "and it is the index's own tree")
			end)
		end)

		Test("Category tree: a copy of another build is shown in browse mode; a copy of another language is not", function()
			InTreeSession({ copy = { locale = "esES", build = "1.2.2.1", tree = BI.CopyCategoryTree(Tree()) } }, function()
				Query.GetCategories = function() return {} end
				local root = BuildBuy()
				root:ApplyBrowseMode(true)
				AssertEq(TreeText(root:CategoryRowsForTests()), TREE_TEXT, "the copy of another build is better than the index")
				Agio.db.ahCategoryCopy = { locale = "frFR", build = "1.2.3.1", tree = BI.CopyCategoryTree(Tree()) }
				root:ApplyBrowseMode(false)
				root:ApplyBrowseMode(true)
				AssertTrue(TreeText(root:CategoryRowsForTests()) ~= TREE_TEXT, "a copy of another language is not used: the index's tree shows instead")
			end)
		end)

		Test("Category tree: with no copy and no live tree the browse mode shows the index's tree", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return {} end
				local root = BuildBuy()
				root:ApplyBrowseMode(true)
				AssertTrue(TreeText(root:CategoryRowsForTests()) ~= TREE_TEXT, "the fallback before the first visit: the index's tree, not the client's")
			end)
		end)

		Test("Category tree: a damaged copy is ignored and logged once", function()
			InTreeSession({ copy = { locale = "esES", build = "1.2.3.1", tree = "junk" } }, function()
				BI.ResetForTests()
				local _, s1 = BI.PickCategoryTree({}, "esES", "1.2.3.1", function() return {} end)
				local _, s2 = BI.PickCategoryTree({}, "esES", "1.2.3.1", function() return {} end)
				AssertEq(s1, "index", "a damaged copy is not used")
				AssertEq(s2, "index", "and it is not used again")
				AssertEq(#Events("browse.categories.damaged"), 1, "the damage is logged once")
			end)
		end)

		Test("Category tree: the kept copy is written only when the tree changed, and holds plain data only", function()
			InTreeSession({}, function()
				local writes = 0
				local realSet = Agio.Config.SetCategoryCopy
				Agio.Config.SetCategoryCopy = function(copy)
					writes = writes + 1
					realSet(copy)
				end
				local ok, err = pcall(function()
					AssertEq(BI.KeepCategoryTree(Tree(), "esES", "1.2.3.1"), true, "the first tree is kept")
					AssertEq(BI.KeepCategoryTree(Tree(), "esES", "1.2.3.1"), false, "the same tree is not written again")
					local changed = Tree()
					changed[#changed + 1] = { id = "4", name = "Nuevo", filters = { { classID = 4 } }, subCategories = {} }
					AssertEq(BI.KeepCategoryTree(changed, "esES", "1.2.3.1"), true, "a changed tree is kept")
					AssertEq(writes, 2, "two writes in all")
					AssertEq(Agio.db.ahCategoryCopy.tree[4].name, "Nuevo", "the copy holds the changed tree")
					AssertEq(PlainOnly(Agio.db.ahCategoryCopy), true, "the copy holds no function and no frame")
				end)
				Agio.Config.SetCategoryCopy = realSet
				if not ok then
					error(err, 0)
				end
			end)
		end)

		Test("Category tree: the count of a parent is not the count of its first subcategory (the cache keeps every filter)", function()
			InTreeSession({}, function()
				-- Direct count over the fixture: an item counts once in a node when any of its filters matches it.
				local function Direct(filters)
					local n = 0
					for _, key in ipairs(KEYS_ALL) do
						local id = tonumber(key:match("(%d+)$"))
						local item = NAMES[id]
						if item then
							for _, f in ipairs(filters) do
								if f.classID == item[2] and (f.subClassID == nil or f.subClassID == item[3]) then
									n = n + 1
									break
								end
							end
						end
					end
					return n
				end
				local parentFilters = { { classID = 7, subClassID = 5 }, { classID = 2 } }
				local subFilters = { { classID = 7, subClassID = 5 } }
				Query.GetCategories = function()
					return { { id = "5", name = "Mixto", filters = parentFilters, subCategories = {
						{ id = "5:1", name = "Solo cinco", filters = subFilters, subCategories = {} },
					} } }
				end
				BI.Get()
				local root = BuildBuy()
				root:CategoryRowsForTests()
				RunAfters()
				local rows = root:CategoryRowsForTests()
				AssertEq(rows[1].count, Direct(parentFilters), "the parent counts every item of its filters, once each")
				AssertEq(rows[2].count, Direct(subFilters), "the subcategory keeps its own count, not the parent's")
				AssertTrue(rows[1].count ~= rows[2].count, "the fixture tells the two apart")
			end)
		end)

		Test("Category tree: a category with only an implicit filter counts nothing and lists nothing offline", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return Tree() end
				local root = BuildBuy()
				BI.Get()
				root:ApplyBrowseMode(true)
				root:CategoryRowsForTests()
				RunAfters()
				local found = nil
				for _, row in ipairs(root:CategoryRowsForTests()) do
					if row.id == "3" then
						found = row
					end
				end
				AssertTrue(found ~= nil, "the client's category is in the tree")
				AssertEq(found.count, 0, "its rule is only an implicit filter the offline index cannot apply: nothing is counted")
				root:PickCategoryForTests("3")
				AssertEq(IdsOf(root), "", "and nothing is listed offline (no wrong items)")
			end)
		end)

		Test("Category tree: a stored selection that the shown tree does not have selects nothing, without an error", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return Tree() end
				Agio.UI.BuyView.KeepCategoryForTests("b:7")
				local root = BuildBuy()
				root:ApplyBrowseMode(true)
				AssertEq(IdsOf(root), "", "b:7 is not in the client's tree: nothing is selected or listed, and no error is raised")
				Agio.UI.BuyView.KeepCategoryForTests(nil)
			end)
		end)

		Test("Known rows: the player moved on before the index was ready: only the newest category is listed", function()
		InWindow(function()
			local root = BuildBuy()
			BI.Invalidate("test")
			root:PickCategoryForTests("b:7", true)
			root:PickCategoryForTests("b:2", true)
			RunAfters()
			AssertEq(IdsOf(root), "930001", "the old category is not listed over the new one")
		end)
	end)
end
