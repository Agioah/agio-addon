-- Runner and command handler for Agio_LiveTests.
-- Small at login: registers no events until a run starts.
-- Handles combat stop, PLAYER_LOGOUT restore, AgioDB fingerprint verification, and scan confirmation.

local _, LT = ...
LT = LT or {}

local Strings = LT.Strings
local Safety = LT.Safety
local Store = LT.Store
local Registry = LT.Registry

local Runner = {}
LT.Runner = Runner

local activeRun = nil
local eventFrame = nil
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

local function EmitChat(text)
	local agio = _G.Agio
	if agio and agio.Kit and type(agio.Kit.Notify) == "function" then
		local ok, err = pcall(agio.Kit.Notify, text, "info")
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
				EmitChat(Colour("warn", Strings.T("combat_stopped")))
			end
		elseif event == "PLAYER_LOGOUT" then
			if activeRun then
				Runner.Stop("logout")
			end
		elseif event == "AUCTION_HOUSE_SHOW" then
			local run = activeRun
			if run and type(run.waitingForAH) == "table" then
				local pendingCheck = run.waitingForAH ---@type table
				run.waitingForAH = nil
				if pendingCheck then
					local res = Runner.RunOne(pendingCheck, run.ctx)
					run.results[#run.results + 1] = res
					EmitChat(Runner.FormatLine(res))
					Runner.FinishActive()
				end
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
	f:RegisterEvent("AUCTION_HOUSE_SHOW")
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

--- Executes a single check safely (with deep-copied Agio.db when `usesDBCopy` is true).
---@param chk table
---@param ctx table|nil
---@return table
function Runner.RunOne(chk, ctx)
	if Safety.InCombat() then
		return {
			name = chk.name,
			code = chk.code,
			revision = chk.revision,
			status = "stopped",
			reason = Strings.T("combat_refused"),
			numbers = {},
		}
	end
	if chk.usesDBCopy then
		local ok, res, fpOk, beforeFp, afterFp = Safety.WithCopiedDB(function()
			return chk.run(ctx or {})
		end)
		if not ok then
			return {
				name = chk.name,
				code = chk.code,
				revision = chk.revision,
				status = "fail",
				reason = "Error: " .. tostring(res),
				numbers = { fingerprintOk = fpOk, beforeFp = beforeFp, afterFp = afterFp },
			}
		end
		local out = type(res) == "table" and res or { status = "fail", reason = "Invalid check return" }
		out.name = chk.name
		out.code = chk.code
		out.revision = chk.revision
		out.numbers = out.numbers or {}
		if not fpOk then
			out.status = "fail"
			out.reason = Strings.T("fingerprint_fail")
			out.numbers.fingerprintOk = false
		end
		return out
	end

	local beforeFp = Safety.Fingerprint(_G.AgioDB)
	local ok, res = xpcall(function()
		return chk.run(ctx or {})
	end, function(err)
		local dbg = _G.debug
		if dbg and type(dbg.traceback) == "function" then
			return dbg.traceback(tostring(err), 2)
		end
		return tostring(err)
	end)
	local afterFp = Safety.Fingerprint(_G.AgioDB)
	local fpOk = (beforeFp == afterFp)
	if not ok then
		return {
			name = chk.name,
			code = chk.code,
			revision = chk.revision,
			status = "fail",
			reason = "Error: " .. tostring(res),
			numbers = { fingerprintOk = fpOk },
		}
	end
	local out = type(res) == "table" and res or { status = "fail", reason = "Invalid check return" }
	out.name = chk.name
	out.code = chk.code
	out.revision = chk.revision
	out.numbers = out.numbers or {}
	if not fpOk then
		out.status = "fail"
		out.reason = Strings.T("fingerprint_fail")
		out.numbers.fingerprintOk = false
	end
	return out
end

function Runner.FinishActive()
	if not activeRun then
		return nil
	end
	local run = activeRun
	activeRun = nil
	DetachRunEvents()
	local afterFp = Safety.Fingerprint(_G.AgioDB)
	local fpOk = (run.beforeFp == afterFp)
	local saved = Store.SaveRun({
		fingerprintOk = fpOk,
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
	if activeRun.savedOriginalDB and _G.Agio then
		_G.Agio.db = activeRun.savedOriginalDB
		activeRun.savedOriginalDB = nil
	end
	activeRun.results[#activeRun.results + 1] = {
		name = "run",
		code = "000000",
		revision = 1,
		status = "stopped",
		reason = tostring(reason or "stop"),
		numbers = {},
	}
	Runner.FinishActive()
	return true
end

--- Runs a list of checks synchronously (and pauses on AH-wait checks).
---@param checks table[]
---@param ctx table|nil
---@return string outputText, table|nil savedRun
function Runner.RunChecks(checks, ctx)
	if activeRun then
		return Colour("warn", Strings.T("already_running")), nil
	end
	if Safety.InCombat() then
		return Colour("warn", Strings.T("combat_refused")), nil
	end
	AttachRunEvents()
	activeRun = {
		beforeFp = Safety.Fingerprint(_G.AgioDB),
		results = {},
		ctx = ctx or {},
		savedOriginalDB = _G.Agio and _G.Agio.db or nil,
		waitingForAH = nil,
	}

	local lines = {}
	for i = 1, #checks do
		if not activeRun then
			break
		end
		if Safety.InCombat() then
			Runner.Stop("combat")
			lines[#lines + 1] = Colour("warn", Strings.T("combat_stopped"))
			return table.concat(lines, "\n"), nil
		end
		local res = Runner.RunOne(checks[i], activeRun.ctx)
		if res.status == "waiting_ah" then
			activeRun.waitingForAH = checks[i]
			lines[#lines + 1] = Colour("warn", res.reason)
			return table.concat(lines, "\n"), nil
		end
		activeRun.results[#activeRun.results + 1] = res
		lines[#lines + 1] = Runner.FormatLine(res)
	end

	local saved = Runner.FinishActive()
	if saved then
		local t = saved.totals
		local fpLabel = saved.fingerprintOk and Colour("ok", "OK") or Colour("fail", "CHANGED")
		lines[#lines + 1] = Strings.T("total_line", t.pass, t.fail, t.na, t.skipped, fpLabel)
		if not saved.fingerprintOk then
			lines[#lines + 1] = Colour("fail", Strings.T("fingerprint_fail"))
		end
	end
	return table.concat(lines, "\n"), saved
end

--- Builds the human-readable list of checks and groups for `/ag qa`.
---@return string
function Runner.FormatList()
	local lines = { Colour("title", Strings.T("list_header")) }
	local checks = Registry.Checks()
	for i = 1, #checks do
		local c = checks[i]
		local cost = c.needsScanTurn and Strings.T("cost_scan") or Strings.T("cost_free")
		local last = Store.GetLastResult(c.name)
		local lastTxt = last and (tostring(last.status) .. " [" .. tostring(last.code) .. "]") or Strings.T("last_none")
		lines[#lines + 1] = string.format("  %s %s - %s (%s; %s)",
			Colour("title", c.code), c.name, Strings.T(c.descKey), cost, lastTxt)
	end
	local groups = Registry.Groups()
	if #groups > 0 then
		lines[#lines + 1] = Colour("dim", Strings.T("list_groups"))
		for i = 1, #groups do
			local g = groups[i]
			lines[#lines + 1] = string.format("  %s %s - %s",
				Colour("title", g.code), g.name, Strings.T(g.descKey))
		end
	end
	lines[#lines + 1] = Colour("dim", Strings.T("list_usage"))
	return table.concat(lines, "\n")
end

--- Builds a plain-text report for `/ag qa report`.
---@return string
function Runner.FormatReport()
	local run = Store.GetLatestRun()
	if not run then
		return Strings.T("no_runs")
	end
	local lines = {
		"Agio Live Tests Report",
		"date: " .. tostring(run.date),
		"agioVersion: " .. tostring(run.agioVersion),
		"clientBuild: " .. tostring(run.clientBuild),
		"fingerprintOk: " .. tostring(run.fingerprintOk),
		"",
	}
	for i = 1, #run.results do
		local r = run.results[i]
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
		lines[#lines + 1] = string.format("[%s] %s (%s r%d): %s%s",
			tostring(r.status):upper(),
			tostring(r.name),
			tostring(r.code),
			tonumber(r.revision) or 1,
			tostring(r.reason),
			suffix)
	end
	local t = run.totals or {}
	lines[#lines + 1] = ""
	lines[#lines + 1] = string.format("totals: pass=%d fail=%d na=%d skipped=%d",
		t.pass or 0, t.fail or 0, t.na or 0, t.skipped or 0)
	return table.concat(lines, "\n")
end

--- Main `/ag qa <arg>` command handler.
---@param rawArg string|nil
---@return string
function Runner.HandleCommand(rawArg)
	local arg = tostring(rawArg or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if arg == "" then
		return Runner.FormatList()
	end
	local lower = arg:lower()
	if lower == "stop" then
		if Runner.Stop("stop") then
			return Colour("warn", Strings.T("stopped"))
		end
		return Strings.T("nothing_running")
	end
	if lower == "report" then
		local text = Runner.FormatReport()
		if LT.ReportWindow and type(LT.ReportWindow.Show) == "function" then
			LT.ReportWindow.Show(text)
		end
		return text
	end
	if lower == "all" then
		local out = Runner.RunChecks(Registry.FreeChecks())
		return out
	end

	-- One or more tokens separated by spaces.
	local resolved = {}
	local needsConfirm = false
	for token in lower:gmatch("%S+") do
		local list, errKind, hint = Registry.Resolve(token)
		if not list then
			if errKind == "mismatch" and hint then
				return Colour("fail", Strings.T("mismatch_target", token, hint.name, hint.code))
			elseif errKind == "old_code" and hint then
				return Colour("warn", Strings.T("old_code_hint", hint.code, hint.name))
			end
			local closest = Registry.FindClosest(token)
			local msg = Strings.T("unknown_target", token)
			if closest then
				msg = msg .. " " .. Strings.T("old_code_hint", closest.code, closest.name)
			end
			return Colour("fail", msg)
		end
		for i = 1, #list do
			resolved[#resolved + 1] = list[i]
			if list[i].needsScanTurn then
				needsConfirm = true
			end
		end
	end

	if #resolved == 0 then
		return Runner.FormatList()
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

	local out = Runner.RunChecks(resolved)
	return out
end

--- Resets pending confirmation state (used by offline tests).
function Runner.ResetPendingConfirm()
	pendingConfirm = nil
end

--- True when an active run is currently attached to events.
---@return boolean
function Runner.IsRunning()
	return activeRun ~= nil
end
