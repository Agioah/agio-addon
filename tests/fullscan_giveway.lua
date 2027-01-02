-- Offline tests for Full Scan improvements: replicate hook, other addon cooldown, limited account,
-- giving way with 15 s cap, cancel cooldown from request time, done log durations, FullScanReady notice, and PriceNotice.
return function(ctx)
	local Test, AssertEq, AssertTrue = ctx.Test, ctx.AssertEq, ctx.AssertTrue
	local Scanner = Agio.AuctionScanner
	local Api = Agio.AH.Api
	local Gate = Agio.AH.Gate
	local Ready = Agio.FullScanReady
	local PriceNotice = Agio.PriceNotice

	local function MakeClock(startSec, startMs)
		local sec = startSec or 1700000000
		local ms = startMs or 10000
		local timers = {}
		local savedTime = _G.time
		local savedGetTime = _G.GetTime
		local savedTimer = _G.C_Timer
		local clock = { timers = timers }

		function clock.NowSec() return sec end
		function clock.NowMs() return ms end
		function clock.Advance(deltaSec)
			local targetMs = ms + deltaSec * 1000
			local targetSec = sec + deltaSec
			local safety = 0
			while safety < 5000 do
				safety = safety + 1
				local dueIdx, dueAt = nil, nil
				for i = 1, #timers do
					local t = timers[i]
					if t.at <= targetMs and (dueAt == nil or t.at < dueAt) then
						dueIdx = i
						dueAt = t.at
					end
				end
				if not dueIdx then break end
				local t = table.remove(timers, dueIdx)
				if t.at > ms then
					sec = sec + (t.at - ms) / 1000
					ms = t.at
				end
				t.fn()
			end
			ms = targetMs
			sec = targetSec
		end
		function clock.RunDue()
			local ran = 0
			local safety = 0
			while safety < 500 do
				safety = safety + 1
				local dueIdx, dueAt = nil, nil
				for i = 1, #timers do
					local t = timers[i]
					if t.at <= ms and (dueAt == nil or t.at < dueAt) then
						dueIdx = i
						dueAt = t.at
					end
				end
				if not dueIdx then break end
				local t = table.remove(timers, dueIdx)
				t.fn()
				ran = ran + 1
			end
			return ran
		end
		function clock.Restore()
			_G.time = savedTime
			_G.GetTime = savedGetTime
			_G.C_Timer = savedTimer
		end

		_G.time = function() return sec end
		_G.GetTime = function() return ms / 1000 end
		_G.C_Timer = {
			After = function(delay, fn)
				timers[#timers + 1] = { at = ms + math.max(0, (delay or 0) * 1000), fn = fn }
			end,
		}
		return clock
	end

	local function ResetStore()
		if Agio.History365 and Agio.History365.IsBound and Agio.History365.IsBound() then
			local db = Agio.History365.EnsureDB()
			db.meta = {}
		end
		if type(Agio.db) == "table" then
			Agio.db.fullScanReadyAt = nil
		end
	end

	local function LastLog(eventName)
		local logs = Agio.GetLogs and Agio.GetLogs() or {}
		for i = #logs, 1, -1 do
			local rec = logs[i]
			if rec and rec.event == eventName then
				return rec
			end
		end
		return nil
	end

	local function InstallReplicateRows(ah, rows)
		ah.GetNumReplicateItems = function() return #rows end
		ah.GetReplicateItemInfo = function(index)
			local r = rows[index + 1]
			if not r then return nil end
			return nil, nil, r.count, nil, nil, nil, nil, nil, nil, r.buyoutPrice, nil, nil, nil, nil, nil, nil, r.itemID
		end
	end

	Test("Full Scan hook: tells own vs other apart and never hooks twice", function()
		-- Note: AuctionApi keeps one process-wide replicateHooked flag. Load a fresh isolated copy of AuctionApi
		-- to verify hook counting independently of load order.
		local savedApi = Agio.AH.Api
		local savedHook = _G.hooksecurefunc
		local savedAH = _G.C_AuctionHouse
		local ah = {
			ReplicateItems = function() return true end,
		}
		local hooks = 0
		_G.C_AuctionHouse = ah
		_G.hooksecurefunc = function(tbl, name, fn)
			if tbl == ah and name == "ReplicateItems" then
				hooks = hooks + 1
			end
			local orig = tbl[name]
			tbl[name] = function(...)
				local r = orig(...)
				fn(...)
				return r
			end
		end
		assert(loadfile("Agio/Adapters/AH/AuctionApi.lua"))()
		local freshApi = Agio.AH.Api
		local seen = {}
		local cb = function(own) seen[#seen + 1] = own end
		AssertTrue(freshApi.OnReplicateRequested(cb), "first hook call installs hook")
		AssertTrue(freshApi.OnReplicateRequested(cb), "second hook call reuses hook")
		ah.ReplicateItems()
		freshApi.ReplicateItems()
		AssertEq(hooks, 1, "ReplicateItems hooked exactly once")
		AssertEq(#seen, 2, "listener called for both calls")
		AssertEq(seen[1], false, "direct call flagged as other addon")
		AssertEq(seen[2], true, "Api.ReplicateItems flagged as own")

		Agio.AH.Api = savedApi
		_G.hooksecurefunc = savedHook
		_G.C_AuctionHouse = savedAH
	end)

	Test("Full Scan other addon: locks cooldown, does not move it, clears after 120 s and still reads list", function()
		local clock = MakeClock(1700001000, 50000)
		local savedAH = _G.C_AuctionHouse
		local savedHook = _G.hooksecurefunc
		local savedNotify = Agio.Kit and Agio.Kit.Notify
		local ah = {
			ReplicateItems = function() return true end,
			IsThrottledMessageSystemReady = function() return true end,
			GetNumReplicateItems = function() return 0 end,
			GetReplicateItemInfo = function() return nil end,
		}
		_G.C_AuctionHouse = ah
		-- Use a fresh scanner with this AH table so its OnReplicateRequested hook binds to `ah`.
		_G.hooksecurefunc = function(tbl, name, fn)
			local orig = tbl[name]
			tbl[name] = function(...)
				local r = orig(...)
				fn(...)
				return r
			end
		end
		local savedApi = Agio.AH.Api
		assert(loadfile("Agio/Adapters/AH/AuctionApi.lua"))()
		local savedScanner = Agio.AuctionScanner
		assert(loadfile("Agio/Data/AuctionScanner.lua"))()
		local sc = Agio.AuctionScanner
		local origReg = Agio.Events.RegisterWoWEvent
		ResetStore()
		sc.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		Agio.ClearLog()

		-- Other addon requests a scan
		ah.ReplicateItems()
		local st1 = sc.GetFullScanStatus(clock.NowSec())
		AssertEq(st1.otherAddon, true, "otherAddon is true right after external request")
		AssertEq(st1.remainingCooldown, 900, "cooldown starts at 900 s")
		AssertTrue(LastLog("fullscan.other_addon.requested") ~= nil, "logs fullscan.other_addon.requested")

		-- A second external request 60 s later must NOT move the cooldown
		clock.Advance(60)
		ah.ReplicateItems()
		local st2 = sc.GetFullScanStatus(clock.NowSec())
		AssertEq(st2.remainingCooldown, 840, "cooldown did not move on second request")

		-- After 120 s more with no list, otherAddon clears by timer
		clock.Advance(120)
		local st3 = sc.GetFullScanStatus(clock.NowSec())
		AssertEq(st3.otherAddon, false, "otherAddon ends after 120 s")

		-- External list still reads during the active cooldown
		local rows = {
			{ itemID = 1001, count = 2, buyoutPrice = 200 },
			{ itemID = 1002, count = 1, buyoutPrice = 500 },
		}
		InstallReplicateRows(ah, rows)
		sc.HandleReplicateListForTests()
		clock.Advance(1)
		local done = LastLog("fullscan.done")
		AssertTrue(done ~= nil, "external list was read during cooldown")
		AssertEq(done.data.source, "external", "logged as external")
		AssertEq(done.data.itemsUpdated, 2, "both items read")
		-- Reading the list 120 s after the other addon's request does NOT move the cooldown (#255 point 7).
		local remAfterRead = sc.GetFullScanStatus(clock.NowSec()).remainingCooldown
		AssertEq(remAfterRead, 719, "reading external list keeps cooldown from the original request")
		AssertEq(done.data.waitMs, 0, "external waitMs is 0")
		AssertEq(done.data.arriveMs, 500, "external arriveMs equals settle duration")
		AssertEq(done.data.readMs, 0, "external readMs matches clock")
		AssertEq(done.data.saveMs, 0, "external saveMs matches clock")
		AssertEq(done.data.pausedMs, 0, "external pausedMs is 0")

		-- #255 point 8: when another addon's list is discarded, otherAddon clears at once.
		ResetStore()
		sc.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		ah.ReplicateItems()
		AssertEq(sc.GetFullScanStatus(clock.NowSec()).otherAddon, true, "otherAddon set after request")
		Gate.SetStateForTests(false, false) -- AH closes -> external list discarded
		sc.HandleReplicateListForTests()
		AssertEq(sc.GetFullScanStatus(clock.NowSec()).otherAddon, false, "otherAddon cleared immediately when list discarded")

		Agio.AuctionScanner = savedScanner
		Agio.AH.Api = savedApi
		Agio.Events.RegisterWoWEvent = origReg
		if Agio.Kit then Agio.Kit.Notify = savedNotify end
		_G.hooksecurefunc = savedHook
		_G.C_AuctionHouse = savedAH
		clock.Restore()
	end)

	Test("Full Scan limited account: refuses with limited_account", function()
		local clock = MakeClock(1700002000, 10000)
		local savedTrial = _G.IsTrialAccount
		local savedVet = _G.IsVeteranTrialAccount
		local savedRest = _G.IsRestrictedAccount
		ResetStore()
		Scanner.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)

		for _, globalName in ipairs({ "IsTrialAccount", "IsVeteranTrialAccount", "IsRestrictedAccount" }) do
			_G.IsTrialAccount = function() return false end
			_G.IsVeteranTrialAccount = function() return false end
			_G.IsRestrictedAccount = function() return false end
			_G[globalName] = function() return true end
			AssertEq(Api.IsLimitedAccount(), true, globalName .. " triggers IsLimitedAccount")
			local ok, reason = Scanner.CanFullScan(clock.NowSec())
			AssertEq(ok, false, globalName .. " blocks CanFullScan")
			AssertEq(reason, "limited_account", globalName .. " returns limited_account")
		end

		_G.IsTrialAccount = savedTrial
		_G.IsVeteranTrialAccount = savedVet
		_G.IsRestrictedAccount = savedRest
		clock.Restore()
	end)

	Test("Full Scan giving way: pauses on player kinds, ignores background kinds, respects 15 s cap, keeps all rows", function()
		local clock = MakeClock(1700003000, 20000)
		local savedAH = _G.C_AuctionHouse
		local ah = {
			ReplicateItems = function() return true end,
			IsThrottledMessageSystemReady = function() return true end,
		}
		-- 250 distinct items -> at least 2 read chunks and 2 write chunks (FULL_SCAN_CHUNK = 200)
		local rows = {}
		local expected = {}
		for i = 1, 250 do
			local id = 5000 + i
			local price = 100 + i * 3
			rows[i] = { itemID = id, count = 1, buyoutPrice = price }
			expected[id] = price
		end
		InstallReplicateRows(ah, rows)
		_G.C_AuctionHouse = ah

		local okAll, errAll = pcall(function()
		local playerKinds = { "search", "browse", "bid", "commodity", "post", "cancel" }
		for _, kind in ipairs(playerKinds) do
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			local ok = Scanner.StartFullScan()
			AssertTrue(ok, "started for " .. kind)
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.5) -- settle expires and first chunk runs (next chunk scheduled at +0.01 s)
			Gate.CanSend(kind) -- emits OnRequestSent(kind)
			clock.Advance(0.5)
			local st = Scanner.GetFullScanStatus(clock.NowSec())
			AssertEq(st.state, "paused", "paused after player kind " .. kind)
			clock.Advance(5) -- 3 s passes without another request -> resumes and finishes all chunks
			AssertEq(Scanner.GetFullScanStatus(clock.NowSec()).state, "idle", "resumes and finishes for " .. kind)
			local done = LastLog("fullscan.done")
			AssertTrue(done ~= nil, "done logged for " .. kind)
			AssertEq(done.data.itemsUpdated, 250, "all 250 rows kept for " .. kind)
			AssertTrue(done.data.pausedMs >= 2000, "pausedMs recorded for " .. kind)
		end

		-- Background kinds do NOT pause
		local bgKinds = { "refresh", "owned", "sniper" }
		for _, kind in ipairs(bgKinds) do
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			local ok = Scanner.StartFullScan()
			AssertTrue(ok, "started for bg " .. kind)
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.5) -- right after first chunk (next chunk scheduled at +0.01 s)
			local sawPaused = false
			local unsub = Agio.Events.On("FULL_SCAN_STATE", function(st)
				if st and st.state == "paused" then sawPaused = true end
			end)
			Gate.CanSend(kind)
			clock.Advance(1)
			if unsub then unsub() end
			AssertEq(sawPaused, false, "background kind " .. kind .. " does not pause scan")
			AssertEq(Scanner.GetFullScanStatus(clock.NowSec()).state, "idle", "scan finishes for bg " .. kind)
		end

		-- 15 s cap: continuous player requests every 1 s pause up to 15 s, then finish anyway
		ResetStore()
		Scanner.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		Agio.ClearLog()
		local recorded = {}
		local savedRecord = Agio.History365 and Agio.History365.RecordScan
		if Agio.History365 then
			Agio.History365.RecordScan = function(key, minP, qty, listings, ...)
				recorded[key] = minP
				return savedRecord(key, minP, qty, listings, ...)
			end
		end
		AssertTrue(Scanner.StartFullScan(), "started for 15 s cap test")
		Scanner.HandleReplicateListForTests()
		clock.Advance(0.5)
		for _ = 1, 14 do
			Gate.CanSend("search")
			clock.Advance(1)
		end
		AssertEq(Scanner.GetFullScanStatus(clock.NowSec()).state, "paused", "still paused before 15 s cap")
		-- Push past 15 s cap with requests continuing
		Gate.CanSend("search")
		clock.Advance(2)
		AssertEq(Scanner.GetFullScanStatus(clock.NowSec()).state, "idle", "scan continued past 15 s cap despite requests")
		local capDone = LastLog("fullscan.done")
		AssertTrue(capDone ~= nil, "done logged after 15 s cap")
		AssertEq(capDone.data.itemsUpdated, 250, "all 250 items saved after pauses")
		for id, price in pairs(expected) do
			AssertEq(recorded["i:" .. tostring(id)], price, "price preserved for item " .. id)
		end

		if Agio.History365 and savedRecord then
			Agio.History365.RecordScan = savedRecord
		end
		end)
		_G.C_AuctionHouse = savedAH
		clock.Restore()
		if not okAll then
			error(errAll, 0)
		end
	end)

	Test("Full Scan cancel starts cooldown from request time; timeout does not", function()
		local clock = MakeClock(1700004000, 30000)
		local savedAH = _G.C_AuctionHouse
		_G.C_AuctionHouse = {
			ReplicateItems = function() return true end,
			IsThrottledMessageSystemReady = function() return true end,
			GetNumReplicateItems = function() return 0 end,
			GetReplicateItemInfo = function() return nil end,
		}
		ResetStore()
		Scanner.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)

		local reqTime = clock.NowSec()
		AssertTrue(Scanner.StartFullScan(), "own scan started")
		clock.Advance(25)
		-- Fire AUCTION_HOUSE_CLOSED via the scanner's captured listener
		local onClose = _G.__scannerWoWListeners and _G.__scannerWoWListeners.AUCTION_HOUSE_CLOSED
		AssertTrue(type(onClose) == "function", "AUCTION_HOUSE_CLOSED registered")
		onClose()
		local rem = Scanner.GetFullScanStatus(clock.NowSec()).remainingCooldown
		AssertEq(rem, 900 - 25, "cancel cooldown counts from request time")
		AssertEq(Agio.db.fullScanReadyAt, reqTime + 900, "FullScanReady armed from request time")

		-- Timeout starts NO cooldown
		ResetStore()
		Scanner.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		AssertTrue(Scanner.StartFullScan(), "second own scan started")
		clock.Advance(121)
		AssertEq(Scanner.GetFullScanStatus(clock.NowSec()).state, "idle", "scan timed out to idle")
		AssertEq(Scanner.GetFullScanStatus(clock.NowSec()).remainingCooldown, 0, "timeout starts no cooldown")
		AssertEq(Agio.db.fullScanReadyAt, nil, "timeout does not arm FullScanReady")

		_G.C_AuctionHouse = savedAH
		clock.Restore()
	end)

	Test("Full Scan: closing AH while list arrives keeps prices but does not mark complete; finished list stays complete", function()
		local clock = MakeClock(1700004500, 40000)
		local savedAH = _G.C_AuctionHouse
		local savedMarkFull = Agio.HouseLatest and Agio.HouseLatest.MarkFullScan
		local savedRecordFor = Agio.HouseLatest and Agio.HouseLatest.RecordFor
		local savedMarkDay = Agio.UsualPrice and Agio.UsualPrice.MarkScanDay
		local savedSetDay = Agio.PriceLatest and Agio.PriceLatest.SetFullScanDay
		local savedHistoryRecord = Agio.History365 and Agio.History365.RecordScan
		local savedHouseGet = Agio.AH and Agio.AH.GetOpenHouseKey

		local rows = {
			{ itemID = 2589, count = 10, buyoutPrice = 1000 },
			{ itemID = 2592, count = 5, buyoutPrice = 2500 },
		}
		local ah = {
			ReplicateItems = function() return true end,
			IsThrottledMessageSystemReady = function() return true end,
		}
		InstallReplicateRows(ah, rows)
		_G.C_AuctionHouse = ah

		local recorded = {}
		local historyRecorded = {}
		local markedFull = 0
		local markedDay = 0
		local setFullDay = 0
		local finished = {}
		local unsub = Agio.Events.On("FULL_SCAN_FINISHED", function(p) finished[#finished + 1] = p end)

		local okAll, errAll = pcall(function()
			if Agio.AH then
				Agio.AH.GetOpenHouseKey = function() return "horde" end
			end
			if Agio.HouseLatest then
				Agio.HouseLatest.RecordFor = function(_, key, price) recorded[key] = price end
				Agio.HouseLatest.MarkFullScan = function() markedFull = markedFull + 1 end
			end
			if Agio.UsualPrice then
				Agio.UsualPrice.MarkScanDay = function() markedDay = markedDay + 1 end
			end
			if Agio.PriceLatest then
				Agio.PriceLatest.SetFullScanDay = function() setFullDay = setFullDay + 1 end
			end
			if Agio.History365 then
				Agio.History365.RecordScan = function(key, minP) historyRecorded[key] = minP end
			end

			local onClose = _G.__scannerWoWListeners and _G.__scannerWoWListeners.AUCTION_HOUSE_CLOSED
			AssertTrue(type(onClose) == "function", "AUCTION_HOUSE_CLOSED registered")

			-- Case 1: single event only -> partial (never marked complete).
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			AssertTrue(Scanner.StartFullScan(), "single-event scan started")
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.1)
			onClose()
			clock.Advance(1.0)
			AssertTrue((recorded["i:2589"] or historyRecorded["i:2589"]) ~= nil and (recorded["i:2592"] or historyRecorded["i:2592"]) ~= nil, "prices read are kept")
			AssertEq(markedFull, 0, "HouseLatest.MarkFullScan is not called for single-event close")
			AssertEq(markedDay, 0, "UsualPrice.MarkScanDay is not called for single-event close")
			AssertEq(setFullDay, 0, "PriceLatest.SetFullScanDay is not called for single-event close")
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED emitted")
			AssertEq(finished[1].outcome, "cancelled", "single-event close outcome is cancelled")
			AssertEq(finished[1].items, 2, "single-event close reports items written")
			local closeLog1 = LastLog("fullscan.ah_closed_arriving")
			AssertTrue(closeLog1 ~= nil and closeLog1.data.case == "single_event" and closeLog1.data.partial == true, "logs single_event partial case")

			-- Case 2: 2 events with 200 ms gap, closed after 299 ms (< 1.5 * 200 = 300 ms) -> partial.
			recorded, historyRecorded, markedFull, markedDay, setFullDay, finished = {}, {}, 0, 0, 0, {}
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			AssertTrue(Scanner.StartFullScan(), "short-quiet scan started")
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.2)
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.299)
			onClose()
			clock.Advance(1.0)
			AssertEq(markedFull, 0, "MarkFullScan not called below 1.5x quiet threshold")
			AssertEq(finished[1].outcome, "cancelled", "short quiet close is cancelled")
			local closeLog2 = LastLog("fullscan.ah_closed_arriving")
			AssertTrue(closeLog2 ~= nil and closeLog2.data.case == "short_quiet" and closeLog2.data.partial == true, "logs short_quiet partial case")

			-- Case 3: 2 events with 200 ms gap, closed at exact 300 ms limit (== 1.5 * 200) -> finished.
			recorded, historyRecorded, markedFull, markedDay, setFullDay, finished = {}, {}, 0, 0, 0, {}
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			AssertTrue(Scanner.StartFullScan(), "exact-limit scan started")
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.2)
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.3)
			onClose()
			clock.Advance(1.0)
			AssertEq(markedFull, 1, "HouseLatest.MarkFullScan is called at exact 1.5x limit")
			AssertEq(markedDay, 1, "UsualPrice.MarkScanDay is called at exact 1.5x limit")
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED emitted for finished list")
			AssertEq(finished[1].outcome, "done", "exact 1.5x limit outcome stays done")
			local closeLog3 = LastLog("fullscan.ah_closed_arriving")
			AssertTrue(closeLog3 ~= nil and closeLog3.data.case == "finished" and closeLog3.data.partial == false, "logs finished case")

			-- Case 4: 2 events in the same frame (gap == 0), closed 10 ms later -> partial (threshold has settle minimum).
			recorded, historyRecorded, markedFull, markedDay, setFullDay, finished = {}, {}, 0, 0, 0, {}
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			AssertTrue(Scanner.StartFullScan(), "same-frame scan started")
			Scanner.HandleReplicateListForTests()
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.01)
			onClose()
			clock.Advance(1.0)
			AssertEq(markedFull, 0, "HouseLatest.MarkFullScan is NOT called after same-frame events closed 10 ms later")
			AssertEq(markedDay, 0, "UsualPrice.MarkScanDay is NOT called after same-frame events closed 10 ms later")
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED emitted for same-frame close")
			AssertEq(finished[1].outcome, "cancelled", "same-frame close outcome is cancelled")
			local closeLog4 = LastLog("fullscan.ah_closed_arriving")
			AssertTrue(closeLog4 ~= nil and closeLog4.data.partial == true, "logs partial case for same-frame events")

			-- Case 5: 5 chunks 0.1 s apart (gap == 100 ms), closed after 0.2 s quiet (200 ms >= 150 ms) -> finished.
			recorded, historyRecorded, markedFull, markedDay, setFullDay, finished = {}, {}, 0, 0, 0, {}
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			AssertTrue(Scanner.StartFullScan(), "multi-chunk 0.1 s gap scan started")
			for i = 1, 5 do
				Scanner.HandleReplicateListForTests()
				if i < 5 then
					clock.Advance(0.1)
				end
			end
			clock.Advance(0.2)
			onClose()
			clock.Advance(1.0)
			AssertEq(markedFull, 1, "HouseLatest.MarkFullScan is called for 0.1 s gaps closed after 0.2 s quiet")
			AssertEq(markedDay, 1, "UsualPrice.MarkScanDay is called for 0.1 s gaps closed after 0.2 s quiet")
			AssertEq(#finished, 1, "one FULL_SCAN_FINISHED emitted for 0.1 s gap list")
			AssertEq(finished[1].outcome, "done", "0.1 s gap list closed after 0.2 s quiet stays done")
			local closeLog5 = LastLog("fullscan.ah_closed_arriving")
			AssertTrue(closeLog5 ~= nil and closeLog5.data.case == "finished" and closeLog5.data.partial == false, "logs finished case for 0.1 s gaps")

			-- Case 6 (A7): 5 chunks 0.1 s apart (gap == 100 ms), closed after 0.3 s quiet (300 ms >= 150 ms) -> finished.
			recorded, historyRecorded, markedFull, markedDay, setFullDay, finished = {}, {}, 0, 0, 0, {}
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			AssertTrue(Scanner.StartFullScan(), "multi-chunk 0.1 s gap / 0.3 s quiet scan started")
			for i = 1, 5 do
				Scanner.HandleReplicateListForTests()
				if i < 5 then
					clock.Advance(0.1)
				end
			end
			clock.Advance(0.3)
			onClose()
			clock.Advance(1.0)
			AssertEq(markedFull, 1, "A7: HouseLatest.MarkFullScan is called for 0.1 s gaps closed after 0.3 s quiet")
			AssertEq(markedDay, 1, "A7: UsualPrice.MarkScanDay is called for 0.1 s gaps closed after 0.3 s quiet")
			AssertEq(#finished, 1, "A7: one FULL_SCAN_FINISHED emitted")
			AssertEq(finished[1].outcome, "done", "A7: 0.1 s gap list closed after 0.3 s quiet stays done")
			local closeLog6 = LastLog("fullscan.ah_closed_arriving")
			AssertTrue(closeLog6 ~= nil and closeLog6.data.case == "finished" and closeLog6.data.partial == false, "A7: logs finished case for 0.3 s quiet")

			-- Case 7 (R5): 2 parts in neighbouring frames (16 ms), closed 30 ms after the second one -> partial, under the 0.1 s minimum.
			recorded, historyRecorded, markedFull, markedDay, setFullDay, finished = {}, {}, 0, 0, 0, {}
			ResetStore()
			Scanner.ResetForTests()
			Gate.ResetForTests()
			Gate.SetStateForTests(true, false)
			Agio.ClearLog()
			AssertTrue(Scanner.StartFullScan(), "neighbouring-frames scan started")
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.016)
			Scanner.HandleReplicateListForTests()
			clock.Advance(0.03)
			onClose()
			clock.Advance(1.0)
			AssertEq(finished[1].outcome, "cancelled", "R5: a list cut 30 ms after a part is not complete")
			AssertEq(markedFull, 0, "R5: HouseLatest.MarkFullScan is not called for a cut list")
			AssertEq(markedDay, 0, "R5: UsualPrice.MarkScanDay is not called for a cut list")
			AssertTrue((recorded["i:2589"] or historyRecorded["i:2589"]) ~= nil, "R5: the prices read are kept")
		end)

		if unsub then unsub() end
		if Agio.AH then
			Agio.AH.GetOpenHouseKey = savedHouseGet
		end
		if Agio.HouseLatest then
			Agio.HouseLatest.MarkFullScan = savedMarkFull
			Agio.HouseLatest.RecordFor = savedRecordFor
		end
		if Agio.UsualPrice then
			Agio.UsualPrice.MarkScanDay = savedMarkDay
		end
		if Agio.PriceLatest then
			Agio.PriceLatest.SetFullScanDay = savedSetDay
		end
		if Agio.History365 then
			Agio.History365.RecordScan = savedHistoryRecord
		end
		_G.C_AuctionHouse = savedAH
		clock.Restore()
		if not okAll then
			error(errAll, 0)
		end
	end)

	Test("FullScanReady: off, on, AH open, combat then out, reload, too late, replaced", function()
		local clock = MakeClock(1700005000, 10000)
		local savedCombat = _G.InCombatLockdown
		local savedNotify = Agio.Kit and Agio.Kit.Notify
		local savedCfgGet = Agio.Config.Get
		local combat = false
		local noticeOn = false
		local toasts = {}

		_G.InCombatLockdown = function() return combat end
		Agio.Kit.Notify = function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
		Agio.Config.Get = function(key)
			if key == "fullScanReadyNotice" then return noticeOn end
			return savedCfgGet(key)
		end

		local function ResetReady()
			Ready.ResetForTests()
			Agio.db.fullScanReadyAt = nil
			toasts = {}
			combat = false
			Gate.SetStateForTests(false, false)
			Agio.ClearLog()
		end

		-- Off
		ResetReady()
		noticeOn = false
		Ready.Arm(clock.NowSec() + 10)
		clock.Advance(10)
		AssertEq(#toasts, 0, "no toast when preference is off")
		AssertEq(Agio.db.fullScanReadyAt, nil, "stamp cleared when off")
		AssertEq(LastLog("fullscan.ready").data.shown, false, "logged not shown")

		-- On
		ResetReady()
		noticeOn = true
		Ready.Arm(clock.NowSec() + 10)
		clock.Advance(10)
		AssertEq(#toasts, 1, "toast shown when on")
		AssertEq(toasts[1].kind, "info", "toast kind is info")
		AssertEq(Agio.db.fullScanReadyAt, nil, "stamp cleared after toast")
		AssertEq(LastLog("fullscan.ready").data.shown, true, "logged shown")

		-- AH open
		ResetReady()
		noticeOn = true
		Gate.SetStateForTests(true, false)
		Ready.Arm(clock.NowSec() + 10)
		clock.Advance(10)
		AssertEq(#toasts, 0, "no toast while AH is open")
		AssertEq(Agio.db.fullScanReadyAt, nil, "stamp cleared when AH open")

		-- Combat then out (stamp kept until out)
		ResetReady()
		noticeOn = true
		combat = true
		local target = clock.NowSec() + 10
		Ready.Arm(target)
		clock.Advance(10)
		AssertEq(#toasts, 0, "no toast in combat")
		AssertEq(Agio.db.fullScanReadyAt, target, "stamp kept during combat")
		combat = false
		Agio.Events.FireWoWEventForTests("PLAYER_REGEN_ENABLED")
		AssertEq(#toasts, 1, "toast shown once combat ends")
		AssertEq(Agio.db.fullScanReadyAt, nil, "stamp cleared after combat toast")

		-- Reload: PLAYER_ENTERING_WORLD re-arms from stored stamp
		ResetReady()
		noticeOn = true
		Agio.db.fullScanReadyAt = clock.NowSec() + 20
		Agio.Events.FireWoWEventForTests("PLAYER_ENTERING_WORLD")
		clock.Advance(20)
		AssertEq(#toasts, 1, "toast shown after reload re-arm")

		-- Too late (> 900 s)
		ResetReady()
		noticeOn = true
		Ready.Arm(clock.NowSec() - 901)
		clock.RunDue()
		AssertEq(#toasts, 0, "no toast when > 900 s late")
		AssertEq(Agio.db.fullScanReadyAt, nil, "stale stamp cleared")

		-- Replaced: newer Arm cancels older timer
		ResetReady()
		noticeOn = true
		Ready.Arm(clock.NowSec() + 10)
		Ready.Arm(clock.NowSec() + 30)
		clock.Advance(10)
		AssertEq(#toasts, 0, "older timer cancelled by newer Arm")
		clock.Advance(20)
		AssertEq(#toasts, 1, "newer timer fires")

		_G.InCombatLockdown = savedCombat
		Agio.Kit.Notify = savedNotify
		Agio.Config.Get = savedCfgGet
		clock.Restore()
	end)

	Test("PriceNotice: coalesced per house and source, safe without EventRegistry, listener error isolated", function()
		local clock = MakeClock(1700006000, 10000)
		local savedReg = _G.EventRegistry
		local emitted = {}
		PriceNotice.ResetForTests()

		-- Without EventRegistry: nothing fails or fires
		_G.EventRegistry = nil
		Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = "horde", source = "fullscan" })
		clock.Advance(2)
		AssertEq(#emitted, 0, "nothing emitted without EventRegistry")

		-- With EventRegistry: coalesce same house+source, separate two houses
		_G.EventRegistry = {
			TriggerEvent = function(_, ev, house, source)
				emitted[#emitted + 1] = { ev = ev, house = house, source = source }
				if house == "alliance" then
					error("boom from other addon")
				end
			end,
		}
		Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = "horde", source = "search" })
		clock.Advance(0.5)
		Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = "horde", source = "search" })
		Agio.Events.Emit("HOUSE_PRICES_UPDATED", { house = "alliance", source = "browse" })
		clock.Advance(0.6)
		-- Only 0.6 s passed since last horde event -> not fired yet
		AssertEq(#emitted, 0, "coalesced waits 1 s after last event")
		clock.Advance(0.5)
		AssertEq(#emitted, 2, "one notice per house+source pair")
		AssertEq(emitted[1].ev, "Agio.PricesUpdated", "event name matches")
		AssertEq(emitted[1].house, "horde", "horde emitted")
		AssertEq(emitted[1].source, "search", "search emitted")
		AssertEq(emitted[2].house, "alliance", "alliance emitted (error isolated by SafeCall)")

		_G.EventRegistry = savedReg
		clock.Restore()
	end)
end
