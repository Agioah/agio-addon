-- KnownBrowse: the rows of a Buy category that Agio already knows (BrowseIndex) are listed at once, and the answer of the
-- category browse is merged into them in place, spread over frames. No frame and no auction query here: the window passes
-- in what it reads and what it repaints (the deps of NewJob), so the offline tests run the merge without a frame.
--
-- The merge keeps the order of the list (no reorder in the Manual order), the rows the player sees (scroll, selection, the
-- hovered row) and adds the items the list did not have after the known ones. A known item absent from a FULL answer has no
-- auctions: it shows 0 ("seen with no offers", issue #220). Absent from a partial answer, it keeps its last known price.
--
-- Hiding (issue #231): a FULL answer ends the category. Its rows with no offers (and the rows the answer reports with a total
-- quantity of 0) leave the list in one step at the end; the scroll drops by the hidden rows above the view, and the selected
-- item and its open panel stay as they are. The client gives browse results in pages: a PARTIAL answer asks for the next page
-- (deps.requestMore), one page at a time, up to MAX_EXTRA_PAGES, and each page is merged as it comes. A page that does not come
-- within PAGE_WAIT_SEC, a refused request, the cap or a cancel ends the category with its rows kept: a partial answer proves
-- nothing, so nothing is hidden.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local KnownBrowse = {}
Agio.MODULES.KnownBrowse = KnownBrowse

--- Entries of the answer converted per frame, and milliseconds a frame may spend on them (the PREWARM pattern of BrowseIndex).
KnownBrowse.CONVERT_ENTRIES = 150
KnownBrowse.CONVERT_MS = 4
--- Known rows merged per frame, and the milliseconds a frame may spend on them.
KnownBrowse.MERGE_ROWS = 24
KnownBrowse.MERGE_MS = 4
--- Items the list did not have that are added per frame.
KnownBrowse.APPEND_ROWS = 60
--- Pages asked after the first one of a category, one at a time, and the most a category takes (issue #231).
KnownBrowse.MAX_EXTRA_PAGES = 5
--- Seconds a requested page may take before the category ends with the rows it has (the Sniper's watchdog is 6 s too).
KnownBrowse.PAGE_WAIT_SEC = 6.0
--- A page the client's throttle refuses is asked again after PAGE_RETRY_SEC seconds, at most PAGE_RETRIES times.
KnownBrowse.PAGE_RETRY_SEC = 0.5
KnownBrowse.PAGE_RETRIES = 4

local LOG = "ah"

-- Milliseconds of the client's frame profiler, or of the clock without it.
local function NowMs()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return (_G.GetTime and _G.GetTime() or 0) * 1000
end

--- True when a browse answer belongs to another category: some of its items are known to be in another class than the
--- category's filters, and none is in this one. A late answer of the category the player left is ignored this way; an answer
--- of this category always has an item inside it. Nothing is known about an item the index has no class for: it counts for nothing.
---@param raw table[] the client's browse results (entries with itemKey.itemID)
---@param index table BrowseIndex index (byId, with classID and subClassID)
---@param filters table[] the category's filters
---@return boolean stale
function KnownBrowse.IsStale(raw, index, filters)
	local BI = Agio.MODULES.BrowseIndex
	local matched, other = 0, 0
	for i = 1, #raw do
		local key = raw[i].itemKey
		local entry = type(key) == "table" and index.byId[tonumber(key.itemID) or -1] or nil
		if entry and entry.classID ~= nil then
			if BI.InFilters(entry, filters) then
				matched = matched + 1
			else
				other = other + 1
			end
		end
	end
	return other > 0 and matched == 0
end

--- Merges the answer of one item into its known row, in place. `fresh` is the answer's row of the item (nil when the answer
--- does not hold it); `full` says whether the answer holds every result. Returns "updated", "no_offers" or "kept".
---@param row table a row of the list (the object the list draws)
---@param fresh table|nil the answer's row of the same item
---@param full boolean
---@return string status
function KnownBrowse.MergeRow(row, fresh, full)
	if fresh then
		row.minPrice = tonumber(fresh.minPrice) or 0
		row.totalQuantity = tonumber(fresh.totalQuantity) or 0
		row.itemKey = fresh.itemKey or row.itemKey
		row.isCommodity = fresh.isCommodity
		return "updated"
	end
	if full then
		row.minPrice = 0
		row.totalQuantity = 0
		return "no_offers"
	end
	return "kept"
end

--- A merge job. `deps` (all supplied by the window):
---   list: the lazy list { hits = entries, rows = rows } the job merges into (rows[i] is the row of hits[i], or nil until built)
---   staleReason() -> string|nil, why the list on screen is no longer this job's (a newer list, a hidden window); nil while it is
---   step(session, maxEntries, maxMs) -> done, converts the answer (Query.StepBrowseAnswer)
---   finish(session) -> items, ends the conversion (Query.EndBrowseAnswer)
---   materialize(i): builds the rows up to hits[i]
---   markMarket(row)
---   isVisible(i) -> boolean, whether the row at index i is in the window's view
---   sorted() -> boolean, whether an order other than Manual is active (the list is then drawn once, at the end)
---   displayRows() -> rows, the rows in the order the window draws them (read before a hide; optional, the list's rows by default)
---   scroll() -> integer, setScroll(offset): the window's scroll offset (optional)
---   requestMore() -> ok, reason: asks the client for the next page of the category (the gate and the throttle are the
---     window's); reason is the refusal (Enums.PurchaseRefusal) or another string; ok sets the page as on its way
---   after(seconds, fn): runs fn later (optional: without it a page never times out and a refused page is not retried)
---   noOffers(keys): records the known items a full answer does not hold (Query.RecordBrowseAbsent)
---   repaint(): draws the list
---   done(summary): the merge ended (a full answer, or a partial one that will not get more pages)
---   schedule(fn): runs fn in a later frame
---   now() -> milliseconds (optional; the client clock by default)
---@param deps table
---@return table job
function KnownBrowse.NewJob(deps)
	return {
		deps = deps,
		phase = "idle",
		frames = 0,
		finished = false,
		cancelled = false,
		pos = 0,
		appendPos = 0,
		updated = 0,
		noOffers = 0,
		kept = 0,
		added = 0,
		hidden = 0,
		absent = {},
		drop = {},
		pages = 0,
		requests = 0,
		retries = 0,
		awaitPage = false,
		pageToken = 0,
		t0 = nil,
	}
end

local function Now(job)
	local now = job.deps.now or NowMs
	return now()
end

--- The budget check every browse slice uses (the builds and the counts of BrowseIndex too): true once budgetMs have passed
--- since t0, a NowMs reading taken when the slice began.
---@param t0 number
---@param budgetMs number
---@return boolean
function KnownBrowse.OverBudget(t0, budgetMs)
	return NowMs() - t0 >= budgetMs
end

local function Throttled(reason)
	local refusal = Agio.Enums and Agio.Enums.PurchaseRefusal
	return refusal ~= nil and reason == refusal.THROTTLED
end

--- Removes the rows of a full answer that have no offers, in one step, from the list (hits and rows together, so rows[i] stays
--- the row of hits[i]). The scroll drops by the hidden rows above the view. Returns how many rows left.
local function Hide(job)
	local d = job.deps
	local hits, rows = job.list.hits, job.list.rows
	local drop = job.drop
	local n = #hits
	local order = d.displayRows and d.displayRows() or rows
	local offset = d.scroll and d.scroll() or 0
	local hiddenAbove = 0
	for i = 1, math.min(offset, #order) do
		local r = order[i]
		if r and drop[r] then
			hiddenAbove = hiddenAbove + 1
		end
	end
	local w, hidden = 0, 0
	for i = 1, n do
		local r = rows[i]
		if r and drop[r] then
			hidden = hidden + 1
		else
			w = w + 1
			hits[w] = hits[i]
			rows[w] = r
		end
	end
	for i = w + 1, math.max(n, #rows) do
		hits[i] = nil
		rows[i] = nil
	end
	if d.setScroll then
		d.setScroll(math.max(0, offset - hiddenAbove))
	end
	return hidden
end

--- Ends a job: a full answer hides its rows with no offers and records the absent items; the window draws the list once and
--- is told the summary. A category that ends with a partial answer keeps every row.
---@param job table
---@param reason string "complete" | "cap" | "page_timeout" | "refused:<reason>" | "unavailable"
local function Finish(job, reason)
	job.finished = true
	job.phase = "done"
	job.awaitPage = false
	job.pageToken = job.pageToken + 1
	local d = job.deps
	if job.full then
		if #job.absent > 0 and d.noOffers then
			d.noOffers(job.absent)
		end
		job.hidden = Hide(job)
	end
	local durationMs = math.floor(Now(job) - job.t0 + 0.5)
	local remaining = #job.list.hits
	local summary = {
		updated = job.updated,
		noOffers = job.noOffers,
		kept = job.kept,
		added = job.added,
		hidden = job.hidden,
		remaining = remaining,
		frames = job.frames,
		pages = job.pages,
		pageRequests = job.requests,
		reason = reason,
		durationMs = durationMs,
		full = job.full,
	}
	Agio.Log("info", LOG, "browse.known.merged", "Category answer merged into the known rows", {
		updated = job.updated, noOffers = job.noOffers, kept = job.kept, added = job.added, hidden = job.hidden,
		remaining = remaining, pages = job.pages, pageRequests = job.requests, frames = job.frames,
		full = job.full == true, reason = reason,
	}, durationMs)
	if reason ~= "complete" then
		Agio.Log("warn", LOG, "browse.known.pages_stopped", "Category paging stopped before a full answer: the rows are kept", {
			reason = reason, pages = job.pages, pageRequests = job.requests, remaining = remaining,
		})
	end
	if d.done then
		d.done(summary)
	end
end

--- Stops a job: no later frame or page touches the list. A job that already ended is left alone.
---@param job table
---@param reason string why it stopped, for the log
function KnownBrowse.Cancel(job, reason)
	if job.finished or job.cancelled then
		return
	end
	job.cancelled = true
	job.awaitPage = false
	job.pageToken = job.pageToken + 1
	job.phase = "cancelled"
	Agio.Log("info", LOG, "browse.known.cancelled", "Category merge cancelled", {
		reason = reason or "unknown", frames = job.frames, updated = job.updated, added = job.added,
		pages = job.pages, pageRequests = job.requests,
	})
end

local Step
local RequestPage

--- Asks the client for the next page of a partial category, or ends the category when the cap is reached.
local function NextPage(job)
	if job.requests >= KnownBrowse.MAX_EXTRA_PAGES then
		return Finish(job, "cap")
	end
	job.requests = job.requests + 1
	job.pageToken = job.pageToken + 1
	job.retries = 0
	RequestPage(job, job.pageToken)
end

--- Sends one page request through the window. A throttled refusal is asked again a few times; any other refusal ends the
--- category with its rows. Once sent, the page has PAGE_WAIT_SEC: a page that does not come ends the category with its rows.
RequestPage = function(job, token)
	if job.finished or job.cancelled or token ~= job.pageToken then
		return
	end
	local d = job.deps
	local stale = d.staleReason and d.staleReason() or nil
	if stale then
		return KnownBrowse.Cancel(job, stale)
	end
	if not d.requestMore then
		return Finish(job, "unavailable")
	end
	local ok, why = d.requestMore()
	if ok then
		job.retries = 0
		job.awaitPage = true
		if d.after then
			d.after(KnownBrowse.PAGE_WAIT_SEC, function()
				if job.pageToken == token and job.awaitPage and not job.finished and not job.cancelled then
					Finish(job, "page_timeout")
				end
			end)
		end
		return
	end
	if Throttled(why) and d.after and job.retries < KnownBrowse.PAGE_RETRIES then
		job.retries = job.retries + 1
		d.after(KnownBrowse.PAGE_RETRY_SEC, function()
			RequestPage(job, token)
		end)
		return
	end
	Finish(job, "refused:" .. tostring(why))
end

--- Converts the answer and merges it, a budget per frame. Each frame repaints the list at most once, and only when a row in view
--- changed (and never while a sort is active: the sorted list is drawn once, at the end).
Step = function(job)
	if job.finished or job.cancelled then
		return
	end
	local d = job.deps
	local reason = d.staleReason()
	if reason then
		KnownBrowse.Cancel(job, reason)
		return
	end
	job.frames = job.frames + 1
	local t0 = Now(job)
	local visibleChanged = false
	local hits = job.list.hits

	if job.phase == "convert" then
		if d.step(job.session, KnownBrowse.CONVERT_ENTRIES, KnownBrowse.CONVERT_MS) then
			job.items = d.finish(job.session)
			job.byId, job.itemsCount = {}, #job.items
			for i = 1, #job.items do
				local item = job.items[i]
				if job.byId[item.id] == nil then
					job.byId[item.id] = item
				end
			end
			job.phase = "merge"
		end
	elseif job.phase == "merge" then
		local merged = 0
		while job.pos < #hits do
			local i = job.pos + 1
			d.materialize(i)
			local row = job.list.rows[i]
			if row then
				local fresh = job.byId[hits[i].id]
				local status = KnownBrowse.MergeRow(row, fresh, job.full)
				if status == "updated" then
					job.updated = job.updated + 1
				elseif status == "no_offers" then
					job.noOffers = job.noOffers + 1
					job.absent[#job.absent + 1] = row.key
				else
					job.kept = job.kept + 1
				end
				if job.full and (tonumber(row.totalQuantity) or 0) <= 0 then
					job.drop[row] = true
				end
				job.seen = job.seen or {}
				job.seen[hits[i].id] = true
				if d.isVisible(i) then
					visibleChanged = true
				end
			end
			job.pos = i
			merged = merged + 1
			if merged >= KnownBrowse.MERGE_ROWS or Now(job) - t0 >= KnownBrowse.MERGE_MS then
				break
			end
		end
		if job.pos >= #hits then
			job.phase = "append"
		end
	elseif job.phase == "append" then
		local seen = job.seen or {}
		local added = 0
		while job.appendPos < job.itemsCount do
			local item = job.items[job.appendPos + 1]
			job.appendPos = job.appendPos + 1
			-- A full answer adds no item with a total quantity of 0: it has nothing to show.
			local empty = job.full and (tonumber(item and item.totalQuantity) or 0) <= 0
			if item and not seen[item.id] and not empty then
				d.markMarket(item)
				hits[#hits + 1] = { id = item.id, key = item.key, name = item.name }
				job.list.rows[#job.list.rows + 1] = item
				seen[item.id] = true
				job.added = job.added + 1
				added = added + 1
				if d.isVisible(#hits) then
					visibleChanged = true
				end
			end
			if added >= KnownBrowse.APPEND_ROWS or Now(job) - t0 >= KnownBrowse.MERGE_MS then
				break
			end
		end
		job.seen = seen
		if job.appendPos >= job.itemsCount then
			job.phase = "finish"
		end
	end

	if job.phase == "finish" then
		if job.full then
			Finish(job, "complete")
			return
		end
		-- A partial answer: its rows are drawn, then the next page is asked (one at a time).
		d.repaint()
		NextPage(job)
		return
	end
	if visibleChanged and not d.sorted() then
		d.repaint()
	end
	d.schedule(function()
		Step(job)
	end)
end

--- Starts the merge of an answer into the known list. `list` is the lazy list the rows are merged into (the rows the window
--- shows). `session` is the answer read by Query.BeginBrowseAnswer; the job converts it in steps (deps.step), then merges it.
--- A later answer (the next page of the same category) merges again into the same job.
---@param job table
---@param list table { hits, rows }
---@param session table from Query.BeginBrowseAnswer
---@param full boolean the answer holds every result (Api.HasFullBrowseResults)
function KnownBrowse.Answer(job, list, session, full)
	if job.finished or job.cancelled then
		return
	end
	job.list = list
	job.session = session
	job.full = full == true
	job.phase = "convert"
	job.pos = 0
	job.appendPos = 0
	job.awaitPage = false
	job.pageToken = job.pageToken + 1
	job.pages = job.pages + 1
	job.t0 = job.t0 or Now(job)
	job.deps.schedule(function()
		Step(job)
	end)
end
