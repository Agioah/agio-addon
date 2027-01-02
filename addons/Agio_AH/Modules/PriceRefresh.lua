-- PriceRefresh: the refresh of the prices of the Buy tab's list on screen (the icon next to the search box). A run sends one
-- search per batch of up to BATCH item keys (C_AuctionHouse.SearchForItemKeys) and keeps one batch in flight: the next batch
-- goes after the answer of the previous one. The answer arrives as the browse results: the view hands them to run.Answer,
-- which prices the items of the batch and takes the answer away from the Categories list. An item of the batch that a COMPLETE
-- answer (Api.HasFullBrowseResults) does not hold has no offers in the open house: its absence is recorded (Query.RecordBrowseAbsent).
-- An empty complete answer holds none of the batch's items, but it is the batch's answer only when it is attributed to the batch
-- (AnswersBatch): an empty answer of a player's search, or a late one, proves nothing. An incomplete answer, a batch with no answer,
-- and an item listed without a buyout prove nothing: the item keeps its price.
-- Every batch goes through the gate as an automatic query of kind "refresh": a purchase in flight holds it, and a player request
-- that waits for the client is ahead of it. A batch the gate refuses waits and is sent when the client is ready. A late answer
-- (a batch that timed out, or a run that stopped) finds no batch in flight and is not taken.
-- No frame and no client API here: the view supplies them through the dependencies of PriceRefresh.New.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local PriceRefresh = {}
Agio.MODULES.PriceRefresh = PriceRefresh

--- Rows refreshed from a list that is longer than the list on screen (Categorías, Más vendidos, the materials).
PriceRefresh.CAP = 50
--- Item keys one batch search carries (one SearchForItemKeys per batch).
PriceRefresh.BATCH = 50
--- Seconds an answer may take before its batch is skipped (the answer of a search that never comes).
PriceRefresh.STEP_TIMEOUT_SEC = 6
--- Seconds between two tries of a batch the gate refused.
PriceRefresh.RETRY_SEC = 0.25
--- Seconds after which a browse query with no answer no longer casts doubt on an answer that names only items of the batch.
PriceRefresh.LOST_GAP_SEC = 5
--- Seconds between the answer of a batch (or a skipped batch) and the next one.
PriceRefresh.NEXT_STEP_SEC = 0.1
--- Seconds between two tries of a StartWhenFree request while the client is busy.
PriceRefresh.WAIT_SEC = 0.5

local LOG = "ah.refresh"

--- Guard reasons a StartWhenFree request waits out (another scan, or the Buy tab's or Arbitrage's refresh, holds the client).
local WAIT_REASONS = { buy_tab = true, sell_tab = true, quick_list = true, fullscan = true, sniper = true, deals = true }

--- Owners of the runs on screen (deps.owner): "buy" for the Buy tab, "sell" for the Sell tab, "quick" for the quick buy list
--- and "deals" for the Arbitrage window. Two runs never share the
--- client: each one's guard refuses while the other runs, so a batch answer always goes to the run that sent it.
local runningBy = {}

--- Every run created by PriceRefresh.New: run -> owner. Weak keys: a run that is dropped leaves the registry.
local registry = setmetatable({}, { __mode = "k" })

--- The last answer Dispatch took: `at` its frame time, `keys` its item keys (key -> true) and `empty` whether it had no items. A
--- second listener of that same answer (same frame, same keys, or the same empty answer) gets true, so it does not read the
--- answer as its own and it is not applied to the next batch.
local lastTaken = nil

--- The item keys of a browse answer as a set.
---@param items table[]
---@return table<string, boolean> keys
local function KeySet(items)
	local keys = {}
	for i = 1, #items do
		keys[items[i].key] = true
	end
	return keys
end

--- True when an answer names one of the keys of `keys` (key -> true).
---@param items table[]
---@param keys table<string, boolean>
---@return boolean
local function SharesKey(items, keys)
	for i = 1, #items do
		if keys[items[i].key] then
			return true
		end
	end
	return false
end

--- True while the run of `owner` is on.
---@param owner string
---@return boolean
function PriceRefresh.IsRunning(owner)
	return runningBy[owner] == true
end

--- Pumps every running refresh when the auction client becomes ready again.
function PriceRefresh.PumpAll()
	for run in pairs(registry) do
		if run.IsRunning and run.IsRunning() then
			run.Pump()
		end
	end
end

if Agio.Events and Agio.Events.On then
	Agio.Events.On("AH_THROTTLE_READY", PriceRefresh.PumpAll)
end

--- The default for the absent entries of a complete answer: their rows show no offers (Query.RecordBrowseAbsent).
---@param keys string[] item keys ("i:<id>")
local function RecordAbsent(keys)
	Agio.AH.Query.RecordBrowseAbsent(keys)
end

--- The ledger of the browse queries now (deps.browse, default Agio.AH.Query.BrowseLedger), nil when none is known.
---@param deps table
---@return table|nil
local function CurrentLedger(deps)
	if deps.browse then
		return deps.browse()
	end
	local Query = Agio.AH and Agio.AH.Query
	return Query and Query.BrowseLedger and Query.BrowseLedger() or nil
end

--- True when the browse answer that arrives now is the answer of a batch sent with `mark` (the ledger right after its send): no
--- browse query was sent after it, every query sent before it had been answered when it went out, and this is the first answer
--- since it went out. A player's search sent in the meantime, or an earlier query still unanswered, makes the answer not the batch's.
---@param mark table|nil
---@param ledger table|nil
---@return boolean
local function AnswersBatch(mark, ledger)
	return mark ~= nil and ledger ~= nil and mark.clean == true and ledger.sent == mark.sent
		and ledger.answered == mark.answered + 1
end

--- True when an answer with items is the batch's although an earlier query got no answer: nothing was sent after the batch, the
--- query before it went out at least LOST_GAP_SEC earlier, and every item of the answer is one of the batch. An empty answer
--- never counts here: it could be the late answer of the earlier query.
---@param mark table|nil
---@param ledger table|nil
---@param items table[]
---@param batchKeys table<string, boolean>
---@return boolean
local function NamesOnlyBatch(mark, ledger, items, batchKeys)
	if not mark or not ledger or #items == 0 or ledger.sent ~= mark.sent or (mark.gap or 0) < PriceRefresh.LOST_GAP_SEC then
		return false
	end
	for i = 1, #items do
		if not batchKeys[items[i].key] then
			return false
		end
	end
	return true
end

--- Whether the client says a browse answer holds every result (Api.HasFullBrowseResults), read now when `complete` is nil.
---@param complete boolean|nil
---@return boolean
local function IsComplete(complete)
	if complete ~= nil then
		return complete == true
	end
	local Api = Agio.AH and Agio.AH.Api
	return Api ~= nil and type(Api.HasFullBrowseResults) == "function" and Api.HasFullBrowseResults() == true
end

--- Routes a browse answer to the run that sent its batch. Every running run is asked (Answer) until one takes it; the answer is
--- then remembered, so another listener asked with the same answer in the same frame (same `now`, same item keys, or the same
--- empty answer) gets true too, without pricing it again. Any other answer (a search of the Buy tab, an empty one that is not
--- the batch's) is not taken: it stays with its own consumer. Returns false when no run takes it.
---@param items table[] the browse items (Agio.AH.Query.GetBrowseItems: key, minPrice)
---@param now number|nil the frame time (GetTime) of the answer
---@param complete boolean|nil the client says the answer holds every result; nil reads Api.HasFullBrowseResults
---@return boolean taken
function PriceRefresh.Dispatch(items, now, complete)
	local full = IsComplete(complete)
	local empty = #items == 0
	for run, owner in pairs(registry) do
		if run.IsRunning() and run.Answer(items, full) then
			lastTaken = { at = now, keys = KeySet(items), empty = empty }
			Agio.Log("debug", LOG, "dispatch.taken", "Browse answer taken by a price refresh", { owner = owner, items = #items })
			return true
		end
	end
	if now ~= nil and lastTaken and now == lastTaken.at and ((empty and lastTaken.empty) or SharesKey(items, lastTaken.keys)) then
		Agio.Log("debug", LOG, "dispatch.same_frame", "Browse answer already taken in this frame", { items = #items })
		return true
	end
	return false
end

--- The entries of `list` from index `from` on, with those whose key is in `firstKeys` (key -> true) moved to the front; both
--- groups keep their order. Returns a new list (the caller's list is not changed) and the number of entries moved.
---@param list table[]
---@param from number
---@param firstKeys table<string, boolean>
---@return table[] out
---@return number moved
local function FrontFirst(list, from, firstKeys)
	local out, rest, moved = {}, {}, 0
	for i = 1, from - 1 do
		out[#out + 1] = list[i]
	end
	for i = from, #list do
		local entry = list[i]
		if firstKeys[entry.key] then
			out[#out + 1] = entry
			moved = moved + 1
		else
			rest[#rest + 1] = entry
		end
	end
	for _, entry in ipairs(rest) do
		out[#out + 1] = entry
	end
	return out, moved
end

--- The entries of a run: the first `cap` rows of a list (every row when cap is nil), each item once by its list key.
--- A row that cannot be searched (no item key and no id) is left out.
---@param rows table[] the rows, in the order they are shown
---@param cap number|nil
---@return table[] entries { key, itemKey, name, quality, icon }
function PriceRefresh.Entries(rows, cap)
	local out, seen = {}, {}
	local count = math.min(#rows, cap or #rows)
	for i = 1, count do
		local row = rows[i]
		local key = type(row.key) == "string" and row.key or nil
		local itemKey = type(row.itemKey) == "table" and row.itemKey or nil
		if not itemKey and tonumber(row.id) then
			itemKey = Agio.AH.Api.MakeItemKey(tonumber(row.id), 0, 0)
		end
		if key and itemKey and not seen[key] then
			seen[key] = true
			out[#out + 1] = { key = key, itemKey = itemKey, name = row.name, quality = row.quality, icon = row.icon }
		end
	end
	return out
end

--- One refresh run. `deps` (all required unless marked):
---   owner string                     "buy" or "quick": the run that owns the client while it is on (optional)
---   now() -> number                  the clock (GetTime)
---   after(sec, fn)                   a timer (C_Timer.After); it may drop fn when the client has no timers
---   send(itemKeys) -> ok, refusal    one batch search through the gate, as a "refresh" query (Agio.AH.Query.SearchItemKeys)
---   apply(entry, copper)             the batch answered an entry with a price: its live minimum is recorded (copper > 0). An entry
---                                    the answer does not price is not passed: it keeps the price it last had
---   absent(keys)                     optional: the entries of a batch a complete answer does not hold (item keys "i:<id>").
---                                    Default Agio.AH.Query.RecordBrowseAbsent: their rows show no offers
---   browse() -> ledger|nil           optional: the ledger of the browse queries (Agio.AH.Query.BrowseLedger), read right after a
---                                    batch is sent and when an answer arrives. Default: the query service's ledger
---   close(number)                    optional: that browse query has its answer or was given up (Query.CloseBrowse, the default)
---   settle()                         optional: the ledger's earlier queries are given up (Query.SettleBrowse, the default)
---   guard() -> reason|nil            why the run may not go on ("fullscan", "sniper"); nil when it may
---   waiting() -> boolean             a player request waits for the client: the run yields to it (optional)
---   onProgress(done, total)          the run started, or a batch finished (answered or skipped) (optional)
---   onStop(reason, done, total)      the run ended: "done" or the reason it stopped (optional)
--- A price refresh run (PriceRefresh.New): the methods the view calls on it.
---@class AHPriceRefreshRun
---@field Start fun(list: table[], modeName: string): boolean, string|nil
---@field StartWhenFree fun(list: table[], modeName: string, opts: table|nil): string|boolean, string|nil
---@field Stop fun(reason: string|nil): boolean
---@field IsRunning fun(): boolean
---@field IsWaiting fun(): boolean
---@field Progress fun(): number, number
---@field Reprioritise fun(firstKeys: table<string, boolean>): number
---@field Answer fun(items: table[]): boolean
---@field Pump fun()

---@param deps table
---@return AHPriceRefreshRun run
function PriceRefresh.New(deps)
	local run = {}
	local running = false
	local owner = deps.owner or "other"
	local mode = nil
	local entries, total, first = {}, 0, 1
	local done, answered, skipped = 0, 0, 0
	local startedAt = 0
	-- Identity of the run (a timer of an earlier run does nothing) and of the batch (a timeout of an earlier batch does nothing).
	local token, batchSeq = 0, 0
	-- The batch in flight: { first, last, seq, sentAt }. Nil while no batch of the run waits for its answer.
	local inFlight = nil
	local retryArmed, retriedFirst = false, nil
	-- The StartWhenFree request waiting for the client: { seq, list, mode }. Nil when none waits.
	local pending, pendingSeq = nil, 0

	-- The batch in flight ends: its query is closed in the ledger, whether it has its answer or gives up.
	local function EndFlight()
		local mark = inFlight and inFlight.mark
		inFlight = nil
		if mark then
			local close = deps.close or (Agio.AH and Agio.AH.Query and Agio.AH.Query.CloseBrowse)
			if close then
				close(mark.sent)
			end
		end
	end

	local function Elapsed(since)
		return math.floor(math.max(0, deps.now() - since) * 10 + 0.5) / 10
	end

	local function Progress()
		if deps.onProgress then
			Agio.SafeCall(LOG, "progress", deps.onProgress, done, total)
		end
	end

	-- Ends the run. The state is cleared before onStop, so the view redraws it as stopped.
	local function End(reason)
		if not running then
			return false
		end
		running = false
		runningBy[owner] = nil
		token = token + 1
		EndFlight()
		Agio.Log("info", LOG, reason == "done" and "refresh.done" or "refresh.stop",
			reason == "done" and "Price refresh finished" or "Price refresh stopped", {
				reason = reason, mode = mode, done = done, total = total, answered = answered, skipped = skipped,
				durationSec = Elapsed(startedAt),
			})
		if deps.onStop then
			Agio.SafeCall(LOG, "stop", deps.onStop, reason, done, total)
		end
		return true
	end

	local Pump

	-- A timer that runs the next check of the run: it does nothing once the run has ended.
	local function Later(sec, fn)
		if deps.after then
			deps.after(sec, function()
				if running then
					fn()
				end
			end)
		end
	end

	-- The batch waits for the client (a refusal, or a player request ahead of it): it is tried again shortly.
	local function Retry(why)
		if retryArmed then
			return
		end
		retryArmed = true
		if retriedFirst ~= first then
			retriedFirst = first
			Agio.Log("debug", LOG, "refresh.retry", "Refresh batch waits for the client", { first = first, reason = why })
		end
		if deps.after then
			deps.after(PriceRefresh.RETRY_SEC, function()
				retryArmed = false
				if running then
					Pump()
				end
			end)
		end
	end

	-- The last index of the batch that starts at `start`.
	local function BatchEnd(start)
		return math.min(total, start + PriceRefresh.BATCH - 1)
	end

	-- Ends the current batch without an answer (refused for good, or timed out) and goes on with the next one.
	local function SkipBatch()
		local last = inFlight and inFlight.last or BatchEnd(first)
		local count = last - first + 1
		done = done + count
		skipped = skipped + count
		first = last + 1
		EndFlight()
		Progress()
		Later(PriceRefresh.NEXT_STEP_SEC, Pump)
	end

	Pump = function()
		if not running then
			return
		end
		local why = deps.guard and deps.guard() or nil
		if why then
			End(why)
			return
		end
		if inFlight then
			return
		end
		if first > total then
			End("done")
			return
		end
		if deps.waiting and deps.waiting() then
			Retry("player_request")
			return
		end
		local last = BatchEnd(first)
		local keys = {}
		for i = first, last do
			keys[#keys + 1] = entries[i].itemKey
		end
		local ok, refusal = deps.send(keys)
		if ok ~= false then
			batchSeq = batchSeq + 1
			local seq = batchSeq
			inFlight = { first = first, last = last, seq = seq, sentAt = deps.now(), mark = CurrentLedger(deps) }
			Agio.Log("debug", LOG, "refresh.batch.sent", "Refresh batch search sent", { first = first, last = last })
			if deps.after then
				deps.after(PriceRefresh.STEP_TIMEOUT_SEC, function()
					if running and inFlight and inFlight.seq == seq then
						Agio.Log("warn", LOG, "refresh.batch.timeout", "Refresh answer did not come: batch skipped", {
							first = inFlight.first, last = inFlight.last, waitedSec = PriceRefresh.STEP_TIMEOUT_SEC,
						})
						SkipBatch()
					end
				end)
			end
			return
		end
		if refusal == Agio.Enums.PurchaseRefusal.AH_CLOSED then
			End("ah_closed")
			return
		end
		if refusal == Agio.Enums.PurchaseRefusal.BUSY or refusal == Agio.Enums.PurchaseRefusal.THROTTLED then
			Retry(refusal)
			return
		end
		Agio.Log("warn", LOG, "refresh.batch.failed", "Refresh batch refused: batch skipped", {
			first = first, last = last, reason = refusal or "call_failed",
		})
		inFlight = { first = first, last = last }
		SkipBatch()
	end

	--- Starts a run over `list` (the entries of PriceRefresh.Entries). Returns true, or false and the reason it did not start:
	--- "running", "fullscan", "sniper" or "empty".
	---@param list table[]
	---@param modeName string the list mode, for the log
	---@return boolean ok
	---@return string|nil reason
	function run.Start(list, modeName)
		-- A start replaces a StartWhenFree request that still waits.
		pending = nil
		if running then
			return false, "running"
		end
		local why = deps.guard and deps.guard() or nil
		if why then
			Agio.Log("info", LOG, "refresh.refused", "Price refresh not started: another scan runs", { reason = why, mode = modeName })
			return false, why
		end
		if not list or #list == 0 then
			Agio.Log("info", LOG, "refresh.refused", "Price refresh not started: the list has no items", { reason = "empty", mode = modeName })
			return false, "empty"
		end
		running = true
		runningBy[owner] = true
		token = token + 1
		mode = modeName
		entries, total, first = list, #list, 1
		done, answered, skipped = 0, 0, 0
		inFlight, retriedFirst = nil, nil
		startedAt = deps.now()
		Agio.Log("info", LOG, "refresh.start", "Price refresh started", { mode = modeName, count = total })
		Progress()
		Pump()
		return true
	end

	--- Stops the run with its reason ("mode_changed", "tab_changed", "ah_closed", "fullscan_started", "sniper_started",
	--- "second_click", ...). Nothing is sent after it. Returns false when no run was on.
	---@param reason string
	---@return boolean
	function run.Stop(reason)
		pending = nil
		return End(reason or "stopped")
	end

	-- A timer that tries the waiting request again (see StartWhenFree).
	local Attempt
	local function ScheduleAttempt(seq)
		if deps.after then
			deps.after(PriceRefresh.WAIT_SEC, function()
				Attempt(seq)
			end)
		end
	end

	--- One try of the waiting request: it starts once the client is free, waits again while a wait reason holds, and ends when
	--- it is stopped, replaced or refused for another reason.
	Attempt = function(seq)
		local req = pending
		if not req or req.seq ~= seq or running then
			return
		end
		local why = deps.guard and deps.guard() or nil
		if why and WAIT_REASONS[why] then
			ScheduleAttempt(seq)
			return
		end
		pending = nil
		if why then
			Agio.Log("info", LOG, "refresh.refused", "Price refresh not started: another scan runs", { reason = why, mode = req.mode })
			return
		end
		run.Start(req.list, req.mode)
	end

	--- Starts the run like Start, but when the client is busy (the guard answers "buy_tab", "quick_list", "fullscan" or "sniper")
	--- the request waits: it is tried every PriceRefresh.WAIT_SEC until it starts, or until run.Stop or a newer Start or
	--- StartWhenFree replaces it. `opts.firstKeys` (key -> true) puts those entries first in the queue (see Reprioritise).
	--- Returns "started", "waiting", or false and the reason ("running", "empty", or the guard's other refusal).
	---@param list table[]
	---@param modeName string the list mode, for the log
	---@param opts table|nil { firstKeys = { [key] = true } }
	---@return string|boolean result
	---@return string|nil reason
	function run.StartWhenFree(list, modeName, opts)
		if running then
			return false, "running"
		end
		if not list or #list == 0 then
			Agio.Log("info", LOG, "refresh.refused", "Price refresh not started: the list has no items", { reason = "empty", mode = modeName })
			return false, "empty"
		end
		if opts and type(opts.firstKeys) == "table" then
			list = FrontFirst(list, 1, opts.firstKeys)
		end
		pendingSeq = pendingSeq + 1
		pending = { seq = pendingSeq, list = list, mode = modeName }
		local why = deps.guard and deps.guard() or nil
		if why and not WAIT_REASONS[why] then
			pending = nil
			Agio.Log("info", LOG, "refresh.refused", "Price refresh not started: another scan runs", { reason = why, mode = modeName })
			return false, why
		end
		if why then
			Agio.Log("info", LOG, "refresh.waiting", "Price refresh waits for the client", {
				reason = why, mode = modeName, count = #list,
			})
			ScheduleAttempt(pendingSeq)
			return "waiting"
		end
		pending = nil
		local ok, reason = run.Start(list, modeName)
		if ok then
			return "started"
		end
		return false, reason
	end

	---@return boolean true while a StartWhenFree request waits for the client
	function run.IsWaiting()
		return pending ~= nil
	end

	--- Moves the entries not yet sent whose key is in `firstKeys` (key -> true) to the front of the queue, keeping their order.
	--- Entries already answered or in flight are not touched. Returns the number of entries moved (0 when no run is on).
	---@param firstKeys table<string, boolean>
	---@return number moved
	function run.Reprioritise(firstKeys)
		if not running or type(firstKeys) ~= "table" then
			return 0
		end
		local from = (inFlight and inFlight.last or first - 1) + 1
		local out, moved = FrontFirst(entries, from, firstKeys)
		entries = out
		if moved > 0 then
			Agio.Log("debug", LOG, "refresh.reprioritise", "Refresh queue reordered", { moved = moved, mode = mode })
		end
		return moved
	end

	--- The browse results arrived. When a batch of the run waits for them, and they name one of its items, they are its answer:
	--- every item of the batch that the answer prices (a minimum buyout above 0) is priced from them, and the answer is taken
	--- (true), so the Categories list does not read it. An item of the batch that a complete answer does not name has no offers:
	--- it is recorded absent (absent, by default Query.RecordBrowseAbsent). That absence is written only when the answer is the
	--- batch's own (AnswersBatch): a complete answer of a player's search that names some items of the batch says nothing about
	--- the others. An empty answer is the batch's only when it is attributed to it and complete: then none of the batch's items
	--- holds offers and all of them are recorded absent. An empty answer that is not attributed, or not complete, is not taken
	--- and writes nothing: the batch times out. An item the answer names without a buyout, or any item of an incomplete answer,
	--- keeps the price it had: a refresh never writes 0 or nothing over a known price from a partial answer. Otherwise nothing
	--- is taken (false).
	---@param items table[] the browse items (Agio.AH.Query.GetBrowseItems: key, minPrice)
	---@param complete boolean|nil the client says the answer holds every result (false when nil)
	---@return boolean taken
	function run.Answer(items, complete)
		if not running or not inFlight then
			return false
		end
		local batch = inFlight
		local ledger = CurrentLedger(deps)
		local owned = AnswersBatch(batch.mark, ledger)
		if not owned then
			local batchKeys = {}
			for i = batch.first, batch.last do
				batchKeys[entries[i].key] = true
			end
			if NamesOnlyBatch(batch.mark, ledger, items, batchKeys) then
				owned = true
				local settle = deps.settle or (Agio.AH and Agio.AH.Query and Agio.AH.Query.SettleBrowse)
				if settle then
					settle()
				end
			end
		end
		local named = KeySet(items)
		local minOf = {}
		for i = 1, #items do
			local copper = tonumber(items[i].minPrice)
			if copper and copper > 0 then
				minOf[items[i].key] = copper
			end
		end
		-- A late answer of an earlier batch (timed out) names none of this batch's keys: it is not this batch's answer. An empty
		-- answer names nothing, so it is only ever this batch's when it is attributed to it and complete.
		local mine = false
		for i = batch.first, batch.last do
			if named[entries[i].key] then
				mine = true
				break
			end
		end
		if #items == 0 then
			if not owned or complete ~= true then
				Agio.Log("debug", LOG, "refresh.empty", "Empty browse answer is not this batch's answer", {
					first = batch.first, owned = owned, complete = complete == true,
				})
				return false
			end
			mine = true
		end
		if not mine then
			Agio.Log("debug", LOG, "refresh.late", "Answer of another batch ignored", { items = #items })
			return false
		end
		local kept, absent = 0, {}
		for i = batch.first, batch.last do
			local entry = entries[i]
			local copper = minOf[entry.key]
			if copper then
				deps.apply(entry, copper)
			elseif owned and complete == true and not named[entry.key] then
				absent[#absent + 1] = entry.key
			else
				kept = kept + 1
			end
		end
		if #absent > 0 then
			Agio.SafeCall(LOG, "refresh.absent", deps.absent or RecordAbsent, absent)
			Agio.Log("debug", LOG, "refresh.absent_recorded", "Complete answer leaves items with no offers: recorded absent", {
				first = batch.first, last = batch.last, absent = #absent, empty = #items == 0,
			})
		end
		if kept > 0 then
			Agio.Log("debug", LOG, "refresh.kept", "Answer leaves prices unpriced: their last price is kept", {
				first = batch.first, last = batch.last, kept = kept,
			})
		end
		local count = batch.last - batch.first + 1
		done = done + count
		answered = answered + count
		first = batch.last + 1
		EndFlight()
		Agio.Log("info", LOG, "refresh.batch", "Refresh batch answered", {
			first = batch.first, last = batch.last, items = #items, durationSec = Elapsed(batch.sentAt),
		})
		Progress()
		Later(PriceRefresh.NEXT_STEP_SEC, Pump)
		return true
	end

	--- Asks the run to go on now (the client became ready). Does nothing when no run is on.
	function run.Pump()
		if running then
			Pump()
		end
	end

	---@return boolean
	function run.IsRunning()
		return running
	end

	---@return number done, number total
	function run.Progress()
		return done, total
	end

	---@cast run AHPriceRefreshRun
	registry[run] = owner
	return run
end

return PriceRefresh
