-- KnownBrowse: the page job of a Buy category. The client answers a browse in pages. Each answer is converted in steps
-- (deps.step), its new items (not seen before, with a total quantity above 0) get their market value over frames, and they
-- reach the list in one call per answer (deps.page). A partial category asks its next page when the player scrolls (More);
-- a full answer ends the category. No frame and no client call here: the window passes them in through deps.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local KnownBrowse = {}
Agio.MODULES.KnownBrowse = KnownBrowse

--- Entries of the answer converted per frame, and milliseconds a frame may spend on them (also the marking budget).
KnownBrowse.CONVERT_ENTRIES = 150
KnownBrowse.CONVERT_MS = 4
--- Empty partial pages in a row before the category ends.
KnownBrowse.MAX_EMPTY_PAGES = 5
--- Seconds a requested page may take before the category stops waiting for it (the Sniper's watchdog is 6 s too).
KnownBrowse.PAGE_WAIT_SEC = 6.0
--- Seconds before the next page may be asked after a page that did not come or was refused.
KnownBrowse.MORE_WAIT_SEC = 5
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
---@param index table|nil BrowseIndex index (byId, with classID and subClassID); nil means nothing is known
---@param filters table[] the category's filters
---@return boolean stale
function KnownBrowse.IsStale(raw, index, filters)
	if index == nil then
		return false
	end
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

--- The budget check every browse slice uses (the builds and the counts of BrowseIndex too): true once budgetMs have passed
--- since t0, a NowMs reading taken when the slice began.
---@param t0 number
---@param budgetMs number
---@return boolean
function KnownBrowse.OverBudget(t0, budgetMs)
	return NowMs() - t0 >= budgetMs
end

local function Now(job)
	local now = job.deps.now or NowMs
	return now()
end

local function Throttled(reason)
	local refusal = Agio.Enums and Agio.Enums.PurchaseRefusal
	return refusal ~= nil and reason == refusal.THROTTLED
end

--- Stops a job: no later frame, timer or page touches it. A job already cancelled is left alone.
---@param job table
---@param reason string why it stopped, for the log
function KnownBrowse.Cancel(job, reason)
	if job.cancelled then
		return
	end
	job.cancelled = true
	job.token = job.token + 1
	local from = job.phase
	job.phase = "cancelled"
	Agio.Log("info", LOG, "browse.category.cancelled", "Category paging cancelled", {
		reason = reason or "unknown", from = from, pages = job.pages, total = job.count,
	})
end

--- Ends a page request without a page: the category is ready, and it asks again only after MORE_WAIT_SEC.
local function Settle(job)
	job.phase = "ready"
	job.cooling = true
	job.coolId = job.coolId + 1
	local id = job.coolId
	job.deps.after(KnownBrowse.MORE_WAIT_SEC, function()
		if job.coolId == id and not job.cancelled then
			job.cooling = false
			if job.deps.onCooldownEnd then
				job.deps.onCooldownEnd()
			end
		end
	end)
end

local Send

--- Sends the page request of a token. A throttled refusal is asked again (PAGE_RETRY_SEC, PAGE_RETRIES times); any other
--- refusal ends the wait. A sent page has PAGE_WAIT_SEC to come.
---@return boolean asked the request is sent, or will be sent again
Send = function(job, token)
	if job.token ~= token or job.cancelled then
		return false
	end
	local ok, why = job.deps.requestMore(job)
	if ok then
		job.deps.after(KnownBrowse.PAGE_WAIT_SEC, function()
			if job.token == token and job.phase == "waiting" and not job.cancelled then
				Agio.Log("warn", LOG, "browse.category.page_timeout", "No page came for the category: it stops waiting", {
					pages = job.pages, total = job.count, waitSec = KnownBrowse.PAGE_WAIT_SEC,
				})
				Settle(job)
			end
		end)
		return true
	end
	if Throttled(why) and job.retries < KnownBrowse.PAGE_RETRIES then
		job.retries = job.retries + 1
		job.deps.after(KnownBrowse.PAGE_RETRY_SEC, function()
			Send(job, token)
		end)
		return true
	end
	Agio.Log("warn", LOG, "browse.category.page_refused", "The client refused the next page of the category", {
		reason = tostring(why), retries = job.retries, pages = job.pages, total = job.count,
	})
	Settle(job)
	return false
end

--- Asks the client for the next page of a partial category. Only when the category is ready and not cooling down.
---@param job table
---@return boolean asked
function KnownBrowse.More(job)
	if job.cancelled or job.phase ~= "ready" or job.cooling then
		return false
	end
	job.phase = "waiting"
	job.token = job.token + 1
	job.retries = 0
	return Send(job, job.token)
end

--- Takes the converted answer: its new items (not seen, with a total quantity above 0) wait for their market value.
local function Collect(job)
	local items = job.deps.finish(job.session)
	local pending = {}
	for i = 1, #items do
		local item = items[i]
		local id = item and item.id
		if id ~= nil and not job.seen[id] and (tonumber(item.totalQuantity) or 0) > 0 then
			job.seen[id] = true
			pending[#pending + 1] = item
		end
	end
	job.pending, job.markAt = pending, 0
end

--- The answer is merged: its new items reach the window in one page() call. A full answer ends the category; a partial one
--- waits for the next scroll, or asks the next page itself after an empty page (MAX_EMPTY_PAGES in a row end it).
local function Complete(job)
	local added = job.pending
	local n = #added
	local before = job.consumed
	job.consumed = #job.session.raw
	job.pending, job.session = nil, nil
	job.pages = job.pages + 1
	job.count = job.count + n
	if job.full then
		job.phase = "done"
		job.emptyRun = 0
	elseif n > 0 then
		job.phase = "ready"
		job.emptyRun = 0
	elseif job.consumed <= job.catchUp and job.consumed > before then
		-- Entries read before a Restart: an empty page here says nothing about the category, as long as the client gives more.
		job.phase = "ready"
	else
		job.emptyRun = job.emptyRun + 1
		job.phase = job.emptyRun >= KnownBrowse.MAX_EMPTY_PAGES and "done" or "ready"
	end
	local durationMs = math.floor(Now(job) - job.t0 + 0.5)
	Agio.Log("info", LOG, "browse.category.page", "Category page merged", {
		page = job.pages, added = n, total = job.count, full = job.full, frames = job.frames,
	}, durationMs)
	job.deps.page(added, { full = job.full, page = job.pages, count = job.count })
	if job.phase == "ready" and not job.full and n == 0 then
		KnownBrowse.More(job)
	end
end

--- One frame of an answer: converts a slice of it, then marks its new items within the CONVERT_MS budget, then completes.
local function Frame(job, token)
	if job.token ~= token or job.cancelled then
		return
	end
	local reason = job.deps.staleReason()
	if reason then
		return KnownBrowse.Cancel(job, reason)
	end
	job.frames = job.frames + 1
	if job.stage == "convert" then
		if job.deps.step(job.session, KnownBrowse.CONVERT_ENTRIES, KnownBrowse.CONVERT_MS) then
			Collect(job)
			job.stage = "mark"
		end
	else
		local t0 = Now(job)
		local pending = job.pending
		while job.markAt < #pending do
			job.markAt = job.markAt + 1
			job.deps.markMarket(pending[job.markAt])
			if Now(job) - t0 >= KnownBrowse.CONVERT_MS then
				break
			end
		end
		if job.markAt >= #pending then
			return Complete(job)
		end
	end
	job.deps.schedule(function()
		Frame(job, token)
	end)
end

--- Takes the answer of the category's request (the first one, or the next page). Only while the job waits for one.
---@param job table
---@param session table|nil from Query.BeginBrowseAnswer(job.consumed)
---@param full boolean the client holds every result (Api.HasFullBrowseResults)
---@return boolean accepted false unless the job waits for an answer
function KnownBrowse.Answer(job, session, full)
	if job.cancelled or job.phase ~= "waiting" or session == nil then
		return false
	end
	job.phase = "converting"
	job.token = job.token + 1
	job.session = session
	job.full = full == true
	job.stage = "convert"
	job.pending, job.markAt = nil, 0
	job.frames = 0
	job.t0 = Now(job)
	local token = job.token
	job.deps.schedule(function()
		Frame(job, token)
	end)
	return true
end

--- The client's results were replaced by another query: the next answer is read from the start (seen rows are skipped).
---@param job table
function KnownBrowse.Restart(job)
	job.catchUp = math.max(job.catchUp, job.consumed)
	job.consumed = 0
end

---@param job table
---@return boolean busy the answer is being converted
function KnownBrowse.IsBusy(job)
	return job.phase == "converting"
end

---@param job table
---@return boolean waiting a page is awaited
function KnownBrowse.IsWaiting(job)
	return job.phase == "waiting"
end

---@param job table
---@return boolean more the category may have another page
function KnownBrowse.HasMore(job)
	return not job.cancelled and job.phase ~= "done"
end

--- A page job. `deps` (all supplied by the window):
---   staleReason() -> string|nil, why the list on screen is no longer this job's (a newer list, a hidden window)
---   step(session, maxEntries, maxMs) -> done, converts the answer (Query.StepBrowseAnswer)
---   finish(session) -> items, ends the conversion (Query.EndBrowseAnswer)
---   markMarket(item), reads the market value of an item
---   requestMore(job) -> ok, reason: asks the client for the next page (the gate and the throttle are the window's)
---   after(seconds, fn): runs fn later (the page wait, the retries and the cooldown)
---   schedule(fn): runs fn in a later frame
---   page(items, info): the new items of one answer, info = { full, page, count }; called once per answer
---   now() -> milliseconds (optional; the client clock by default)
---@param deps table
---@return table job
function KnownBrowse.NewJob(deps)
	return {
		deps = deps, phase = "waiting", consumed = 0, pages = 0, seen = {}, count = 0, catchUp = 0,
		token = 0, coolId = 0, cooling = false, cancelled = false, emptyRun = 0, retries = 0,
		frames = 0, full = false, stage = nil, pending = nil, markAt = 0, session = nil, t0 = 0,
	}
end
