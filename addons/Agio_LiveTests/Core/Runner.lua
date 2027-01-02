-- Runner and command handler for Agio_LiveTests.
-- Small at login: registers no events until a run starts.
-- A check that cannot answer at once returns `status = "open"` with a `wait` (LTLiveWait): the runner keeps the rest of
-- the run, listens, limits the time and shows the line when it ends.
-- Handles combat stop, PLAYER_LOGOUT restore, AgioDB fingerprint verification, and scan confirmation.

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings
local Safety = LT.Safety
local Store = LT.Store
local Registry = LT.Registry

local Runner = {}
LT.Runner = Runner

---@class LTLiveWait
---@field limitSec number
---@field events string[]|nil client events delivered to onEvent
---@field onEvent (fun(event: string, ...): table|nil)|nil also receives Agio's FULL_SCAN_FINISHED
---@field onTick (fun(elapsed: number): table|nil)|nil every frame
---@field onTimeout fun(): table
---@field cancel (fun())|nil the run stopped

---@class LTOpenCheck
---@field chk table
---@field wait LTLiveWait
---@field elapsed number

---@class LTRun
---@field queue table[]
---@field index integer
---@field fpOk boolean
---@field lastFp string|nil
---@field results table[]
---@field ctx table
---@field savedOriginalDB table|nil
---@field open LTOpenCheck|nil

---@type LTRun|nil
local activeRun = nil
local session = nil -- { date, agioVersion, clientBuild, results, seenCodes, recording, prevRecording }
local eventFrame = nil
local waitFrame = nil
local listeningScan = false
local pendingConfirm = nil -- { key = string, expiresAt = number }
local CONFIRM_WINDOW_SEC = 30

local function NowSec()
	if type(_G.time) == "function" then
		local ok, t = pcall(_G.time)
		if ok and type(t) == "number" then
			return t
		end
	end
	return 0
end

--- Colours text using Agio.Theme palette if available, otherwise clean hex defaults.
---@param kind "ok"|"fail"|"na"|"warn"|"dim"|"title"
---@param text string
---@return string
local function Colour(kind, text)
	local fallbacks = {
		ok = "4CAF50",
		fail = "E53935",
		na = "9E9E9E",
		warn = "FFB300",
		dim = "9E9E9E",
		title = "DCA77F",
	}
	local hex = fallbacks[kind] or "FFFFFF"
	local agio = _G.Agio
	if agio and agio.Theme and type(agio.Theme.Color) == "function" then
		local roleMap = {
			ok = "success",
			fail = "danger",
			na = "muted",
			warn = "warning",
			dim = "muted",
			title = "accent",
		}
		local ok, r, g, b = pcall(agio.Theme.Color, roleMap[kind] or "text")
		if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then
			hex = string.format("%02x%02x%02x",
				math.floor(math.max(0, math.min(1, r)) * 255 + 0.5),
				math.floor(math.max(0, math.min(1, g)) * 255 + 0.5),
				math.floor(math.max(0, math.min(1, b)) * 255 + 0.5))
		end
	end
	return "|cff" .. hex .. tostring(text) .. "|r"
end

-- A line that arrives after the command answered: a toast (the chat is only for the output of the typed command).
local LATE_LINE_SEC = 12

local function EmitLine(text)
	local agio = _G.Agio
	if agio and agio.Kit and type(agio.Kit.Notify) == "function" then
		local ok, err = pcall(agio.Kit.Notify, text, "info", LATE_LINE_SEC)
		if not ok and agio.Log then
			agio.Log("warn", "live_tests", "notify.failed", tostring(err))
		end
	end
end

local function EnsureEventFrame()
	if eventFrame or type(_G.CreateFrame) ~= "function" then
		return eventFrame
	end
	local f = _G.CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_DISABLED" then
			if activeRun then
				Runner.Stop("combat")
				EmitLine(Colour("warn", Strings.T("combat_stopped")))
			end
		elseif event == "PLAYER_LOGOUT" then
			if activeRun then
				Runner.Stop("logout")
			end
		end
	end)
	eventFrame = f
	return f
end

local function AttachRunEvents()
	local f = EnsureEventFrame()
	if not f or type(f.RegisterEvent) ~= "function" then
		return
	end
	f:RegisterEvent("PLAYER_REGEN_DISABLED")
	f:RegisterEvent("PLAYER_LOGOUT")
end

local function DetachRunEvents()
	if not eventFrame or type(eventFrame.UnregisterAllEvents) ~= "function" then
		return
	end
	eventFrame:UnregisterAllEvents()
end

---@param res table
---@return string
function Runner.FormatLine(res)
	local status = tostring(res.status or "fail")
	local kind = "fail"
	if status == "pass" then
		kind = "ok"
	elseif status == "na" then
		kind = "na"
	elseif status == "skipped" or status == "stopped" then
		kind = "warn"
	end
	local tag = Strings.T("status_" .. status)
	return string.format("%s [%s] %s: %s",
		Colour(kind, tag),
		tostring(res.code or "------"),
		tostring(res.name or "?"),
		tostring(res.reason or ""))
end

local function Decorate(chk, res)
	res.name = chk.name
	res.code = chk.code
	res.revision = chk.revision
	res.numbers = res.numbers or {}
	return res
end

local function LogResult(res)
	local agio = _G.Agio
	if agio and agio.Log then
		local level = res.status == "fail" and "warn" or "info"
		agio.Log(level, "live_tests", "check.done", "Live check finished", { check = res.name, code = res.code, status = res.status })
	end
end

local function Failed(chk, reason)
	return Decorate(chk, { status = "fail", reason = reason })
end

--- Executes a single check safely (with deep-copied Agio.db when `usesDBCopy` is true).
---@param chk table
---@param ctx table|nil
---@param beforeFp string|nil the fingerprint left by the previous check
---@return table result, string|nil afterFp
function Runner.RunOne(chk, ctx, beforeFp)
	if Safety.InCombat() then
		return Decorate(chk, { status = "stopped", reason = Strings.T("combat_refused") }), beforeFp
	end
	local out, ok, res, fpOk, afterFp
	if chk.usesDBCopy then
		local asked, left
		ok, res, fpOk, beforeFp, afterFp, asked, left = Safety.WithCopiedDB(function()
			return chk.run(ctx or {})
		end, beforeFp)
		if asked then
			out = Failed(chk, Strings.T(left and "question_stuck" or "question_left"))
		elseif ok and type(res) == "table" and res.status == "open" then
			out = Failed(chk, "A check over the copy cannot wait")
		end
	else
		beforeFp = beforeFp or Safety.Fingerprint(_G.AgioDB)
		ok, res = xpcall(function()
			return chk.run(ctx or {})
		end, Safety.Traceback)
		afterFp = Safety.Fingerprint(_G.AgioDB)
		fpOk = (beforeFp == afterFp)
	end
	if not out then
		if not ok then
			local shortErr = Safety.ShortError(res)
			local agio = _G.Agio
			if agio and agio.Log then
				agio.Log("error", "live_tests", "check.error", "A live check raised an error", { check = chk.name, error = shortErr })
			end
			out = Failed(chk, "Error: " .. shortErr)
		else
			out = type(res) == "table" and Decorate(chk, res) or Failed(chk, "Invalid check return")
		end
	end
	if not fpOk then
		out.status = "fail"
		out.reason = Strings.T("fingerprint_fail")
		out.numbers.fingerprintOk = false
	end
	if out.status ~= "open" then
		LogResult(out)
	end
	return out, afterFp
end

local function StopListening()
	if waitFrame then
		waitFrame:SetScript("OnEvent", nil)
		waitFrame:SetScript("OnUpdate", nil)
		if waitFrame.UnregisterAllEvents then
			waitFrame:UnregisterAllEvents()
		end
	end
end

function Runner.FinishActive()
	if not activeRun then
		return nil
	end
	local run = activeRun
	activeRun = nil
	StopListening()
	DetachRunEvents()
	local saved = Store.SaveRun({
		fingerprintOk = run.fpOk,
		results = run.results,
	})
	return saved
end

--- Stops any active run and restores Agio.db if it was swapped.
---@param reason string|nil
---@return boolean
function Runner.Stop(reason)
	if not activeRun then
		return false
	end
	local open = activeRun.open
	activeRun.open = nil
	StopListening()
	if open and open.wait.cancel then
		local ok, err = xpcall(open.wait.cancel, Safety.Traceback)
		if not ok and _G.Agio and _G.Agio.Log then
			_G.Agio.Log("error", "live_tests", "wait.cancel.failed", "A waiting check could not be cancelled", { error = tostring(err) })
		end
	end
	if activeRun.savedOriginalDB and _G.Agio then
		_G.Agio.db = activeRun.savedOriginalDB
		activeRun.savedOriginalDB = nil
	end
	local stopReason = tostring(reason or "stop")
	if open and open.chk and open.chk.isFlow then
		local notRun = {
			name = open.chk.name,
			code = open.chk.code,
			revision = open.chk.revision or 1,
			status = "stopped",
			reason = "not run (" .. stopReason .. ")",
			numbers = {},
		}
		activeRun.results[#activeRun.results + 1] = notRun
		if session then
			session.results[#session.results + 1] = notRun
			session.seenCodes[notRun.code] = true
		end
		for i = activeRun.index + 1, #activeRun.queue do
			local c = activeRun.queue[i]
			if c and c.isFlow then
				local entry = {
					name = c.name,
					code = c.code,
					revision = c.revision or 1,
					status = "stopped",
					reason = "not run (" .. stopReason .. ")",
					numbers = {},
				}
				activeRun.results[#activeRun.results + 1] = entry
				if session then
					session.results[#session.results + 1] = entry
					session.seenCodes[entry.code] = true
				end
			end
		end
	else
		activeRun.results[#activeRun.results + 1] = {
			name = "run",
			code = "000000",
			revision = 1,
			status = "stopped",
			reason = stopReason,
			numbers = {},
		}
	end
	Runner.FinishActive()
	return true
end

local function TotalLines(saved)
	local lines = {}
	local t = saved.totals
	local fpLabel = saved.fingerprintOk and Colour("ok", "OK") or Colour("fail", "CHANGED")
	lines[#lines + 1] = Strings.T("total_line", t.pass, t.fail, t.na, t.skipped, fpLabel)
	if not saved.fingerprintOk then
		lines[#lines + 1] = Colour("fail", Strings.T("fingerprint_fail"))
	end
	return lines
end

local function Record(res, out)
	local run = activeRun
	if not run then
		return
	end
	run.results[#run.results + 1] = res
	if session then
		session.results[#session.results + 1] = res
		if res.code and res.code ~= "000000" then
			session.seenCodes[res.code] = true
		end
	end
	if res.numbers.fingerprintOk == false then
		run.fpOk = false
	end
	out(Runner.FormatLine(res))
end

local Listen

-- Runs the queued checks until one stays open or the queue ends. `out` receives each line.
local function Advance(out)
	while activeRun and activeRun.index < #activeRun.queue do
		if Safety.InCombat() then
			Runner.Stop("combat")
			out(Colour("warn", Strings.T("combat_stopped")))
			return nil
		end
		activeRun.index = activeRun.index + 1
		local chk = activeRun.queue[activeRun.index]
		local res, afterFp = Runner.RunOne(chk, activeRun.ctx, activeRun.lastFp)
		activeRun.lastFp = afterFp
		if res.status == "open" then
			out(Colour("warn", res.reason))
			Listen(chk, res.wait)
			return nil
		end
		Record(res, out)
	end
	local saved = Runner.FinishActive()
	if saved then
		local lines = TotalLines(saved)
		for i = 1, #lines do
			out(lines[i])
		end
	end
	return saved
end

-- The wait of an open check ended: take the fingerprint again (the game wrote its data meanwhile), show the line and go on.
local function Settle(res)
	local open = activeRun and activeRun.open
	if not open then
		return
	end
	activeRun.open = nil
	StopListening()
	activeRun.lastFp = Safety.Fingerprint(_G.AgioDB)
	Decorate(open.chk, res)
	LogResult(res)
	Record(res, EmitLine)
	Advance(EmitLine)
end

-- Calls one handler of the open check; an error ends the check as failed.
local function Deliver(open, fn, ...)
	if not fn or not activeRun or activeRun.open ~= open then
		return
	end
	-- Lua 5.1's xpcall passes no arguments on.
	local first, second = ...
	local ok, res = xpcall(function()
		return fn(first, second)
	end, Safety.Traceback)
	if not ok then
		local shortErr = Safety.ShortError(res)
		if _G.Agio and _G.Agio.Log then
			_G.Agio.Log("error", "live_tests", "wait.error", "A waiting check raised an error", { check = open.chk.name, error = shortErr })
		end
		if open.wait.cancel then
			open.wait.cancel()
		end
		res = { status = "fail", reason = "Error: " .. shortErr }
	end
	if res and activeRun and activeRun.open == open then
		Settle(res)
	end
end

function Listen(chk, wait)
	local open = { chk = chk, wait = wait, elapsed = 0 }
	activeRun.open = open
	local agio = _G.Agio
	if not listeningScan and agio and agio.Events and type(agio.Events.On) == "function" then
		listeningScan = true
		agio.Events.On("FULL_SCAN_FINISHED", function(payload)
			local current = activeRun and activeRun.open
			if current then
				Deliver(current, current.wait.onEvent, "FULL_SCAN_FINISHED", payload)
			end
		end)
	end
	waitFrame = waitFrame or (type(_G.CreateFrame) == "function" and _G.CreateFrame("Frame") or nil)
	if not waitFrame then
		return
	end
	waitFrame:SetScript("OnEvent", function(_, event, ...)
		Deliver(open, wait.onEvent, event, ...)
	end)
	waitFrame:SetScript("OnUpdate", function(_, elapsed)
		open.elapsed = open.elapsed + (tonumber(elapsed) or 0)
		if open.elapsed >= wait.limitSec then
			Deliver(open, wait.onTimeout)
		else
			Deliver(open, wait.onTick, open.elapsed)
		end
	end)
	for _, event in ipairs(wait.events or {}) do
		waitFrame:RegisterEvent(event)
	end
end

--- Runs a list of checks in order. The returned text holds the lines known now; a waiting check shows the rest later.
---@param checks table[]
---@param ctx table|nil
---@return string outputText, table|nil savedRun
function Runner.RunChecks(checks, ctx)
	if activeRun then
		return Colour("warn", Strings.T("qa_wait_active")), nil
	end
	if Safety.InCombat() then
		return Colour("warn", Strings.T("combat_refused")), nil
	end
	AttachRunEvents()
	-- A first read of the lists may bring them up to date: done before the first fingerprint, not between checks.
	local agio = _G.Agio
	local model = agio and agio.MODULES and agio.MODULES.BuyLists
	if model and type(model.GetLists) == "function" and type(agio.SafeCall) == "function" then
		agio.SafeCall("live_tests", "lists.settle", model.GetLists)
	end
	activeRun = {
		queue = checks,
		index = 0,
		fpOk = true,
		lastFp = Safety.Fingerprint(_G.AgioDB),
		results = {},
		ctx = ctx or {},
		savedOriginalDB = agio and agio.db or nil,
		open = nil,
	}

	local lines = {}
	local saved = Advance(function(line)
		lines[#lines + 1] = line
	end)
	return table.concat(lines, "\n"), saved
end

local function IsSessionOpen()
	if activeRun ~= nil then
		return true
	end
	local rec = LT.Recorder
	if rec and type(rec.IsRecording) == "function" and rec.IsRecording() then
		return true
	end
	if rec and type(rec.HasAutoEnded) == "function" and rec.HasAutoEnded() then
		return true
	end
	return session ~= nil
end

--- Builds the single copyable text for the report window in the required order:
--- 1. Addon version (and build/date)
--- 2. Results of checks in this session (with codes)
--- 3. Other checks with code, name, cost and "/ag qa <code>"
--- 4. Recording of this session (plus mention of previous saved recording after reload/logout)
---@param s table
---@return string
function Runner.FormatSessionReport(s)
	local out = {
		"Agio Live Tests",
		"agioVersion: " .. tostring(s.agioVersion or Store.AgioVersion()),
		"clientBuild: " .. tostring(s.clientBuild or Store.ClientBuild()),
		"date: " .. tostring(s.date or Store.NowDate()),
		"",
		"== Session results ==",
	}
	local results = s.results or {}
	if #results == 0 then
		out[#out + 1] = "(none)"
	else
		for i = 1, #results do
			local r = results[i]
			local numParts = {}
			if type(r.numbers) == "table" then
				local keys = {}
				for k in pairs(r.numbers) do
					keys[#keys + 1] = k
				end
				table.sort(keys)
				for j = 1, #keys do
					local k = keys[j]
					numParts[#numParts + 1] = tostring(k) .. "=" .. tostring(r.numbers[k])
				end
			end
			local suffix = #numParts > 0 and (" {" .. table.concat(numParts, ", ") .. "}") or ""
			out[#out + 1] = string.format("[%s] %s (%s): %s%s",
				tostring(r.status):upper(),
				tostring(r.name),
				tostring(r.code),
				tostring(r.reason),
				suffix)
		end
	end

	out[#out + 1] = ""
	out[#out + 1] = "== Other checks =="
	local checks = Registry.Checks()
	local seen = s.seenCodes or {}
	for i = 1, #checks do
		local c = checks[i]
		if not seen[c.code] then
			local cost = c.needsScanTurn and Strings.T("cost_scan") or Strings.T("cost_free")
			out[#out + 1] = string.format("%s %s (%s) - /ag qa %s", c.code, c.name, cost, c.code)
		end
	end

	out[#out + 1] = ""
	out[#out + 1] = "== Recording =="
	if s.recording and LT.Recorder and type(LT.Recorder.FormatRecording) == "function" then
		LT.Recorder.FormatRecording(s.recording, out)
	else
		out[#out + 1] = Strings.T("rec_none")
	end
	if s.prevRecording then
		out[#out + 1] = ""
		out[#out + 1] = string.format("previous saved recording: date=%s reason=%s lines=%d",
			tostring(s.prevRecording.date), tostring(s.prevRecording.reason), #(s.prevRecording.lines or {}))
	end
	return table.concat(out, "\n")
end

local function StartSession()
	if Safety.InCombat() then
		return Colour("warn", Strings.T("combat_refused"))
	end
	session = {
		date = Store.NowDate(),
		agioVersion = Store.AgioVersion(),
		clientBuild = Store.ClientBuild(),
		results = {},
		seenCodes = {},
		recording = nil,
		prevRecording = Store.GetLatestRecording(),
	}
	local queue = {}
	local short = Registry.ShortChecks()
	for i = 1, #short do
		queue[#queue + 1] = short[i]
	end
	local ahGate = _G.Agio and _G.Agio.AH and _G.Agio.AH.Gate or nil
	local ahOpen = ahGate and type(ahGate.IsAHOpen) == "function" and ahGate.IsAHOpen() == true or false
	if ahOpen then
		local flows = Registry.FlowChecks()
		for i = 1, #flows do
			queue[#queue + 1] = flows[i]
		end
	end
	local lines = {}
	local recLine = nil
	-- Start the recorder BEFORE the first flow request (F5).
	local rec = LT.Recorder
	if rec and type(rec.Start) == "function" then
		local ok, started = xpcall(function()
			local s, msg = rec.Start({ emitToast = false })
			return { ok = s, msg = msg }
		end, Safety.Traceback)
		if not ok then
			local shortErr = Safety.ShortError(started)
			if _G.Agio and _G.Agio.Log then
				_G.Agio.Log("error", "live_tests", "recorder.start.error", "Recorder failed to start", { error = shortErr })
			end
			recLine = Colour("warn", Strings.T("qa_record_failed", shortErr))
		elseif type(started) == "table" and started.ok then
			recLine = Colour("title", tostring(started.msg))
		else
			recLine = Colour("warn", Strings.T("qa_record_failed", tostring(type(started) == "table" and started.msg or started)))
		end
	else
		recLine = Colour("warn", Strings.T("na_version"))
	end
	local checkOut = Runner.RunChecks(queue)
	if checkOut and checkOut ~= "" then
		lines[#lines + 1] = checkOut
	end
	if not ahOpen then
		lines[#lines + 1] = Colour("dim", Strings.T("qa_open_ah_flows"))
	end
	lines[#lines + 1] = recLine
	lines[#lines + 1] = Colour("dim", Strings.T("qa_finish_hint"))
	return table.concat(lines, "\n")
end

local function FinishSession()
	if activeRun then
		Runner.Stop("stop")
	end
	local s = session or {
		date = Store.NowDate(),
		agioVersion = Store.AgioVersion(),
		clientBuild = Store.ClientBuild(),
		results = {},
		seenCodes = {},
		recording = nil,
		prevRecording = nil,
	}
	session = nil
	local rec = LT.Recorder
	if rec then
		if type(rec.IsRecording) == "function" and rec.IsRecording() then
			local _, _, _, saved = rec.Stop("manual", false)
			s.recording = saved
		elseif type(rec.HasAutoEnded) == "function" and rec.HasAutoEnded() then
			s.recording = rec.TakeAutoEnded()
		end
	end
	local text = Runner.FormatSessionReport(s)
	if LT.ReportWindow and type(LT.ReportWindow.Show) == "function" then
		LT.ReportWindow.Show(text)
	end
	return Colour("title", Strings.T("qa_session_done"))
end

--- Main `/ag qa [<code>]` command handler (two forms only).
---@param rawArg string|nil
---@return string
function Runner.HandleCommand(rawArg)
	local arg = tostring(rawArg or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if arg == "" then
		if IsSessionOpen() then
			return FinishSession()
		end
		return StartSession()
	end

	local lower = arg:lower()
	-- One or more tokens separated by spaces (codes still primary; names/groups accepted without advertising them).
	local resolved = {}
	local needsConfirm = false
	for token in lower:gmatch("%S+") do
		local list, errKind, hint = Registry.Resolve(token)
		if not list then
			if errKind == "mismatch" and hint then
				return Colour("fail", Strings.T("mismatch_target", token, hint.code))
			elseif errKind == "old_code" and hint then
				return Colour("warn", Strings.T("old_code_hint", hint.code))
			end
			return Colour("fail", Strings.T("qa_unknown", token))
		end
		for i = 1, #list do
			resolved[#resolved + 1] = list[i]
			if list[i].needsScanTurn then
				needsConfirm = true
			end
		end
	end

	if #resolved == 0 then
		return Colour("fail", Strings.T("qa_unknown", arg))
	end

	if needsConfirm then
		local now = NowSec()
		local confirmKey = lower
		if not pendingConfirm or pendingConfirm.key ~= confirmKey or now > pendingConfirm.expiresAt then
			pendingConfirm = { key = confirmKey, expiresAt = now + CONFIRM_WINDOW_SEC }
			return Colour("warn", Strings.T("confirm_scan", confirmKey))
		end
		pendingConfirm = nil
	end

	return Runner.RunChecks(resolved)
end

--- Resets pending confirmation state (used by offline tests).
function Runner.ResetPendingConfirm()
	pendingConfirm = nil
end

--- Resets active session state (used by offline tests).
function Runner.ResetForTests()
	session = nil
	pendingConfirm = nil
	if activeRun then
		Runner.Stop("reset")
	end
end

--- True when an active run is currently attached to events.
---@return boolean
function Runner.IsRunning()
	return activeRun ~= nil
end
