-- Offline tests of the post-login prewarm: the step runner (Agio.Prewarm.Run) and the spread item-data requests
-- (Agio.ItemInfo.RequestSpread). The client's timer, combat state and item requests are stand-ins, restored afterwards.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/prewarm.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Prewarm = Agio.Prewarm
	local ItemInfo = Agio.ItemInfo

	-- Runs fn with a queueing C_Timer and a switchable combat state. `client.queue` is drained by the test.
	local function WithClient(fn)
		local realTimer, realCombat = _G.C_Timer, _G.InCombatLockdown
		local client = { queue = {}, combat = false }
		_G.C_Timer = { After = function(_, cb) client.queue[#client.queue + 1] = cb end }
		_G.InCombatLockdown = function() return client.combat end
		local ok, err = pcall(fn, client)
		_G.C_Timer, _G.InCombatLockdown = realTimer, realCombat
		if not ok then
			error(err, 0)
		end
	end

	-- Runs the next queued callback (one frame). Returns false when nothing is queued.
	local function Tick(client)
		local cb = table.remove(client.queue, 1)
		if not cb then
			return false
		end
		cb()
		return true
	end

	local function Drain(client)
		local n = 0
		while Tick(client) do
			n = n + 1
			if n > 100 then
				error("the queue does not empty")
			end
		end
		return n
	end

	-- Runs fn with no client timer (offline tools): everything runs at once.
	local function WithoutTimer(fn)
		local realTimer = _G.C_Timer
		_G.C_Timer = nil
		local ok, err = pcall(fn)
		_G.C_Timer = realTimer
		if not ok then
			error(err, 0)
		end
	end

	-- ---------------------------------------------------------------- step runner
	Test("Prewarm: steps run in order, one per frame, and onDone runs after the last one", function()
		WithClient(function(client)
			local order, finishB, onDone = {}, nil, false
			Prewarm.Run({
				{ name = "a", run = function(done)
					order[#order + 1] = "a"
					done()
				end },
				{ name = "b", run = function(done)
					order[#order + 1] = "b"
					finishB = done -- finishes later, like a chunked build
				end },
				{ name = "c", run = function(done)
					order[#order + 1] = "c"
					done()
				end },
			}, function()
				onDone = true
			end)
			AssertEq(table.concat(order, ","), "a", "the first step runs at once")
			AssertEq(#client.queue, 1, "the next step waits for the next frame")
			Drain(client)
			AssertEq(table.concat(order, ","), "a,b", "b runs and waits for its done")
			AssertEq(#client.queue, 0, "so nothing is queued while b is unfinished")
			AssertEq(onDone, false, "and the prewarm is not finished")
			finishB()
			Drain(client)
			AssertEq(table.concat(order, ","), "a,b,c", "c runs after b finished")
			AssertEq(onDone, true, "onDone runs after the last step")
		end)
	end)

	Test("Prewarm: a failing step is logged and the next step still runs; a second done is ignored", function()
		WithoutTimer(function()
			local order, finished = {}, false
			Prewarm.Run({
				{ name = "bad", run = function()
					error("boom")
				end },
				{ name = "twice", run = function(done)
					order[#order + 1] = "twice"
					done()
					done()
				end },
				{ name = "last", run = function(done)
					order[#order + 1] = "last"
					done()
				end },
			}, function()
				finished = true
			end)
			AssertEq(table.concat(order, ","), "twice,last", "the steps after a failure run, each once")
			AssertEq(finished, true, "the prewarm finishes")
		end)
	end)

	Test("Prewarm: without the client's timer the steps run at once", function()
		WithoutTimer(function()
			local ran = 0
			Prewarm.Run({
				{ name = "x", run = function(done)
					ran = ran + 1
					done()
				end },
				{ name = "y", run = function(done)
					ran = ran + 1
					done()
				end },
			})
			AssertEq(ran, 2, "both ran before Run returned")
		end)
	end)

	Test("Prewarm: in combat the steps wait and resume when combat ends", function()
		WithClient(function(client)
			local ran = false
			client.combat = true
			Prewarm.Run({
				{ name = "gated", run = function(done)
					ran = true
					done()
				end },
			})
			AssertTrue(Tick(client), "the first attempt is queued")
			AssertEq(ran, false, "the step does not run in combat")
			AssertTrue(Tick(client), "the attempt is queued again")
			AssertEq(ran, false, "still in combat")
			client.combat = false
			Drain(client)
			AssertEq(ran, true, "the step runs once combat ends")
		end)
	end)

	-- ---------------------------------------------------------------- spread item-data requests
	Test("ItemInfo.RequestSpread: three ids per tick, each id requested once, onDone after the last one", function()
		local realItem = _G.C_Item
		local requested = {}
		_G.C_Item = { RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end }
		ItemInfo.ResetForTests()
		local ok, err = pcall(function()
			WithClient(function(client)
				local done = false
				ItemInfo.RequestSpread({ 1001, 1002, 1003, 1004, 1005, 1006, 1007, 1002 }, function()
					done = true
				end)
				AssertEq(#requested, 3, "the first tick requests three ids")
				Drain(client)
				AssertEq(#requested, 7, "seven distinct ids in all, the repeated one is not requested again")
				AssertEq(requested[7], 1007, "in list order")
				AssertEq(done, true, "onDone runs once the list is done")
			end)
		end)
		_G.C_Item = realItem
		ItemInfo.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)

	Test("ItemInfo.RequestSpread: without the client's timer every id is requested at once", function()
		local realItem = _G.C_Item
		local requested = {}
		_G.C_Item = { RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end }
		ItemInfo.ResetForTests()
		local ok, err = pcall(function()
			WithoutTimer(function()
				local done = false
				ItemInfo.RequestSpread({ 2001, 2002, 2003, 2004 }, function()
					done = true
				end)
				AssertEq(#requested, 4, "all four requested before the call returns")
				AssertEq(done, true, "and onDone ran")
			end)
		end)
		_G.C_Item = realItem
		ItemInfo.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)
end
