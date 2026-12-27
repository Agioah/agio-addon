-- Offline tests for the Full Scan status of a list another addon requested (QA round 2, 2026-11-26): the bar of the window
-- comes up with the first replicate event of that list and not only when its read starts, it stays up without a gap until
-- the list is read or dropped, and it goes hidden once with its phase. The window itself is built by tests/full_scan_window.lua,
-- which must be loaded before this file. Loaded by tests/run.lua:
--   assert(loadfile("../tests/fullscan_qa2.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Scanner = Agio.AuctionScanner
	local Api = Agio.AH.Api
	local Gate = Agio.AH.Gate
	local win = Agio.UI.AHFrame.BuildForTests()
	local bar = win and win._loadingBar
	assert(Scanner and Api and Gate and bar, "fullscan_qa2: the scanner, the gate and the window's bar must be loaded first")

	local REPLICATE = "REPLICATE_ITEM_LIST_UPDATE"

	-- The bar is always shown now: it is on the scan while its label is a phase, and on the idle label otherwise.
	local function IdleBarText()
		return Agio.Strings.T("ah", "footer_last_scan", Agio.Strings.T("ah", "browse_scan_never"))
	end
	local function BarShowsScan()
		return bar:IsShown() == true and bar._shownText ~= IdleBarText()
	end

	-- Client stand-ins: the GetTime clock and the timers are driven by the test; put back at the end of the file.
	local now = 7000
	local realGetTime, realTimer, realNotify = _G.GetTime, _G.C_Timer, Agio.Kit.Notify
	local savedApi = {
		CanReplicate = Api.CanReplicate, ReplicateItems = Api.ReplicateItems,
		CanReadReplicated = Api.CanReadReplicated, GetNumReplicateItems = Api.GetNumReplicateItems,
		GetReplicateItemRow = Api.GetReplicateItemRow,
	}
	local wasOpen, wasBusy = Gate.IsAHOpen(), Gate.IsBusy()
	_G.GetTime = function() return now end

	local rows = {}
	local function ManyRows(n)
		local out = {}
		for i = 1, n do
			out[i] = { itemID = 40000 + i, count = 1, buyout = 2000 + i }
		end
		return out
	end
	Api.CanReplicate = function() return true end
	Api.ReplicateItems = function() return true end
	Api.CanReadReplicated = function() return true end
	Api.GetNumReplicateItems = function() return #rows end
	Api.GetReplicateItemRow = function(index) return rows[index + 1] end

	local timers = {}
	_G.C_Timer = { After = function(sec, cb) timers[#timers + 1] = { cb = cb, due = now + sec } end }

	-- What the window shows: every FULL_SCAN_STATE the scanner emits reaches the window's bar at once (the refresh service
	-- publishes it and AHFrame syncs the bar, before this listener runs). The listener records every state and each
	-- show / hide of the bar, with the phase it starts or ends in. Active only while a test runs.
	local active = false
	local seen = {}
	local barLogs = {}
	local barShown, barPhase, barSource = false, nil, nil
	Agio.Events.On("FULL_SCAN_STATE", function(status)
		if not active or type(status) ~= "table" then
			return
		end
		seen[#seen + 1] = { state = status.state, source = status.source, at = now }
		local shown = BarShowsScan()
		if shown ~= barShown then
			if shown then
				barLogs[#barLogs + 1] = { evt = "bar.show", phase = status.state, source = status.source }
			else
				barLogs[#barLogs + 1] = { evt = "bar.hide", phase = barPhase, source = barSource }
			end
			barShown = shown
		end
		barPhase, barSource = status.state, status.source
	end)

	local finished, finishedAt = {}, nil
	Agio.Events.On("FULL_SCAN_FINISHED", function(payload)
		if active then
			finished[#finished + 1] = payload
			finishedAt = now
		end
	end)


	local function Replicate()
		_G.__scannerWoWListeners[REPLICATE]()
	end

	-- Runs the timers and the client events in the order of their due time (an event wins a tie). `stopWhen` (optional)
	-- ends the run early: the clock never goes back, so a run that must stop before a later timer uses it.
	local function Drive(events, stopWhen)
		local i, steps = 1, 0
		while true do
			steps = steps + 1
			assert(steps < 5000, "the scan ends within 5000 steps")
			if stopWhen and stopWhen() then
				break
			end
			local ti, tdue = nil, math.huge
			for k = 1, #timers do
				if not timers[k].done and timers[k].due < tdue then
					ti, tdue = k, timers[k].due
				end
			end
			local ev = events[i]
			if ev and (not ti or ev.at <= tdue) then
				i = i + 1
				now = math.max(now, ev.at)
				ev.fn()
			elseif ti then
				timers[ti].done = true
				now = math.max(now, tdue)
				timers[ti].cb()
			else
				break
			end
		end
	end

	-- Runs fn with the stand-ins set up for one scan, and puts every stand-in back afterwards.
	local function WithScan(fn)
		Scanner.ResetForTests()
		Scanner.GetFullScanStatus()
		Agio.History365.EnsureDB().meta.lastFullScanAt = nil
		Gate.SetStateForTests(true, false)
		seen, finished, barLogs, timers = {}, {}, {}, {}
		Agio.Kit.Notify = function() end
		active = true
		local ok, err = pcall(fn)
		active = false
		Gate.SetStateForTests(wasOpen, wasBusy)
		Scanner.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	local function Count(list, pred)
		local n = 0
		for i = 1, #list do
			if pred(list[i]) then
				n = n + 1
			end
		end
		return n
	end

	Test("Full scan bar: a list another addon requested keeps the bar up from its first event to the end of its read, with no gap", function()
		WithScan(function()
			rows = ManyRows(250)
			local t0 = now
			local probes = {}
			local events = {}
			-- The list arrives in events every 0.2 s for 2 s (the client sends one per chunk), then it is quiet.
			for k = 0, 10 do
				events[#events + 1] = { at = t0 + k * 0.2, fn = Replicate }
			end
			-- Probes while the list still settles: the bar must be up and the status must say so.
			events[#events + 1] = {
				at = t0 + 1.1,
				fn = function()
					probes.settling = { covered = BarShowsScan(), state = Scanner.GetFullScanStatus().state }
				end,
			}
			Drive(events)

			AssertEq(seen[1].state, "waiting", "the first emitted state is the external wait")
			AssertEq(seen[1].source, "external", "and it names the other addon")
			AssertEq(seen[1].at, t0, "the bar comes up with the first event of the list, not when its read starts")
			AssertEq(probes.settling.covered, true, "the bar is up while the list settles")
			AssertEq(probes.settling.state, "waiting", "the status says waiting while the list settles")
			for i = 1, #seen - 1 do
				AssertTrue(seen[i].state ~= "idle", "no idle between the first event and the end of the scan (state " .. i .. ")")
			end
			AssertEq(seen[#seen].state, "idle", "the last state is idle, once the scan is over")
			AssertTrue(Count(seen, function(s) return s.state == "processing" end) > 0, "the read runs under the same bar")
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED")
			AssertEq(finished[1].outcome, "done", "the scan ends done")
			AssertEq(finished[1].source, "external", "and names the other addon")
			AssertEq(BarShowsScan(), false, "the bar returns to the idle label after the scan")
			AssertEq(bar:IsShown(), true, "and stays shown with the last scan text")

			AssertEq(Count(barLogs, function(l) return l.evt == "bar.show" end), 1, "one bar.show for the whole scan")
			AssertEq(Count(barLogs, function(l) return l.evt == "bar.hide" end), 1, "one bar.hide for the whole scan")
			AssertEq(barLogs[1].phase, "waiting", "the bar.show names the phase it starts in")
			AssertEq(barLogs[1].source, "external", "and the other addon as its source")
			AssertEq(barLogs[2].phase, "writing", "the bar.hide names the phase it drops from")
		end)
	end)

	Test("Full scan bar: a list that is dropped after its settle time hides the bar once, with its phase", function()
		WithScan(function()
			rows = ManyRows(40)
			local t0 = now
			local events = {
				{ at = t0, fn = Replicate },
				-- The window closes while the list settles: the settle drops the list (ah_closed).
				{ at = t0 + 0.2, fn = function() Gate.SetStateForTests(false, false) end },
			}
			Drive(events)

			AssertEq(seen[1].state, "waiting", "the bar comes up with the first event")
			AssertEq(seen[#seen].state, "idle", "the drop brings the status back to idle")
			AssertEq(#finished, 0, "a dropped list is not a scan: no FULL_SCAN_FINISHED")
			AssertEq(BarShowsScan(), false, "the bar returns to the idle label after the drop")
			AssertEq(#barLogs, 2, "one bar.show and one bar.hide")
			AssertEq(barLogs[2].evt, "bar.hide", "the second line is the drop")
			AssertEq(barLogs[2].phase, "waiting", "the drop names the phase it came from")
			AssertEq(barLogs[2].source, "external", "and the other addon")
		end)
	end)

	Test("Full scan bar: a list that arrives while the window is closed is ignored and shows nothing", function()
		WithScan(function()
			rows = ManyRows(40)
			Gate.SetStateForTests(false, false)
			local t0 = now
			Drive({ { at = t0, fn = Replicate }, { at = t0 + 0.2, fn = Replicate } })
			AssertEq(#seen, 0, "no state is emitted: nothing was pending")
			AssertEq(BarShowsScan(), false, "the bar is not on a scan")
			AssertEq(#barLogs, 0, "no bar line")
			AssertEq(#finished, 0, "nothing is read")
		end)
	end)

	Test("Full scan bar: the external wait reports its start time and zero progress", function()
		WithScan(function()
			rows = ManyRows(40)
			local t0 = now
			local probe
			Drive({
				{ at = t0 + 0.3, fn = Replicate },
				{ at = t0 + 0.4, fn = function() probe = Scanner.GetFullScanStatus() end },
			})
			AssertEq(probe.state, "waiting", "waiting while it settles")
			AssertEq(probe.source, "external", "external")
			AssertEq(probe.progress, 0, "no progress yet")
			AssertEq(probe.total, 0, "no total yet")
			AssertEq(probe.startedAt, math.floor((t0 + 0.3) * 1000) / 1000, "the elapsed time starts with the first event")
		end)
	end)

	Test("Full scan bar: between our own scan and a list another addon requests right after it, the bar stays up from the first event", function()
		WithScan(function()
			rows = ManyRows(60)
			local t0 = now
			Drive({
				{ at = t0, fn = function() AssertEq(Scanner.StartFullScan(), true, "our own scan starts") end },
				{ at = t0 + 0.1, fn = Replicate },
			}, function() return #finished > 0 end)
			AssertEq(#finished, 1, "our own scan ends")
			AssertEq(finished[1].source, "own", "and names our own source")
			AssertEq(BarShowsScan(), false, "the bar returns to the idle label once our scan is done")
			local mark = #seen
			-- The clock is the moment our scan finished (Drive runs the 120 s wait timer too, so `now` is not that moment).
			local t1 = finishedAt
			-- Another addon's list arrives 1 s after our read, within the 5 s reread guard: it is covered while it settles.
			Drive({
				{ at = t1 + 1, fn = Replicate },
				{ at = t1 + 1.2, fn = function()
					AssertEq(BarShowsScan(), true, "on the scan while the other addon's list settles")
				end },
			})
			AssertEq(seen[mark + 1].state, "waiting", "the bar of that list comes up with its first event")
			AssertEq(seen[mark + 1].source, "external", "and names the other addon")
			AssertEq(seen[mark + 1].at, t1 + 1, "at its first event")
			AssertEq(seen[#seen].state, "idle", "dropped at the end: the bar goes hidden")
			AssertEq(#finished, 1, "the duplicate list is not read: no second scan")
			local ups = Count(barLogs, function(l) return l.evt == "bar.show" and l.source == "external" end)
			AssertEq(ups, 1, "one bar.show for the other addon's list")
			local downs = Count(barLogs, function(l) return l.evt == "bar.hide" and l.phase == "waiting" end)
			AssertEq(downs, 1, "and one bar.hide from its wait")
		end)
	end)

	-- Puts the stand-ins back, so the tests that follow this file see the client's clock, timers and API.
	_G.GetTime, _G.C_Timer, Agio.Kit.Notify = realGetTime, realTimer, realNotify
	for name, fn in pairs(savedApi) do
		Api[name] = fn
	end
end
