-- Offline tests for the page job of a Buy category (KnownBrowse): one answer is converted and marked over frames and handed to
-- the window in one page() call; the next page is asked by a scroll (More); every wait, retry, cooldown and cancel is tested
-- with fake deps (no frame, no client). Query.BeginBrowseAnswer and Query.Browse are checked against a fake client. Only
-- synthetic items are used (ids 920001 and up). Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local KB = Agio.MODULES.KnownBrowse
	local BI = Agio.MODULES.BrowseIndex
	local Api = Agio.AH.Api
	local Query = Agio.AH.Query
	local Gate = Agio.AH.Gate
	local Refusal = Agio.Enums.PurchaseRefusal

	-- A fake window: the deps of one job, its queued frames and timers, and what the window was given. perFrame caps the
	-- entries converted per frame; markCost is the clock time one market read takes (the clock is what the budget reads).
	local function Fake(opts)
		opts = opts or {}
		local f = { queue = {}, timers = {}, pages = {}, marked = {}, attempts = 0, requests = 0, refuseLeft = 0, clock = 0 }
		f.deps = {
			staleReason = function() return f.stale end,
			step = function(session, maxEntries)
				local cap = opts.perFrame or maxEntries
				local n = 0
				while session.pos < #session.raw and n < cap do
					session.pos = session.pos + 1
					n = n + 1
					session.items[#session.items + 1] = session.raw[session.pos]
				end
				return session.pos >= #session.raw
			end,
			finish = function(session) return session.items end,
			markMarket = function(item)
				f.marked[#f.marked + 1] = item.id
				f.clock = f.clock + (opts.markCost or 0)
			end,
			requestMore = function()
				f.attempts = f.attempts + 1
				if f.refuseLeft > 0 then
					f.refuseLeft = f.refuseLeft - 1
					return false, f.refuse
				end
				f.requests = f.requests + 1
				return true
			end,
			after = function(sec, fn) f.timers[#f.timers + 1] = { sec = sec, fn = fn } end,
			schedule = function(fn) f.queue[#f.queue + 1] = fn end,
			now = function() return f.clock end,
			page = function(items, info)
				f.pages[#f.pages + 1] = { items = items, info = info, marked = #f.marked }
			end,
		}
		f.job = KB.NewJob(f.deps)
		return f
	end

	-- Runs the queued frames (at most limit of them); returns how many ran.
	local function RunFrames(f, limit)
		local n = 0
		while #f.queue > 0 and n < (limit or 500) do
			table.remove(f.queue, 1)()
			n = n + 1
		end
		return n
	end

	-- Runs the first pending timer (of the given seconds, when given); false when there is none.
	local function RunTimer(f, sec)
		for i = 1, #f.timers do
			if sec == nil or f.timers[i].sec == sec then
				table.remove(f.timers, i).fn()
				return true
			end
		end
		return false
	end

	local function Item(id, qty)
		return {
			id = id, key = "i:" .. tostring(id), itemKey = { itemID = id }, name = "Synthetic " .. tostring(id),
			minPrice = 100, totalQuantity = qty or 1,
		}
	end

	local function Session(items, from)
		return { raw = items, pos = from or 0, items = {} }
	end

	local function Ids(items)
		local out = {}
		for i = 1, #items do
			out[#out + 1] = tostring(items[i].id)
		end
		return table.concat(out, ",")
	end

	-- An answer that holds new rows: converted and merged; the category is ready for a scroll.
	local function Partial(f, items)
		AssertEq(KB.Answer(f.job, Session(items), false), true, "the answer is accepted")
		RunFrames(f)
	end

	-- An answer that adds nothing (its only item is already on the list).
	local function Empty(f)
		AssertEq(KB.Answer(f.job, Session({ Item(920001) }), false), true, "the empty answer is accepted")
		RunFrames(f)
	end

	Test("Category page: one answer over several frames is one page() call, with its rows marked before it", function()
		local f = Fake({ perFrame = 1, markCost = 1 })
		AssertEq(KB.Answer(f.job, Session({ Item(920001), Item(920002), Item(920003) }), false), true, "the answer is accepted")
		AssertEq(KB.IsBusy(f.job), true, "it is converted meanwhile")
		local frames = RunFrames(f)
		AssertTrue(frames >= 4, "it takes several frames (" .. frames .. ")")
		AssertEq(#f.pages, 1, "one page() call for the answer")
		AssertEq(Ids(f.pages[1].items), "920001,920002,920003", "with its three new items")
		AssertEq(f.pages[1].marked, 3, "every row is marked when the page is given")
		AssertEq(f.pages[1].info.page, 1, "the first page")
		AssertEq(f.pages[1].info.count, 3, "and the rows so far")
		AssertEq(f.pages[1].info.full, false, "a partial answer")
		AssertEq(f.job.phase, "ready", "the category waits for a scroll")
	end)

	Test("Category page: the market value is read over frames, CONVERT_MS of it in each frame", function()
		local f = Fake({ perFrame = 6, markCost = 1 })
		KB.Answer(f.job, Session({ Item(920001), Item(920002), Item(920003), Item(920004), Item(920005), Item(920006) }), false)
		RunFrames(f, 1) -- converts the six entries
		AssertEq(#f.pages, 0, "no page yet")
		RunFrames(f, 1) -- marks CONVERT_MS of them
		AssertEq(#f.marked, KB.CONVERT_MS, "one frame marks CONVERT_MS rows")
		AssertEq(#f.pages, 0, "no page before every row is marked")
		RunFrames(f)
		AssertEq(#f.marked, 6, "every row is marked")
		AssertEq(#f.pages, 1, "one page() call for the whole answer")
		AssertEq(f.pages[1].marked, 6, "all rows are marked when page() runs")
	end)

	Test("Category page: an item with no quantity and a repeated id are skipped, and so is a repeat on a later page", function()
		local f = Fake()
		KB.Answer(f.job, Session({ Item(920001, 0), Item(920002, 3), Item(920002, 5), Item(920003, 1) }), false)
		RunFrames(f)
		AssertEq(Ids(f.pages[1].items), "920002,920003", "the zero-quantity item and the repeat are skipped")
		AssertEq(f.job.count, 2, "two rows counted")
		AssertEq(#f.marked, 2, "only the two new rows are marked")
		AssertEq(KB.More(f.job), true, "the next page is asked")
		AssertEq(KB.Answer(f.job, Session({ Item(920002, 4), Item(920001, 2) }), false), true, "the page is accepted")
		RunFrames(f)
		AssertEq(Ids(f.pages[2].items), "920001", "an item seen on an earlier page is not added again")
		AssertEq(f.pages[2].info.count, 3, "and the total is three")
	end)

	Test("Category page: a full answer ends the category: HasMore is false and no page is asked", function()
		local f = Fake()
		KB.Answer(f.job, Session({ Item(920001) }), true)
		RunFrames(f)
		AssertEq(f.pages[1].info.full, true, "the answer is full")
		AssertEq(f.job.phase, "done", "the category is done")
		AssertEq(KB.HasMore(f.job), false, "no more pages")
		AssertEq(KB.More(f.job), false, "a scroll asks nothing")
		AssertEq(f.attempts, 0, "no request is sent")
	end)

	Test("Category page: More asks once; a second More while the page is awaited asks nothing", function()
		local f = Fake()
		Partial(f, { Item(920001) })
		AssertEq(KB.More(f.job), true, "the first More asks the page")
		AssertEq(KB.IsWaiting(f.job), true, "the category waits for it")
		AssertEq(KB.More(f.job), false, "a second More while waiting asks nothing")
		AssertEq(f.attempts, 1, "one request in all")
		AssertEq(f.requests, 1, "and it went out")
		AssertEq(KB.HasMore(f.job), true, "the category has more")
	end)

	Test("Category page: a page that does not come in PAGE_WAIT_SEC ends the wait, More works again after MORE_WAIT_SEC", function()
		local f = Fake()
		Partial(f, { Item(920001) })
		AssertEq(KB.More(f.job), true, "the page is asked")
		AssertEq(f.timers[1].sec, KB.PAGE_WAIT_SEC, "its wait is PAGE_WAIT_SEC")
		AssertEq(RunTimer(f, KB.PAGE_WAIT_SEC), true, "the wait runs out")
		AssertEq(f.job.phase, "ready", "the category is ready again")
		AssertEq(KB.More(f.job), false, "More does nothing during the cooldown")
		AssertEq(RunTimer(f, KB.MORE_WAIT_SEC), true, "the cooldown ends")
		AssertEq(KB.More(f.job), true, "More asks the page again")
		AssertEq(f.requests, 2, "two pages asked in all")
	end)

	Test("Category page: a page that comes after its wait is refused", function()
		local f = Fake()
		Partial(f, { Item(920001) })
		KB.More(f.job)
		RunTimer(f, KB.PAGE_WAIT_SEC)
		AssertEq(KB.Answer(f.job, Session({ Item(920002) }), false), false, "the late page is not taken")
		AssertEq(#f.pages, 1, "no page is handed over for it")
	end)

	Test("Category page: throttled refusals are asked again, and the page goes out when the client takes it", function()
		local f = Fake()
		Partial(f, { Item(920001) })
		f.refuse, f.refuseLeft = Refusal.THROTTLED, 2
		AssertEq(KB.More(f.job), true, "the request is pending: it will be sent again")
		AssertEq(KB.IsWaiting(f.job), true, "the category waits")
		AssertEq(RunTimer(f, KB.PAGE_RETRY_SEC), true, "the first retry is due after PAGE_RETRY_SEC")
		AssertEq(RunTimer(f, KB.PAGE_RETRY_SEC), true, "the second retry is due")
		AssertEq(f.attempts, 3, "three attempts in all")
		AssertEq(f.requests, 1, "one request went out")
		AssertEq(f.timers[1].sec, KB.PAGE_WAIT_SEC, "the sent page has its wait")
	end)

	Test("Category page: throttled on every try: after PAGE_RETRIES retries the wait ends with the cooldown", function()
		local f = Fake()
		Partial(f, { Item(920001) })
		f.refuse, f.refuseLeft = Refusal.THROTTLED, 1000
		AssertEq(KB.More(f.job), true, "the first try is pending")
		for _ = 1, KB.PAGE_RETRIES do
			AssertEq(RunTimer(f, KB.PAGE_RETRY_SEC), true, "a retry is due")
		end
		AssertEq(RunTimer(f, KB.PAGE_RETRY_SEC), false, "no retry after the last one")
		AssertEq(f.attempts, 1 + KB.PAGE_RETRIES, "one try and PAGE_RETRIES retries")
		AssertEq(f.job.phase, "ready", "the category is ready")
		AssertEq(KB.More(f.job), false, "cooling down")
		AssertEq(f.timers[1].sec, KB.MORE_WAIT_SEC, "the cooldown is MORE_WAIT_SEC")
	end)

	Test("Category page: any other refusal ends the wait at once, with the cooldown and no retry", function()
		local f = Fake()
		Partial(f, { Item(920001) })
		f.refuse, f.refuseLeft = Refusal.BUSY, 1
		AssertEq(KB.More(f.job), false, "the page is refused")
		AssertEq(f.attempts, 1, "it is not asked again")
		AssertEq(f.job.phase, "ready", "the category is ready")
		AssertEq(KB.More(f.job), false, "cooling down")
		AssertEq(RunTimer(f, KB.MORE_WAIT_SEC), true, "the cooldown ends")
		AssertEq(KB.More(f.job), true, "after the cooldown the page is asked")
	end)

	Test("Category page: empty partial pages are asked on up to MAX_EMPTY_PAGES in a row, then the category is done", function()
		local f = Fake()
		Partial(f, { Item(920001) })
		AssertEq(KB.More(f.job), true, "the scroll asks the next page")
		local cap = KB.MAX_EMPTY_PAGES
		for i = 1, cap - 1 do
			Empty(f)
			AssertEq(#f.pages[#f.pages].items, 0, "empty page " .. i .. " hands over no row")
			AssertEq(KB.IsWaiting(f.job), true, "empty page " .. i .. ": the next page is asked by itself")
		end
		Empty(f)
		AssertEq(f.job.phase, "done", "the cap ends the category")
		AssertEq(KB.HasMore(f.job), false, "no more pages")
		AssertEq(f.requests, cap, "one request per page asked, up to the cap")
		AssertEq(KB.More(f.job), false, "a scroll asks nothing more")
	end)

	Test("Category page: a page with new rows starts the empty run again", function()
		local f = Fake()
		Partial(f, { Item(920001) })
		KB.More(f.job)
		for _ = 1, KB.MAX_EMPTY_PAGES - 2 do
			Empty(f)
		end
		Partial(f, { Item(920002) })
		AssertEq(f.job.phase, "ready", "a page with a new row waits for a scroll")
		AssertEq(KB.HasMore(f.job), true, "the category has more")
		KB.More(f.job)
		for _ = 1, KB.MAX_EMPTY_PAGES - 1 do
			Empty(f)
		end
		AssertEq(f.job.phase, "waiting", "the run is counted again from zero")
		Empty(f)
		AssertEq(f.job.phase, "done", "and the cap ends it after MAX_EMPTY_PAGES empty pages")
	end)

	Test("Category page: after a Restart the seen rows are read again and skipped; the category is not done", function()
		local f = Fake()
		Partial(f, { Item(920001), Item(920002) })
		AssertEq(f.job.consumed, 2, "two entries were read")
		KB.Restart(f.job)
		AssertEq(f.job.consumed, 0, "the next answer is read from the start")
		AssertEq(KB.More(f.job), true, "the page is asked again")
		AssertEq(KB.Answer(f.job, Session({ Item(920001), Item(920002) }), false), true, "the same results come back")
		RunFrames(f)
		AssertEq(#f.pages[#f.pages].items, 0, "no new row: the seen rows are skipped")
		AssertEq(KB.HasMore(f.job), true, "the category is not done by a catch-up page")
	end)

	Test("Category page: an answer is taken only while the job waits for one", function()
		local f = Fake()
		AssertEq(KB.Answer(f.job, nil, false), false, "no session: refused")
		AssertEq(KB.Answer(f.job, Session({ Item(920001) }), false), true, "the first answer is taken")
		AssertEq(KB.Answer(f.job, Session({ Item(920002) }), false), false, "an answer while converting is refused")
		RunFrames(f)
		AssertEq(KB.Answer(f.job, Session({ Item(920002) }), false), false, "an answer while ready is refused")
		AssertEq(KB.More(f.job), true, "the page is asked")
		AssertEq(KB.IsWaiting(f.job), true, "waiting")
		AssertEq(KB.Answer(f.job, Session({ Item(920002) }), false), true, "the awaited page is taken")
	end)

	Test("Category page: a cancel in each phase stops the job: no page, no request and no later callback", function()
		local cases = {
			{ name = "waiting", setup = function(f)
				Partial(f, { Item(920001) })
				AssertEq(KB.More(f.job), true, "a page is asked")
			end },
			{ name = "converting", setup = function(f)
				KB.Answer(f.job, Session({ Item(920001), Item(920002) }), false)
				RunFrames(f, 1)
			end },
			{ name = "ready", setup = function(f)
				Partial(f, { Item(920001) })
			end },
			{ name = "done", setup = function(f)
				KB.Answer(f.job, Session({ Item(920001) }), true)
				RunFrames(f)
			end },
		}
		for _, c in ipairs(cases) do
			local f = Fake({ perFrame = 1 })
			c.setup(f)
			local pages, attempts = #f.pages, f.attempts
			KB.Cancel(f.job, "query_changed")
			RunFrames(f)
			while RunTimer(f) do
			end
			AssertEq(f.job.phase, "cancelled", c.name .. ": the job is cancelled")
			AssertEq(#f.pages, pages, c.name .. ": no page is handed over")
			AssertEq(f.attempts, attempts, c.name .. ": no request is sent")
			AssertEq(KB.HasMore(f.job), false, c.name .. ": no more pages")
			AssertEq(KB.More(f.job), false, c.name .. ": More asks nothing")
			AssertEq(KB.Answer(f.job, Session({ Item(920009) }), false), false, c.name .. ": an answer is refused")
		end
	end)

	Test("Category page: a stale reason cancels the job, before its first frame or in the middle of an answer", function()
		local f = Fake({ perFrame = 1 })
		f.stale = "list_replaced"
		KB.Answer(f.job, Session({ Item(920001) }), false)
		RunFrames(f)
		AssertEq(f.job.phase, "cancelled", "the stale list cancels the answer before it starts")
		AssertEq(#f.pages, 0, "no page is handed over")
		local g = Fake({ perFrame = 1 })
		KB.Answer(g.job, Session({ Item(920001), Item(920002) }), false)
		RunFrames(g, 1)
		g.stale = "list_replaced"
		RunFrames(g)
		AssertEq(g.job.phase, "cancelled", "the stale list cancels the answer in the middle")
		AssertEq(#g.pages, 0, "no page is handed over")
		AssertEq(#g.marked, 0, "no market value is read")
	end)

	Test("Category page: BeginBrowseAnswer(from) starts the session at the entries already read, clamped to the results", function()
		local realGet, realFull = Api.GetBrowseResults, Api.HasFullBrowseResults
		local raw = { Item(920001), Item(920002), Item(920003) }
		local ok, err = pcall(function()
			Api.GetBrowseResults = function() return raw end
			Api.HasFullBrowseResults = function() return false end
			AssertEq(Query.BeginBrowseAnswer().pos, 0, "no argument: from the start")
			AssertEq(Query.BeginBrowseAnswer(2).pos, 2, "two entries read: the session starts at the third")
			AssertEq(Query.BeginBrowseAnswer(9).pos, 3, "clamped to the end of the results")
			AssertEq(Query.BeginBrowseAnswer(-4).pos, 0, "clamped to the start")
			AssertEq(Query.BeginBrowseAnswer(1).full, false, "the client's full flag is read with it")
			Api.HasFullBrowseResults = function() return true end
			AssertEq(Query.BeginBrowseAnswer(1).full, true, "a full answer says so")
			Api.GetBrowseResults = function() return nil end
			AssertEq(Query.BeginBrowseAnswer(1), nil, "no results: no session")
		end)
		Api.GetBrowseResults, Api.HasFullBrowseResults = realGet, realFull
		if not ok then
			error(err, 0)
		end
	end)

	Test("Category page: Query.Browse sorts by name only when asked, by price otherwise", function()
		local realHas, realSend, realReady = Api.Has, Api.SendBrowseQuery, Api.IsMessageSystemReady
		local sent = {}
		local ok, err = pcall(function()
			Api.Has = function(name)
				if name == "SendBrowseQuery" then return true end
				return realHas(name)
			end
			Api.SendBrowseQuery = function(query)
				sent[#sent + 1] = query
				return true
			end
			Api.IsMessageSystemReady = function() return true end
			AssertTrue(Api.SortOrderName() ~= Api.SortOrderPrice(), "the name sort and the price sort are different values")
			local function SortOf(byName)
				Gate.ResetForTests()
				Gate.SetStateForTests(true, false)
				AssertEq(Query.Browse("linen", nil, nil, "buy", byName), true, "the browse is sent")
				return sent[#sent].sorts[1].sortOrder
			end
			AssertEq(SortOf(true), Api.SortOrderName(), "by name: the name sort")
			AssertEq(SortOf(nil), Api.SortOrderPrice(), "by default: the price sort")
			AssertEq(SortOf(false), Api.SortOrderPrice(), "false: the price sort")
		end)
		Api.Has, Api.SendBrowseQuery, Api.IsMessageSystemReady = realHas, realSend, realReady
		Gate.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)

	Test("Category page: IsStale is false with no index; with one, an answer of another category is stale", function()
		local index = BI.Build({ "i:920001", "i:920002" }, function(id)
			if id == 920001 then return "Alfa", 7, 5 end
			return "Beta", 2, 1
		end)
		local seven = { { classID = 7 } }
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920002 } } }, nil, seven), false, "no index: nothing is stale")
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920002 } } }, index, seven), true, "items of another class: stale")
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920001 } } }, index, seven), false, "an item of this class: not stale")
	end)
end
