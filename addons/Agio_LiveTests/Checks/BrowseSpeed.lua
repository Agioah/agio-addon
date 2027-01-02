-- Browse speed comparison check for Agio_LiveTests (#231, #263).
-- Name "browse-speed", free of cost (normal browse searches only, no Full Scan turn) but long: it runs only by its own
-- name or code, never with `all` or a group.
-- Compares:
--   1. One empty browse query with all next pages.
--   2. One browse query per top-level item category with all next pages.
-- Uses Agio.AH.Query, Agio.AH.Api and Agio.AH.Gate exclusively. Alternates starting order each run.
-- Bounded to MAX_SEC_PER_WAY (300 s) per way. Ends cleanly on combat, AH close, player action, or stop.

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings
local Safety = LT.Safety

local MAX_SEC_PER_WAY = 300
local REQUEST_TIMEOUT_SEC = 15
local TICK_SEC = 0.5
local LIMIT_SEC = 2 * MAX_SEC_PER_WAY + 30

local function HasFn(tbl, key)
	return type(tbl) == "table" and type(tbl[key]) == "function"
end

local function CheckAvailable()
	local agio = _G.Agio
	local ah = agio and agio.AH
	local query = ah and ah.Query
	local api = ah and ah.Api
	local gate = ah and ah.Gate
	if not query or not HasFn(query, "Browse") or not HasFn(query, "GetCategories") then
		return false, Strings.T("na_version")
	end
	if not api or not HasFn(api, "GetBrowseResults") or not HasFn(api, "HasFullBrowseResults") or not HasFn(api, "RequestMoreBrowseResults") then
		return false, Strings.T("na_version")
	end
	if not gate or not HasFn(gate, "IsAHOpen") or not HasFn(gate, "CanSend") then
		return false, Strings.T("na_version")
	end
	return true, nil
end

local function DefaultNowSec()
	if type(_G.GetTime) == "function" then
		local ok, t = pcall(_G.GetTime)
		if ok and type(t) == "number" then
			return t
		end
	end
	if type(_G.time) == "function" then
		local ok, t = pcall(_G.time)
		if ok and type(t) == "number" then
			return t
		end
	end
	return 0
end

local function ItemKeyString(api, row)
	if type(row) ~= "table" then
		return nil
	end
	local key = row.itemKey or row
	if HasFn(api, "KeyString") then
		local ok, s = pcall(api.KeyString, key)
		if ok and type(s) == "string" and s ~= "" then
			return s
		end
	end
	local id = type(key) == "table" and (key.itemID or key.itemId) or nil
	if id ~= nil then
		return "i:" .. tostring(id)
	end
	return nil
end

local function NewWayStats(name, startSec)
	return {
		way = name,
		startSec = startSec,
		seconds = 0,
		requests = 0,
		lost = 0,
		refused = 0,
		late = 0,
		firstRows = nil,
		highestRows = 0,
		lastRows = 0,
		pageCount = 0,
		hasFull = false,
		completed = false,
		timedOut = false,
		aborted = nil,
		keys = {},
		uniqueKeys = 0,
		catCount = 0,
		catEmpty = 0,
	}
end

local function RecordPage(stats, api, rows)
	local count = type(rows) == "table" and #rows or 0
	stats.pageCount = stats.pageCount + 1
	if stats.firstRows == nil then
		stats.firstRows = count
	end
	if count > stats.highestRows then
		stats.highestRows = count
	end
	stats.lastRows = count
	if type(rows) == "table" then
		for i = 1, #rows do
			local k = ItemKeyString(api, rows[i])
			if k and not stats.keys[k] then
				stats.keys[k] = true
				stats.uniqueKeys = stats.uniqueKeys + 1
			end
		end
	end
end

local function CountDiffKeys(aKeys, bKeys)
	local onlyA, onlyB = 0, 0
	for k in pairs(aKeys) do
		if not bKeys[k] then
			onlyA = onlyA + 1
		end
	end
	for k in pairs(bKeys) do
		if not aKeys[k] then
			onlyB = onlyB + 1
		end
	end
	return onlyA, onlyB
end

--- Builds the alternating order for this run and persists which way ran first.
---@param store table|nil
---@return string firstWay, string secondWay
local function NextOrder(store)
	local lastFirst = store and store.GetPending and store.GetPending("browse-speed.lastFirst") or nil
	local firstWay = (lastFirst == "all") and "by_category" or "all"
	local secondWay = (firstWay == "all") and "by_category" or "all"
	if store and store.SetPending then
		store.SetPending("browse-speed.lastFirst", firstWay)
	end
	return firstWay, secondWay
end

--- Creates a reusable browse-speed state machine driven by events or offline simulation.
---@param opts table|nil
---@return table session
local function CreateSession(opts)
	opts = opts or {}
	local agio = opts.agio or _G.Agio
	local query = agio.AH.Query
	local api = agio.AH.Api
	local gate = agio.AH.Gate
	local now = opts.nowSec or DefaultNowSec
	local maxSec = opts.maxSecPerWay or MAX_SEC_PER_WAY
	local reqTimeout = opts.requestTimeoutSec or REQUEST_TIMEOUT_SEC
	local inCombat = opts.inCombat or Safety.InCombat
	local store = opts.store or LT.Store

	local firstWay, secondWay = NextOrder(store)
	local order = { firstWay, secondWay }
	local statsByWay = {}
	local wayIndex = 1
	local currentStats = nil
	local categories = nil
	local catIndex = 0
	local awaiting = false
	local awaitingKind = nil -- "browse" | "more"
	local reqGen = 0
	local reqSentAt = 0
	local prevRowCount = 0
	local stopped = false
	local stopReason = nil
	local finished = false

	local session = {}

	local function FinalizeWay(abortedReason)
		if not currentStats then
			return
		end
		currentStats.seconds = math.max(0, now() - currentStats.startSec)
		if abortedReason then
			currentStats.aborted = abortedReason
		end
		statsByWay[currentStats.way] = currentStats
		awaiting = false
		awaitingKind = nil
	end

	local function FinishAll()
		finished = true
		stopped = true
	end

	local function SendNext()
		if stopped or finished then
			return false
		end
		if inCombat() then
			stopReason = "combat"
			FinalizeWay("combat")
			FinishAll()
			return false
		end
		if not gate.IsAHOpen() then
			stopReason = "ah_closed"
			FinalizeWay("ah_closed")
			FinishAll()
			return false
		end
		if HasFn(gate, "IsBusy") and gate.IsBusy() then
			stopReason = "player_action"
			FinalizeWay("player_action")
			FinishAll()
			return false
		end
		if currentStats and (now() - currentStats.startSec) >= maxSec then
			currentStats.timedOut = true
			FinalizeWay("timeout")
			wayIndex = wayIndex + 1
			if wayIndex > #order then
				FinishAll()
				return false
			end
			currentStats = NewWayStats(order[wayIndex], now())
			catIndex = 0
		end

		if not currentStats then
			currentStats = NewWayStats(order[wayIndex], now())
			catIndex = 0
		end

		local gateOk = gate.CanSend("browse")
		if not gateOk then
			currentStats.refused = currentStats.refused + 1
			return false
		end

		-- If we are requesting another page of the current search:
		if awaitingKind == "next_page" then
			local ok = api.RequestMoreBrowseResults()
			if not ok then
				currentStats.refused = currentStats.refused + 1
				return false
			end
			reqGen = reqGen + 1
			reqSentAt = now()
			awaiting = true
			awaitingKind = "more"
			currentStats.requests = currentStats.requests + 1
			return true
		end

		-- Start a new browse query.
		if currentStats.way == "all" then
			prevRowCount = 0
			local ok = query.Browse("", nil, nil, "live_tests")
			if not ok then
				currentStats.refused = currentStats.refused + 1
				return false
			end
			reqGen = reqGen + 1
			reqSentAt = now()
			awaiting = true
			awaitingKind = "browse"
			currentStats.requests = currentStats.requests + 1
			return true
		end

		-- by_category
		if not categories then
			local rawCats = query.GetCategories()
			categories = type(rawCats) == "table" and rawCats or {}
			currentStats.catCount = #categories
		end
		catIndex = catIndex + 1
		if catIndex > #categories then
			currentStats.completed = true
			FinalizeWay(nil)
			wayIndex = wayIndex + 1
			if wayIndex > #order then
				FinishAll()
				return false
			end
			currentStats = NewWayStats(order[wayIndex], now())
			catIndex = 0
			return SendNext()
		end
		local cat = categories[catIndex]
		prevRowCount = 0
		local ok = query.Browse("", cat.filters, cat.implicitFilter, "live_tests")
		if not ok then
			currentStats.refused = currentStats.refused + 1
			catIndex = catIndex - 1
			return false
		end
		reqGen = reqGen + 1
		reqSentAt = now()
		awaiting = true
		awaitingKind = "browse"
		currentStats.requests = currentStats.requests + 1
		return true
	end

	--- Advances state when the client delivers browse results.
	---@param answerGen number|nil  optional generation id; mismatched values count as late answers
	---@param isUpdated boolean|nil true for UPDATED, false for ADDED
	function session.OnResults(answerGen, isUpdated)
		if stopped or finished or not currentStats then
			return
		end
		if answerGen ~= nil and answerGen ~= reqGen then
			currentStats.late = currentStats.late + 1
			return
		end
		if not awaiting then
			currentStats.late = currentStats.late + 1
			return
		end
		awaiting = false
		local rows = api.GetBrowseResults()
		local totalRows = type(rows) == "table" and #rows or 0
		local pageRows = {}
		if isUpdated == false and totalRows >= prevRowCount then
			for i = prevRowCount + 1, totalRows do
				pageRows[#pageRows + 1] = rows[i]
			end
		elseif type(rows) == "table" then
			pageRows = rows
		end
		prevRowCount = totalRows
		RecordPage(currentStats, api, pageRows)
		local hasFull = api.HasFullBrowseResults() == true
		currentStats.hasFull = hasFull

		if currentStats.way == "by_category" and awaitingKind == "browse" and #pageRows == 0 then
			currentStats.catEmpty = currentStats.catEmpty + 1
			awaitingKind = nil
			SendNext()
			return
		end

		if hasFull or #pageRows == 0 then
			if currentStats.way == "all" then
				currentStats.completed = true
				FinalizeWay(nil)
				wayIndex = wayIndex + 1
				if wayIndex > #order then
					FinishAll()
					return
				end
				currentStats = NewWayStats(order[wayIndex], now())
				catIndex = 0
			end
			awaitingKind = nil
			SendNext()
			return
		end

		awaitingKind = "next_page"
		SendNext()
	end

	--- Periodic tick: handles request timeouts (lost answers) and way time limits.
	function session.OnTick()
		if stopped or finished or not currentStats then
			return
		end
		if inCombat() then
			stopReason = "combat"
			FinalizeWay("combat")
			FinishAll()
			return
		end
		if not gate.IsAHOpen() then
			stopReason = "ah_closed"
			FinalizeWay("ah_closed")
			FinishAll()
			return
		end
		if (now() - currentStats.startSec) >= maxSec then
			currentStats.timedOut = true
			FinalizeWay("timeout")
			wayIndex = wayIndex + 1
			if wayIndex > #order then
				FinishAll()
				return
			end
			currentStats = NewWayStats(order[wayIndex], now())
			catIndex = 0
			SendNext()
			return
		end
		if awaiting and (now() - reqSentAt) >= reqTimeout then
			currentStats.lost = currentStats.lost + 1
			awaiting = false
			awaitingKind = nil
			SendNext()
			return
		end
		if not awaiting then
			SendNext()
		end
	end

	function session.Abort(reason)
		if finished then
			return
		end
		stopReason = tostring(reason or "stop")
		FinalizeWay(stopReason)
		FinishAll()
	end

	function session.Start()
		return SendNext()
	end

	function session.IsFinished()
		return finished
	end

	function session.CurrentGen()
		return reqGen
	end

	function session.BuildResult()
		local allS = statsByWay["all"] or NewWayStats("all", 0)
		local catS = statsByWay["by_category"] or NewWayStats("by_category", 0)
		local onlyAll, onlyCat = CountDiffKeys(allS.keys, catS.keys)
		local bothDone = allS.completed and catS.completed
		local oneDone = allS.completed or catS.completed

		local status = "fail"
		local reason = ""
		-- Nothing came back and nobody stopped the run: the searches do not work.
		local silent = (stopReason == nil or stopReason == "limit") and allS.uniqueKeys + catS.uniqueKeys == 0
		if silent or (bothDone and (allS.uniqueKeys == 0 or catS.uniqueKeys == 0)) then
			status = "fail"
			reason = Strings.T("r_browse_empty")
		elseif bothDone and allS.lost + catS.lost > 0 then
			status = "skipped"
			reason = Strings.T("r_browse_lost", allS.lost + catS.lost)
		elseif bothDone then
			status = "pass"
			reason = string.format("all %.1fs/%dreq/%dkeys vs cat %.1fs/%dreq/%dkeys (first: %s)",
				allS.seconds, allS.requests, allS.uniqueKeys,
				catS.seconds, catS.requests, catS.uniqueKeys,
				firstWay)
		elseif oneDone then
			status = "skipped"
			reason = string.format("partial (%s): all=%s cat=%s (first: %s)",
				tostring(stopReason or "limit"),
				tostring(allS.completed), tostring(catS.completed),
				firstWay)
		else
			status = "fail"
			reason = string.format("neither way finished (%s)", tostring(stopReason or "failed"))
		end

		local numbers = {
			firstWay = firstWay,
			abortedReason = stopReason or "",
			allSeconds = math.floor(allS.seconds * 10 + 0.5) / 10,
			allRequests = allS.requests,
			allFirstRows = allS.firstRows or 0,
			allHighestRows = allS.highestRows,
			allLastRows = allS.lastRows,
			allUniqueKeys = allS.uniqueKeys,
			allHasFull = allS.hasFull,
			allLost = allS.lost,
			allRefused = allS.refused,
			allLate = allS.late,
			allCompleted = allS.completed,
			allTimedOut = allS.timedOut,
			catSeconds = math.floor(catS.seconds * 10 + 0.5) / 10,
			catRequests = catS.requests,
			catFirstRows = catS.firstRows or 0,
			catHighestRows = catS.highestRows,
			catLastRows = catS.lastRows,
			catUniqueKeys = catS.uniqueKeys,
			catHasFull = catS.hasFull,
			catLost = catS.lost,
			catRefused = catS.refused,
			catLate = catS.late,
			catCompleted = catS.completed,
			catTimedOut = catS.timedOut,
			catCount = catS.catCount,
			catEmpty = catS.catEmpty,
			onlyAll = onlyAll,
			onlyByCategory = onlyCat,
		}
		return { status = status, reason = reason, numbers = numbers }
	end

	return session
end

LT.BrowseSpeed = {
	CreateSession = CreateSession,
	MAX_SEC_PER_WAY = MAX_SEC_PER_WAY,
	REQUEST_TIMEOUT_SEC = REQUEST_TIMEOUT_SEC,
}

local function RunBrowseSpeed(ctx)
	local avail, reason = CheckAvailable()
	if not avail then
		return { status = "na", reason = reason, numbers = {} }
	end
	local gate = _G.Agio.AH.Gate
	if not gate.IsAHOpen() then
		return { status = "skipped", reason = Strings.T("open_ah_again", "browse-speed"), numbers = {} }
	end
	local session = CreateSession(ctx)
	session.Start()
	-- The offline tests of the state machine drive the session themselves.
	if ctx and type(ctx.driveSession) == "function" then
		ctx.driveSession(session)
		if not session.IsFinished() then
			session.Abort("stop")
		end
	end
	if session.IsFinished() then
		return session.BuildResult()
	end

	local function Done()
		if session.IsFinished() then
			return session.BuildResult()
		end
		return nil
	end
	local lastTick = 0
	return {
		status = "open",
		reason = Strings.T("wait_browse"),
		numbers = {},
		wait = {
			limitSec = LIMIT_SEC,
			events = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_CLOSED" },
			onEvent = function(event)
				if event == "AUCTION_HOUSE_CLOSED" then
					session.Abort("ah_closed")
				elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
					session.OnResults(nil, true)
				elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
					session.OnResults(nil, false)
				end
				return Done()
			end,
			onTick = function(elapsed)
				if elapsed - lastTick >= TICK_SEC then
					lastTick = elapsed
					session.OnTick()
				end
				return Done()
			end,
			onTimeout = function()
				session.Abort("limit")
				return session.BuildResult()
			end,
			cancel = function()
				session.Abort("stop")
			end,
		},
	}
end

LT.Registry.RegisterCheck({
	name = "browse-speed",
	revision = 1,
	digest = "browse-speed-v1:empty-vs-categories-alternate-5min-cap",
	group = "browse",
	byNameOnly = true,
	descKey = "desc_browse_speed",
	needsScanTurn = false,
	usesDBCopy = false,
	needsAHOpen = true,
	run = RunBrowseSpeed,
})
