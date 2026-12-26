-- Offline tests for the one reload of Agio (Agio.RequestReload, Core/Modules.lua): ReloadUI is called first and before any
-- other code of the request, the work runs after it through SafeCall, a missing ReloadUI runs the work and returns false,
-- and a refusal of the client (ADDON_ACTION_BLOCKED or ADDON_ACTION_FORBIDDEN for Agio with a function name that contains
-- Reload) is logged once as a warning and shown as one toast. The Auction House listener ignores that refusal.
-- Loaded by tests/run.lua after the core and the Auction House modules:
--   assert(loadfile("../tests/reload_request.lua"))()(Test, AssertEq, AssertTrue)
-- Every global and module function the tests replace is restored afterwards.

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
assert(Agio and Agio.Events and Agio.Modules and Agio.Strings and Agio.Log and Agio.SafeCall,
	"reload_request: the core must be loaded first")

-- Runs `body` with the fields of `owners` replaced (owner -> { key = value }) and restores them, also when it fails.
local function WithStubs(owners, body)
	local saved = {}
	for owner, fields in pairs(owners) do
		for key, value in pairs(fields) do
			saved[#saved + 1] = { owner = owner, key = key, value = owner[key] }
			owner[key] = value
		end
	end
	local ok, err = pcall(body)
	for i = #saved, 1, -1 do
		saved[i].owner[saved[i].key] = saved[i].value
	end
	if not ok then
		error(err, 0)
	end
end

-- The sequence number of the newest log entry (0 when there is none): the entries written after it are the ones to read.
local function LastSeq()
	local logs = Agio.GetLogs()
	local last = logs[#logs]
	return last and last.seq or 0
end

-- The log entries written after `seq`.
local function EntriesAfter(seq)
	local out = {}
	for _, e in ipairs(Agio.GetLogs()) do
		if e.seq > seq then
			out[#out + 1] = e
		end
	end
	return out
end

-- Runs `body` with a recording timer (C_Timer): the callbacks it is given are run after the body, so a refusal window
-- ends and the next test starts from no open request.
local function WithTimers(body)
	local pending = {}
	local owners = { [_G] = { C_Timer = { After = function(_, fn) pending[#pending + 1] = fn end } } }
	WithStubs(owners, function()
		local ok, err = pcall(body)
		for _, fn in ipairs(pending) do
			fn()
		end
		if not ok then
			error(err, 0)
		end
	end)
end

-- Records the toasts shown (Agio.Kit.Notify): { text, kind } per call.
local function RecordToasts(list)
	return function(text, kind)
		list[#list + 1] = { text = text, kind = kind }
	end
end

local function CountToasts(list, text)
	local n = 0
	for _, t in ipairs(list) do
		if t.text == text then n = n + 1 end
	end
	return n
end

local REFUSED = "reload_refused"

Test("Reload: ReloadUI is called before the work, and the work runs after it", function()
	local order = {}
	WithTimers(function()
		WithStubs({ [_G] = { ReloadUI = function() order[#order + 1] = "ReloadUI" end } }, function()
			local ok = Agio.RequestReload("test.order", function() order[#order + 1] = "work" end)
			AssertEq(ok, true, "a reload that the client accepts returns true")
			AssertEq(table.concat(order, ","), "ReloadUI,work", "ReloadUI is called first, then the work")
		end)
	end)
end)

Test("Reload: no SafeCall and no log happens before ReloadUI", function()
	local order = {}
	local realSafeCall, realLog = Agio.SafeCall, Agio.Log
	WithTimers(function()
		WithStubs({
			[_G] = { ReloadUI = function() order[#order + 1] = "ReloadUI" end },
			[Agio] = {
				SafeCall = function(mod, evt, fn, ...)
					order[#order + 1] = "SafeCall:" .. tostring(evt)
					return realSafeCall(mod, evt, fn, ...)
				end,
				Log = function(level, mod, evt, ...)
					order[#order + 1] = "Log:" .. tostring(evt)
					return realLog(level, mod, evt, ...)
				end,
			},
		}, function()
			Agio.RequestReload("test.first", function() order[#order + 1] = "work" end)
			AssertEq(order[1], "ReloadUI", "ReloadUI is the first call of the request (order: " .. table.concat(order, ", ") .. ")")
			local workAt = nil
			for i, what in ipairs(order) do
				if what == "work" then workAt = i end
			end
			AssertTrue(workAt ~= nil and order[workAt - 1] == "SafeCall:reload.work", "the work runs through SafeCall after ReloadUI")
		end)
	end)
	AssertEq(Agio.SafeCall, realSafeCall, "SafeCall is restored")
	AssertEq(Agio.Log, realLog, "Log is restored")
end)

Test("Reload: the request is logged as info with its reason, after the work", function()
	local seq = LastSeq()
	WithTimers(function()
		WithStubs({ [_G] = { ReloadUI = function() end } }, function()
			Agio.RequestReload("test.logged")
		end)
	end)
	local found = nil
	for _, e in ipairs(EntriesAfter(seq)) do
		if e.event == "reload.requested" then found = e end
	end
	AssertTrue(found ~= nil, "the request is logged as reload.requested")
	AssertEq(found and found.level, "info", "the request is logged at info")
	AssertEq(found and found.data and found.data.reason, "test.logged", "the log carries the reason")
end)

Test("Reload: a missing ReloadUI runs the work and returns false, and logs it as a warning", function()
	local ran = false
	local seq = LastSeq()
	local savedReload = _G.ReloadUI
	_G.ReloadUI = nil
	local ok, err = pcall(function()
		WithTimers(function()
			local made = Agio.RequestReload("test.missing", function() ran = true end)
			AssertEq(made, false, "without ReloadUI the request returns false")
		end)
	end)
	_G.ReloadUI = savedReload
	if not ok then
		error(err, 0)
	end
	AssertEq(ran, true, "the work still runs")
	local warned = false
	for _, e in ipairs(EntriesAfter(seq)) do
		if e.event == "reload.unavailable" and e.level == "warn" then warned = true end
	end
	AssertTrue(warned, "a missing ReloadUI is logged as a warning")
end)

Test("Reload: an error in the work is logged by SafeCall and does not stop the request", function()
	local reloaded = false
	local seq = LastSeq()
	WithTimers(function()
		WithStubs({ [_G] = { ReloadUI = function() reloaded = true end } }, function()
			local ok = Agio.RequestReload("test.work_error", function() error("work failed", 0) end)
			AssertEq(ok, true, "the request is still made")
		end)
	end)
	AssertEq(reloaded, true, "ReloadUI was called")
	local logged = false
	for _, e in ipairs(EntriesAfter(seq)) do
		if e.event == "reload.work" and e.level == "error" then logged = true end
	end
	AssertTrue(logged, "the failed work is logged as an error")
end)

Test("Reload: the work may be left out", function()
	local reloaded = 0
	WithTimers(function()
		WithStubs({ [_G] = { ReloadUI = function() reloaded = reloaded + 1 end } }, function()
			AssertEq(Agio.RequestReload("test.no_work"), true, "a request without work is made")
		end)
	end)
	AssertEq(reloaded, 1, "ReloadUI was called once")
end)

Test("Reload refusal: a refusal fired during the call shows one warning toast and keeps the work", function()
	local toasts, order = {}, {}
	local seq = LastSeq()
	WithTimers(function()
		WithStubs({
			[_G] = {
				ReloadUI = function()
					order[#order + 1] = "ReloadUI"
					Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "Reload()")
				end,
			},
			[Agio.Kit] = { Notify = RecordToasts(toasts) },
		}, function()
			Agio.RequestReload("test.refused", function() order[#order + 1] = "work" end)
		end)
	end)
	AssertEq(table.concat(order, ","), "ReloadUI,work", "the work still runs after a refusal")
	AssertEq(CountToasts(toasts, Agio.Strings.T("core", REFUSED)), 1, "one refusal toast")
	AssertEq(toasts[1] and toasts[1].kind, "warn", "the refusal is a warning")
	local logged = nil
	for _, e in ipairs(EntriesAfter(seq)) do
		if e.event == "reload.refused" then logged = e end
	end
	AssertTrue(logged ~= nil, "the refusal is logged as reload.refused")
	AssertEq(logged and logged.level, "warn", "at warn level")
	AssertEq(logged and logged.module, "core", "by the core, not by the Auction House")
	AssertEq(logged and logged.data and logged.data.reason, "test.refused", "with the reason of the request")
end)

Test("Reload refusal: ADDON_ACTION_FORBIDDEN is a refusal too", function()
	local toasts = {}
	WithTimers(function()
		WithStubs({
			[_G] = {
				ReloadUI = function()
					Agio.Events.FireWoWEventForTests("ADDON_ACTION_FORBIDDEN", "Agio", "Reload()")
				end,
			},
			[Agio.Kit] = { Notify = RecordToasts(toasts) },
		}, function()
			Agio.RequestReload("test.forbidden")
		end)
	end)
	AssertEq(CountToasts(toasts, Agio.Strings.T("core", REFUSED)), 1, "one refusal toast for a forbidden call")
end)

Test("Reload refusal: a refusal just after the call is shown once, and a second one is not", function()
	local toasts = {}
	WithTimers(function()
		WithStubs({ [_G] = { ReloadUI = function() end }, [Agio.Kit] = { Notify = RecordToasts(toasts) } }, function()
			Agio.RequestReload("test.after")
			AssertEq(#toasts, 0, "no toast while the request is not refused")
			Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "Reload()")
			Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "Reload()")
		end)
	end)
	AssertEq(CountToasts(toasts, Agio.Strings.T("core", REFUSED)), 1, "the refusal is shown once")
end)

Test("Reload refusal: the window of a request closes with its timer", function()
	local toasts = {}
	local pending = {}
	local owners = {
		[_G] = {
			ReloadUI = function() end,
			C_Timer = { After = function(_, fn) pending[#pending + 1] = fn end },
		},
		[Agio.Kit] = { Notify = RecordToasts(toasts) },
	}
	WithStubs(owners, function()
		Agio.RequestReload("test.window")
		AssertEq(#pending >= 1, true, "the request arms a timer that closes its window")
		for _, fn in ipairs(pending) do fn() end
		Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "Reload()")
	end)
	AssertEq(CountToasts(toasts, Agio.Strings.T("core", REFUSED)), 0, "a refusal after the window is not a reload refusal")
end)

Test("Reload refusal: another addon's refusal or another function is not a reload refusal", function()
	local toasts = {}
	WithTimers(function()
		WithStubs({
			[_G] = {
				ReloadUI = function()
					Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "CastSpellByName()")
					Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio_AH", "Reload()")
					Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", nil, nil)
				end,
			},
			[Agio.Kit] = { Notify = RecordToasts(toasts) },
		}, function()
			Agio.RequestReload("test.other")
		end)
	end)
	AssertEq(#toasts, 0, "none of them is shown as a reload refusal")
end)

Test("Reload refusal: with no reload asked, a refusal of Agio is not shown", function()
	local toasts = {}
	WithTimers(function()
		WithStubs({ [Agio.Kit] = { Notify = RecordToasts(toasts) } }, function()
			Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "Reload()")
		end)
	end)
	AssertEq(#toasts, 0, "no request is open, so nothing is shown")
end)

Test("Reload refusal: IsReloadRefusal names only a refused reload of Agio", function()
	AssertEq(Agio.IsReloadRefusal("Agio", "Reload()"), true, "Agio Reload() is a reload refusal")
	AssertEq(Agio.IsReloadRefusal("Agio", "ReloadUI()"), true, "a function name with Reload is one")
	AssertEq(Agio.IsReloadRefusal("Agio", "CastSpellByName()"), false, "another function is not")
	AssertEq(Agio.IsReloadRefusal("Agio_AH", "Reload()"), false, "another addon is not")
	AssertEq(Agio.IsReloadRefusal(nil, "Reload()"), false, "a missing addon name is not")
	AssertEq(Agio.IsReloadRefusal("Agio", nil), false, "a missing function name is not")
	local secret = {}
	WithStubs({ [_G] = { issecretvalue = function(v) return v == secret end } }, function()
		AssertEq(Agio.IsReloadRefusal("Agio", secret), false, "a secret function name is not read")
		AssertEq(Agio.IsReloadRefusal(secret, "Reload()"), false, "a secret addon name is not read")
	end)
end)

Test("Reload refusal: the Auction House listener does not log a reload refusal as a purchase", function()
	if not (Agio.AH and Agio.AH.Buy) then
		return
	end
	local seq = LastSeq()
	WithTimers(function()
		WithStubs({
			[_G] = {
				ReloadUI = function()
					Agio.Events.FireWoWEventForTests("ADDON_ACTION_BLOCKED", "Agio", "Reload()")
				end,
			},
		}, function()
			Agio.RequestReload("test.ah")
		end)
	end)
	for _, e in ipairs(EntriesAfter(seq)) do
		AssertTrue(not (e.module == "ah.buy" and e.event == "addon.action.blocked"),
			"the Auction House listener logged a reload refusal as a purchase")
	end
end)

end
