-- SearchBatches: the questions of a Buy search with several texts, and which answer belongs to which question (#258). The matching
-- items are asked in batches (Query.SearchItemKeys). The game does not say which question an answer belongs to, and it may answer
-- late, twice or never. This module is the only owner of the state of each batch: not sent, sent, answered or lost
-- (docs/spec/03-AH-UI-AND-FLIP-RADAR.md, "Several texts: the batches"). No frame and no client call here: the window passes them
-- in through deps, takes the quotes of every answer of a batch, and lists as unsold only what an answered batch did not hold.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local SearchBatches = {}
Agio.MODULES.SearchBatches = SearchBatches

local LOG = "ah"

local STATE = { NOT_SENT = "not_sent", SENT = "sent", ANSWERED = "answered", LOST = "lost" }
SearchBatches.STATE = STATE

--- Seconds a sent batch waits for its answer.
SearchBatches.WAIT_SEC = 6
--- Requests of one batch that may reach the game.
SearchBatches.MAX_TRIES = 3
--- Seconds before a batch with no answer at all is asked again.
SearchBatches.LOST_REST_SEC = 5
--- Seconds an earlier question may still be answered (the browse ledger gives a query up after the same time).
SearchBatches.LATE_SEC = 15
--- An answer that may be a repeat of the one before: seconds the batch still waits, and seconds before it is asked again. No
--- event is expected to repeat after both.
SearchBatches.REPEAT_SEC = 1
SearchBatches.REPEAT_REST_SEC = 2.5
--- A refused request is sent again after 0.5 s, QUICK_REFUSALS times, and then every 5 s, MAX_REFUSALS in a row at most.
SearchBatches.REFUSED_SEC = 0.5
SearchBatches.REFUSED_SLOW_SEC = 5
SearchBatches.QUICK_REFUSALS = 4
SearchBatches.MAX_REFUSALS = 30
--- Requests in a row with no answer at all that end the job.
SearchBatches.MAX_SILENT = 6

local function Log(level, event, message, data)
	Agio.Log(level, LOG, "browse.multi." .. event, message, data)
end

--- A job with no batches yet. `deps` (all supplied by the window):
---   first(send) -> "sent"|"parked"|"refused": runs the first request as the player's own query
---   send(keys) -> ok, reason: asks the game for the items of a batch
---   more() -> ok, reason: asks the game for the rest of the last answer
---   sent() -> number: the number of the last browse query sent (Query.BrowseLedger)
---   open() -> number[]: the browse queries of anybody that could have sent the answer that came (Query.OpenBrowsesAtAnswer)
---   close(number): that query has its answer (Query.CloseBrowse)
---   after(seconds, fn): runs fn later
---   read(session, done): lists the live quotes of an answer over frames, then calls done
---   wanted(again) -> boolean: the player needs more rows (`again`: the batch was asked before)
---   silent(): a batch got no answer at all
---   ended(info): the job ended, info = { unanswered = items with no answer, refused = the first request never went out }
---@param deps table
---@return table job
function SearchBatches.New(deps)
	return {
		deps = deps, batches = {}, byId = {}, current = nil, token = 0, sends = {}, own = {}, lastFor = nil,
		ready = false, started = false, asking = false, reading = 0, refusals = 0, silent = 0,
		ended = false, refused = false, cancelled = false,
	}
end

--- Stops a job: no later answer or timer touches it.
---@param job table
function SearchBatches.Cancel(job)
	job.cancelled = true
	job.token = job.token + 1
end

--- The items the game gave no answer for: the ones with no quote in the batches that are not answered.
---@param job table
---@return integer
function SearchBatches.Unanswered(job)
	local count = 0
	for i = 1, #job.batches do
		local b = job.batches[i]
		if b.state ~= STATE.ANSWERED then
			count = count + b.size - b.gotCount
		end
	end
	return count
end

local function End(job)
	job.ended = true
	job.token = job.token + 1
	local tries, answered = 0, 0
	for i = 1, #job.batches do
		local b = job.batches[i]
		tries = tries + b.tries
		answered = answered + (b.state == STATE.ANSWERED and 1 or 0)
	end
	local unanswered = SearchBatches.Unanswered(job)
	Log(unanswered > 0 and "warn" or "info", "ended", "The search with several texts ended", {
		batches = #job.batches, answered = answered, tries = tries, unanswered = unanswered, refused = job.refused,
	})
	job.deps.ended({ unanswered = unanswered, refused = job.refused })
end

-- The batch to ask now. nil and true when one has to rest first, nil and false when none is left.
local function Next(job)
	for i = 1, #job.batches do
		local b = job.batches[i]
		if b.state == STATE.LOST and not b.unproved and b.tries < SearchBatches.MAX_TRIES then
			if b.resting then
				return nil, true
			end
			return b, false
		end
	end
	for i = 1, #job.batches do
		if job.batches[i].state == STATE.NOT_SENT then
			return job.batches[i], false
		end
	end
	local resting = false
	for i = 1, #job.batches do
		local b = job.batches[i]
		if b.state == STATE.LOST and b.tries < SearchBatches.MAX_TRIES then
			if not b.resting then
				return b, false
			end
			resting = true
		end
	end
	return nil, resting
end

local Ask

-- Goes on with the job: asks the next batch when the player needs it, or ends the job when none is left.
local function Pump(job)
	if not job.ready or job.cancelled or job.ended or job.current or job.asking or job.reading > 0 then
		return
	end
	if job.silent >= SearchBatches.MAX_SILENT then
		return End(job)
	end
	local b, resting = Next(job)
	if not b then
		if not resting then
			End(job)
		end
		return
	end
	if job.started and not job.deps.wanted(b.tries > 0) then
		return
	end
	Ask(job, b)
end

-- sent -> lost. `why` is "silent" (no answer), "unproved" (answers that something else could have sent) or "repeat".
local function Lose(job, b, why)
	b.state = STATE.LOST
	b.unproved = why == "unproved"
	job.current = nil
	job.token = job.token + 1
	local rest = 0
	if why == "silent" then
		job.silent = job.silent + 1
		rest = SearchBatches.LOST_REST_SEC
	elseif why == "unproved" then
		rest = SearchBatches.LATE_SEC - SearchBatches.WAIT_SEC
	elseif why == "repeat" then
		rest = SearchBatches.REPEAT_REST_SEC
	end
	Log("warn", "lost", "The answer of a batch was not recognised in time", {
		batch = b.index, try = b.tries, why = why, items = b.size, live = b.gotCount,
	})
	if rest > 0 and b.tries < SearchBatches.MAX_TRIES then
		b.resting = true
		job.deps.after(rest, function()
			b.resting = false
			Pump(job)
		end)
	end
	if why == "silent" then
		job.deps.silent()
	end
	Pump(job)
end

-- Starts the wait of the current batch again. Every wait has its own token.
local function Wait(job, b)
	job.token = job.token + 1
	local token = job.token
	job.deps.after(SearchBatches.WAIT_SEC, function()
		if job.token == token and job.current == b and not job.cancelled then
			Lose(job, b, b.heard and "unproved" or "silent")
		end
	end)
end

local function CloseSend(job, send)
	for i = 1, #job.sends do
		if job.sends[i] == send then
			table.remove(job.sends, i)
			return
		end
	end
end

-- not sent or lost -> sent, only when the game took the request.
local function Send(job, b)
	if job.cancelled or job.ended then
		return false, "cancelled"
	end
	local ok, reason = job.deps.send(b.keys)
	if ok == false then
		return false, reason
	end
	b.state = STATE.SENT
	b.tries = b.tries + 1
	b.heard, b.unproved, b.moreAt, b.most = false, false, nil, 0
	b.number = job.deps.sent()
	job.own[b.number] = true
	b.numbers[#b.numbers + 1] = b.number
	job.current, job.asking, job.started, job.refusals = b, false, true, 0
	local send = { batch = b }
	job.sends[#job.sends + 1] = send
	job.deps.after(SearchBatches.LATE_SEC, function() CloseSend(job, send) end)
	Log("info", "sent", "A batch of a search with several texts was asked", {
		batch = b.index, batches = #job.batches, try = b.tries, items = b.size,
	})
	Wait(job, b)
	return true
end

local function TrySend(job, b)
	if job.cancelled or job.ended or not job.asking then
		return
	end
	if b.state == STATE.ANSWERED then
		-- A late answer came while the request waited for its turn.
		job.asking = false
		return Pump(job)
	end
	local ok, reason = Send(job, b)
	if ok then
		return
	end
	job.refusals = job.refusals + 1
	Log("info", "refused", "The request of a batch was refused: it is not a try", {
		batch = b.index, tries = b.tries, refusals = job.refusals, reason = tostring(reason),
	})
	if job.refusals >= SearchBatches.MAX_REFUSALS then
		job.asking = false
		return End(job)
	end
	local quick = job.refusals <= SearchBatches.QUICK_REFUSALS
	job.deps.after(quick and SearchBatches.REFUSED_SEC or SearchBatches.REFUSED_SLOW_SEC, function() TrySend(job, b) end)
end

Ask = function(job, b)
	job.asking = true
	if job.started then
		return TrySend(job, b)
	end
	if job.deps.first(function() return Send(job, b) end) == "refused" then
		SearchBatches.Dropped(job)
	end
end

--- The first request was refused, or dropped while it was parked: the job ends without asking anything.
---@param job table
function SearchBatches.Dropped(job)
	if job.started or job.cancelled or job.ended or not job.asking then
		return
	end
	job.asking, job.refused = false, true
	End(job)
end

--- Gives the job the items to ask, in batches. A list with none ends it.
---@param job table
---@param hits table[] { id, name }, in the order of the list
---@param perBatch integer
---@param makeKey fun(id: number): table the item key of an id
function SearchBatches.Start(job, hits, perBatch, makeKey)
	local b = nil
	for i = 1, #hits do
		local id = hits[i].id
		if id and not job.byId[id] then
			if not b or b.size >= perBatch then
				b = {
					index = #job.batches + 1, state = STATE.NOT_SENT, tries = 0, size = 0, keys = {}, hits = {}, names = {}, got = {},
					gotCount = 0, heard = false, unproved = false, resting = false, moreAt = nil, most = 0, doubtTry = nil,
					number = nil, numbers = {},
				}
				job.batches[b.index] = b
			end
			b.size = b.size + 1
			b.keys[b.size], b.hits[b.size] = makeKey(id), hits[i]
			b.names[id] = hits[i].name or ""
			job.byId[id] = b
		end
	end
	job.ready = true
	Pump(job)
end

-- The batch an answer belongs to: every item is of that one batch, and the game was asked for it. An answer with no item can only
-- be of the batch that waits.
local function OwnerOf(job, raw)
	if #raw == 0 then
		return job.current, "empty"
	end
	local owner = nil
	for i = 1, #raw do
		local key = raw[i].itemKey
		local b = type(key) == "table" and job.byId[tonumber(key.itemID) or -1] or nil
		if not b or (owner and owner ~= b) then
			return nil, "other_items"
		end
		owner = b
	end
	if owner and owner.tries == 0 then
		return nil, "not_asked"
	end
	return owner, nil
end

-- True when an earlier question with no answer yet could give this answer: any question of somebody else, and for an answer with no
-- item also another batch of this job that nothing live is known of.
local function OtherCouldAnswer(job, b, empty)
	local open = job.deps.open()
	for i = 1, #open do
		if not job.own[open[i]] then
			return true
		end
	end
	for i = 1, empty and #job.sends or 0 do
		local other = job.sends[i].batch
		if other ~= b and other.gotCount == 0 then
			return true
		end
	end
	return false
end

-- An answer of somebody else came: when only one question of somebody else was open, it was that one.
local function CloseOther(job)
	local open, other = job.deps.open(), nil
	for i = 1, #open do
		if not job.own[open[i]] then
			if other then
				return
			end
			other = open[i]
		end
	end
	if other then
		job.deps.close(other)
	end
end

-- sent or lost -> answered.
local function Prove(job, b, how)
	b.state = STATE.ANSWERED
	for i = 1, #job.sends do
		if job.sends[i].batch == b then
			table.remove(job.sends, i)
			break
		end
	end
	-- The batch has its answer: none of its questions stays open for the next search.
	for i = 1, #b.numbers do
		job.deps.close(b.numbers[i])
	end
	if job.current == b then
		job.current = nil
		job.token = job.token + 1
	end
	Log("info", "answered", "A batch was answered", {
		batch = b.index, try = b.tries, how = how, items = b.size, live = b.gotCount,
	})
	Pump(job)
end

-- The answer of the batch that waits is partial: the game is asked for the rest of it, once for each length.
local function AskMore(job, b, count, grew)
	if b.moreAt == count then
		return
	end
	b.moreAt = count
	if grew then
		Wait(job, b)
	end
	-- Another query took the results out of the client: there is no rest to ask for, and the wait of the batch ends by itself.
	if job.deps.sent() ~= b.number then
		return
	end
	local ok, reason = job.deps.more()
	if ok then
		return
	end
	Log("info", "refused", "The rest of a batch was refused", { batch = b.index, tries = b.tries, reason = tostring(reason) })
	local token = job.token
	job.deps.after(SearchBatches.REFUSED_SEC, function()
		if job.token == token and job.current == b and not job.cancelled and b.moreAt == count then
			b.moreAt = nil
			AskMore(job, b, count, false)
		end
	end)
end

--- Takes a browse answer, whoever asked for it and whenever it comes, also after the job ended.
---@param job table
---@param session table from Query.BeginBrowseAnswer(0)
---@param repeated boolean the answer before it was the same one
---@param added boolean|nil the event brings more results of an answer, not a new answer
function SearchBatches.Answer(job, session, repeated, added)
	if job.cancelled then
		return
	end
	local raw = session.raw
	local b, reason = OwnerOf(job, raw)
	if not b then
		Log("info", "stale", "An answer of another question was ignored", { entries = #raw, reason = reason })
		job.lastFor = nil
		if reason ~= "empty" and not repeated and not added then
			CloseOther(job)
		end
		return
	end
	local before = b.gotCount
	for i = 1, #raw do
		local id = tonumber(raw[i].itemKey.itemID)
		if id and not b.got[id] then
			b.got[id] = true
			b.gotCount = b.gotCount + 1
		end
	end
	local grew = b.gotCount > before
	-- More results nobody asked for this batch are a late page of an earlier search.
	local latePage = added == true and not (job.current == b and b.moreAt)
	-- A full answer never holds less than another answer of the same request.
	local shorter = #raw < b.most
	if not latePage then
		b.most = math.max(b.most, #raw)
	end
	-- The same answer can come again from the earlier question it was in doubt for, so an equal one is no proof in the try that was
	-- in doubt: the next try is.
	local echo = repeated and (job.lastFor ~= b or b.doubtTry == b.tries)
	job.lastFor = b
	job.silent = 0
	b.heard = true
	if #raw > 0 and (grew or not repeated) then
		job.reading = job.reading + 1
		job.deps.read(session, function()
			job.reading = job.reading - 1
			Pump(job)
		end)
	end
	if b.state == STATE.ANSWERED or job.ended then
		return
	end
	if b.gotCount >= b.size then
		return Prove(job, b, "complete")
	end
	if latePage then
		Log("info", "doubtful", "A late page of an earlier search holds items of a batch: only its quotes are taken", {
			batch = b.index, try = b.tries, live = b.gotCount, items = b.size, page = true,
		})
		return
	end
	if not session.full then
		if job.current == b then
			AskMore(job, b, #raw, grew)
		end
		return
	end
	local other = shorter or OtherCouldAnswer(job, b, #raw == 0)
	b.doubtTry = (echo or other) and b.tries or nil
	if not echo and not other then
		return Prove(job, b, "full")
	end
	Log("info", "doubtful", "Something else could have sent the answer of a batch: its quotes are taken and it goes on waiting", {
		batch = b.index, try = b.tries, live = b.gotCount, items = b.size, repeated = echo, earlier = other,
	})
	if echo and not other and job.current == b then
		local token = job.token
		job.deps.after(SearchBatches.REPEAT_SEC, function()
			if job.token == token and job.current == b and not job.cancelled then
				Lose(job, b, "repeat")
			end
		end)
	end
end

--- The player may need more rows (the list was drawn): goes on when nothing is on its way.
---@param job table
function SearchBatches.Want(job)
	Pump(job)
end

--- The items of the answered batches: what is not for sale among them is known to be unsold.
---@param job table
---@return table[] hits
function SearchBatches.AnsweredHits(job)
	local out = {}
	for i = 1, #job.batches do
		local b = job.batches[i]
		for h = 1, b.state == STATE.ANSWERED and b.size or 0 do
			out[#out + 1] = b.hits[h]
		end
	end
	return out
end

--- The names by item id of each batch that was asked and is not answered: the game may still answer it.
---@param job table
---@return table<number, string>[]|nil
function SearchBatches.WaitingNames(job)
	local out = {}
	for i = 1, #job.batches do
		local b = job.batches[i]
		if b.state == STATE.SENT or b.state == STATE.LOST then
			out[#out + 1] = b.names
		end
	end
	return #out > 0 and out or nil
end
