-- Offline tests for #219: Agio.AH.Gate wait reason, stuck-throttle single recovery after 8 s,
-- and player search priority ahead of background refreshes.
return function(Test, AssertEq, AssertTrue)
	local Gate = _G.Agio.AH.Gate
	local Api = _G.Agio.AH.Api
	local Refusal = _G.Agio.Enums.PurchaseRefusal

	local function WithClock(startTime, fn)
		local origGetTime = _G.GetTime
		local origTimer = _G.C_Timer
		local origReady = Api.IsMessageSystemReady
		local now = startTime
		local timers = {}
		_G.GetTime = function() return now end
		_G.C_Timer = {
			After = function(sec, cb)
				timers[#timers + 1] = { at = now + sec, cb = cb, done = false }
			end,
		}
		local function Advance(sec)
			local target = now + sec
			while true do
				local nextIdx, nextAt = nil, nil
				for i = 1, #timers do
					local t = timers[i]
					if not t.done and t.at <= target and (nextAt == nil or t.at < nextAt) then
						nextIdx, nextAt = i, t.at
					end
				end
				if not nextIdx then
					break
				end
				now = nextAt
				timers[nextIdx].done = true
				timers[nextIdx].cb()
			end
			now = target
		end
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		local ok, err = pcall(fn, function() return now end, Advance)
		Gate.ResetForTests()
		Gate.SetStateForTests(false, false)
		_G.GetTime = origGetTime
		_G.C_Timer = origTimer
		Api.IsMessageSystemReady = origReady
		if not ok then
			error(err, 0)
		end
	end

	Test("AuctionGate (#219): WaitReason reports busy, throttled and nil", function()
		WithClock(100, function()
			Api.IsMessageSystemReady = function() return true end
			AssertEq(Gate.WaitReason(), nil, "ready and not busy")
			Gate.SetStateForTests(true, true)
			AssertEq(Gate.WaitReason(), Refusal.BUSY, "busy flag set")
			Gate.SetStateForTests(true, false)
			Api.IsMessageSystemReady = function() return false end
			AssertEq(Gate.WaitReason(), Refusal.THROTTLED, "message system not ready")
		end)
	end)

	Test("AuctionGate (#219): stuck throttle for more than 8 s tries waiting request once", function()
		WithClock(100, function(_, Advance)
			Api.IsMessageSystemReady = function() return false end
			AssertEq(Gate.WaitReason(), Refusal.THROTTLED, "records throttledSince at t=100")
			AssertTrue(not Gate.IsThrottledStuck(), "not stuck at t=100")

			-- Client stays throttled for 3 s before the request is parked, so at t=108.5 the throttle is > 8 s
			-- while the request itself is still within its own 8 s park window.
			Advance(3.0)
			local sentCount = 0
			Gate.ParkUser("search", Refusal.THROTTLED, function()
				local ok, reason = Gate.CanSend("search")
				if ok then
					sentCount = sentCount + 1
				end
				return ok, reason
			end)

			Advance(4.5)
			AssertEq(sentCount, 0, "still waiting before 8 s of continuous throttle")
			Advance(1.5)
			AssertEq(sentCount, 1, "tried once after > 8 s of continuous throttle")
			Advance(3.0)
			AssertEq(sentCount, 1, "never tries more than once while stuck")
		end)
	end)

	Test("AuctionGate (#219): readiness clears stuck state for future stalls", function()
		WithClock(200, function(_, Advance)
			local ready = false
			Api.IsMessageSystemReady = function() return ready end
			AssertEq(Gate.WaitReason(), Refusal.THROTTLED, "first stall starts")
			Advance(8.5)
			AssertTrue(Gate.IsThrottledStuck(), "stuck after 8.5 s")
			ready = true
			AssertEq(Gate.WaitReason(), nil, "ready clears stall")
			AssertTrue(not Gate.IsThrottledStuck(), "stuck cleared when ready")
			ready = false
			AssertEq(Gate.WaitReason(), Refusal.THROTTLED, "new stall starts fresh")
			AssertTrue(not Gate.IsThrottledStuck(), "new stall is not stuck yet")
		end)
	end)

	Test("AuctionGate (#219): player search keeps priority ahead of background refresh", function()
		WithClock(300, function()
			Api.IsMessageSystemReady = function() return true end
			Gate.ParkUser("search", Refusal.THROTTLED, function() return false, Refusal.THROTTLED end)
			local ok, reason = Gate.CanSend("refresh")
			AssertTrue(not ok, "background refresh yields while a player search waits")
			AssertEq(reason, Refusal.BUSY, "refresh refused as busy while player waits")
		end)
	end)

	Test("AuctionGate (#219): click as first observer of stuck throttle still retries once at 8 s", function()
		WithClock(400, function(_, Advance)
			Api.IsMessageSystemReady = function() return false end
			-- Nobody called WaitReason/IsReadyToSend before the player clicks.
			local ok, reason = Gate.CanSend("search")
			AssertTrue(not ok, "initial click is refused while throttled")
			AssertEq(reason, Refusal.THROTTLED, "initial refusal is throttled")

			local sentCount = 0
			local droppedTimeout = false
			Gate.ParkUser("search", reason, function()
				local retryOk, retryReason = Gate.CanSend("search")
				if retryOk then
					sentCount = sentCount + 1
				end
				return retryOk, retryReason
			end, {
				onDrop = function(_, info)
					if info and info.timeout then
						droppedTimeout = true
					end
				end,
			})

			Advance(7.75)
			AssertEq(sentCount, 0, "still waiting before 8 s")
			Advance(0.5)
			AssertEq(sentCount, 1, "tried once when the click was the first observer of the throttle")
			AssertTrue(not droppedTimeout, "not dropped with timeout when the single retry succeeded")
			Advance(3.0)
			AssertEq(sentCount, 1, "never tries a second time while stuck")
		end)
	end)

	Test("AuctionGate (#219): refused stuck retry still expires and never retries a second time", function()
		WithClock(500, function(_, Advance)
			Api.IsMessageSystemReady = function() return false end
			local _, reason = Gate.CanSend("search")
			local tries = 0
			local droppedTimeout = false
			Gate.ParkUser("search", reason, function()
				tries = tries + 1
				return false, Refusal.THROTTLED
			end, {
				onDrop = function(_, info)
					droppedTimeout = info ~= nil and info.timeout == true
				end,
			})
			Advance(8.5)
			AssertEq(tries, 1, "single retry attempted at 8 s")
			AssertTrue(droppedTimeout, "still expires after the refused retry")
			Advance(10.0)
			AssertEq(tries, 1, "never retries a second time")
		end)
	end)
end
