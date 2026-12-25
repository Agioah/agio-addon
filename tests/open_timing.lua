-- Offline tests of the opening measure (Agio/Core/OpenTiming.lua, #269, #71) and of its line in the error report.
return function(Test, AssertEq, AssertTrue, ioOpen)
	local Agio = _G.Agio
	local Timing = Agio.OpenTiming

	-- Runs fn with a fixed profiler clock; advance(ms) moves it. Restores the clock and the measure after.
	local function WithClock(fn)
		local savedClock = _G.debugprofilestop
		local now = 100
		_G.debugprofilestop = function() return now end
		Timing.ResetForTests()
		local ok, err = pcall(fn, function(ms) now = now + ms end)
		_G.debugprofilestop = savedClock
		Timing.ResetForTests()
		if not ok then error(err, 0) end
	end

	-- Runs fn with a fake client frame for the watch and a collector that answers the given KB readings in turn (the last one
	-- repeats). The frame keeps the OnUpdate its SetScript gives it, so a test runs the frames by hand.
	local function WithWatchFrame(memoryKB, fn)
		local savedCreate, savedCollect = _G.CreateFrame, _G.collectgarbage
		local frame = {}
		function frame.SetScript(_, name, handler)
			if name == "OnUpdate" then frame.script = handler end
		end
		_G.CreateFrame = function() return frame end
		local reading = 0
		_G.collectgarbage = function(option)
			if option ~= "count" then return 0 end
			reading = reading + 1
			return memoryKB[math.min(reading, #memoryKB)]
		end
		local ok, err = pcall(fn, frame)
		_G.CreateFrame, _G.collectgarbage = savedCreate, savedCollect
		if not ok then error(err, 0) end
	end

	-- Captures the lines Agio.Log receives while fn runs.
	local function Capture(fn)
		local savedLog, calls = Agio.Log, {}
		Agio.Log = function(level, _, evt, _, data)
			calls[#calls + 1] = { level = level, evt = evt, data = data }
		end
		local ok, err = pcall(fn)
		Agio.Log = savedLog
		if not ok then error(err, 0) end
		return calls
	end

	-- Runs the watch to its end: frame i lasts slow[i] seconds, the others 16 ms.
	local function RunFrames(frame, slow)
		local count = 0
		while frame.script do
			count = count + 1
			assert(count < 1000, "the watch does not end")
			frame.script(frame, slow[count] or 0.016)
		end
		return count
	end

	-- One opening of the route with stepMs of Agio's own work, then its watch with the given frames.
	local function RunOpening(route, stepMs, slow)
		local measure
		local calls = Capture(function()
			WithClock(function(advance)
				WithWatchFrame({ 100, 150 }, function(frame)
					Timing.Begin(route)
					advance(stepMs)
					Timing.Mark("house")
					Timing.Finish()
					measure = Timing.Last()
					RunFrames(frame, slow or {})
				end)
			end)
		end)
		return calls, measure
	end

	Test("Opening measure: each step gets the time since the mark before it", function()
		WithClock(function(advance)
			Timing.Mark("stray")
			AssertEq(Timing.Last(), nil, "a mark before an opening is ignored")
			Timing.Begin()
			advance(3)
			Timing.Mark("house")
			advance(12.4)
			Timing.Mark("window")
			AssertEq(Timing.StepsText(Timing.Last()), "house 3, window 12", "the steps in order")
			AssertEq(math.floor(Timing.Last().total + 0.5), 15, "the total")
		end)
	end)

	Test("Opening measure: the slowest frame of the watch is kept with its moment, and the watch ends", function()
		WithClock(function()
			Timing.Begin()
			AssertEq(Timing.CountFrame(0.016, 0), false, "a normal frame")
			AssertEq(Timing.CountFrame(0.180, 0.5), false, "a slow one")
			AssertEq(Timing.CountFrame(0.016, Timing.WATCH_SEC), true, "the watch is over")
			AssertEq(math.floor(Timing.Last().slowestMs + 0.5), 180, "the slowest frame")
			AssertEq(Timing.Last().slowestAtSec, 0.5, "and when it was")
		end)
	end)

	Test("Opening measure: the error report has the line only after an opening", function()
		WithClock(function(advance)
			AssertTrue(not Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), {}):find("Auction House opening", 1, true), "no opening, no line")
			Timing.Begin()
			advance(7)
			Timing.Mark("house")
			Timing.CountFrame(0.050, 0.2)
			local text = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), {})
			AssertTrue(text:find("Auction House opening: 7 ms (house 7); slowest frame 50 ms at 0.2 s", 1, true) ~= nil, text)
		end)
	end)

	Test("Opening measure: the error report has the line for the browse route too", function()
		WithClock(function(advance)
			Timing.Begin("browse")
			advance(9)
			Timing.Mark("window")
			Timing.Finish()
			local text = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), {})
			AssertTrue(text:find("Auction House opening: 9 ms (window 9)", 1, true) ~= nil, text)
			AssertEq(Timing.Last().route, "browse", "the route of the measure")
		end)
	end)

	Test("Opening measure: a ranking step ends on its time budget although GetTime stands still inside a frame", function()
		local handle = assert(ioOpen("Agio/Core/PriceEngine.lua", "rb"))
		local source = handle:read("*a")
		handle:close()
		AssertTrue(source:find("maxSec and BudgetClock() - chunkStarted", 1, true) ~= nil, "the budget reads the profiler clock")
	end)

	Test("Opening measure: the route is the auctioneer unless it says browse, and the memory is read before and after", function()
		WithWatchFrame({ 100, 150 }, function()
			WithClock(function(advance)
				Timing.Begin()
				AssertEq(Timing.Last().route, "auctioneer", "the default route")
				advance(4)
				Timing.Mark("house")
				Timing.Finish()
				AssertEq(Timing.Last().memBeforeKB, 100, "the memory before the opening")
				AssertEq(Timing.Last().memAfterKB, 150, "the memory after the opening")
				AssertEq(Timing.Last().open, false, "the opening is over, the watch runs")
			end)
		end)
		WithWatchFrame({ 80 }, function()
			WithClock(function()
				Timing.Begin("browse")
				AssertEq(Timing.Last().route, "browse", "the browse route")
			end)
		end)
	end)

	Test("Opening measure: an opening under the thresholds is logged at info, once", function()
		local calls, measure = RunOpening("auctioneer", 40, {})
		AssertEq(#calls, 1, "one line per opening")
		AssertEq(calls[1].level, "info", "40 ms of steps and no slow frame is info")
		AssertEq(calls[1].evt, "open.timing", "the event")
		AssertEq(calls[1].data.route, "auctioneer", "the route in the line")
		AssertEq(calls[1].data.frames, measure.frames, "the frames counted")
		AssertEq(calls[1].data.slowFrames, 0, "no slow frame")
		AssertTrue(calls[1].data.steps:find("house 40", 1, true) ~= nil, "the steps in the line")
	end)

	Test("Opening measure: the steps over 50 ms make the line a warning, and 50 ms exactly does not", function()
		local calls = RunOpening("auctioneer", 51, {})
		AssertEq(calls[1].level, "warn", "51 ms of Agio's steps is a warning")
		calls = RunOpening("auctioneer", 50, {})
		AssertEq(calls[1].level, "info", "50 ms is not over the limit")
	end)

	Test("Opening measure: a frame over 100 ms makes the line a warning, a frame of 90 ms does not", function()
		local calls = RunOpening("browse", 10, { 0.120 })
		AssertEq(calls[1].level, "warn", "a frame of 120 ms is a warning")
		AssertEq(calls[1].data.slowestMs, 120, "the slowest frame in the line")
		calls = RunOpening("browse", 10, { 0.090 })
		AssertEq(calls[1].level, "info", "a frame of 90 ms is not a warning")
		AssertEq(calls[1].data.slowFrames, 1, "but it is a slow frame (over 50 ms)")
	end)

	Test("Opening measure: the watch keeps the memory drop of the slowest frame, a collection pause", function()
		local measure
		local calls = Capture(function()
			WithClock(function()
				WithWatchFrame({ 100, 150, 150, 60 }, function(frame)
					Timing.Begin("browse")
					Timing.Finish()
					measure = Timing.Last()
					-- Frame 1 is normal; frame 2 is slow and the client gave back 90 KB in it; frame 3 is over 50 ms.
					RunFrames(frame, { 0.016, 0.120, 0.060 })
				end)
			end)
		end)
		AssertEq(measure.slowestDropKB, 90, "the memory drop of the slowest frame")
		AssertEq(measure.slowestAtSec, 0.016, "the moment of the slowest frame")
		AssertEq(measure.slowFrames, 2, "the frames over 50 ms")
		AssertEq(measure.frames, 179, "the frames of the watch (3 s: three long frames, then 16 ms ones)")
		AssertEq(#calls, 1, "one line for the opening")
		AssertEq(calls[1].data.slowestDropKB, 90, "the drop in the line")
		AssertEq(calls[1].data.memBeforeKB, 100, "the memory before in the line")
	end)

	Test("Opening measure: the line is written once the watch ends, and the watch of the opening is not counted twice", function()
		local browse
		local calls = Capture(function()
			WithClock(function(advance)
				WithWatchFrame({ 100, 150 }, function(frame)
					-- The browse opening: its watch runs, then the Auction House opens while the window browses.
					Timing.Begin("browse")
					advance(20)
					Timing.Mark("build")
					Timing.Finish()
					browse = Timing.Last()
					AssertTrue(frame.script ~= nil, "the browse watch runs")
					Timing.Begin("auctioneer")
					AssertTrue(frame.script == nil, "the browse watch stops when the next opening begins")
					advance(8)
					Timing.Mark("house")
					Timing.Finish()
					RunFrames(frame, {})
					-- Logging a finished measure again writes nothing.
					Timing.Log(browse)
					Timing.Log(Timing.Last())
				end)
			end)
		end)
		AssertEq(#calls, 2, "one line per opening, the browse one and the auctioneer one")
		AssertEq(calls[1].data.route, "browse", "the browse line first")
		AssertEq(calls[1].data.stepsMs, 20, "the browse steps")
		AssertEq(calls[2].data.route, "auctioneer", "then the auctioneer line")
		AssertEq(calls[2].data.stepsMs, 8, "the auctioneer steps only, nothing of the browse")
	end)

	Test("Opening measure: without the client's frames the opening is logged at once", function()
		local savedCreate = _G.CreateFrame
		_G.CreateFrame = nil
		local calls = Capture(function()
			WithClock(function(advance)
				Timing.Begin("browse")
				advance(12)
				Timing.Mark("build")
				Timing.Finish()
			end)
		end)
		_G.CreateFrame = savedCreate
		AssertEq(#calls, 1, "logged at the end of the opening")
		AssertEq(calls[1].level, "info", "12 ms is info")
	end)

	Test("Opening measure: the step that gave back memory is named in the line (a collection pause shows there)", function()
		local calls, measure
		calls = Capture(function()
			WithClock(function(advance)
				-- Readings: the start 100, the end of step a 100, the end of step b 60 (40 KB given back in b), the finish 60.
				WithWatchFrame({ 100, 100, 60, 60 }, function(frame)
					Timing.Begin("auctioneer")
					advance(3)
					Timing.Mark("a")
					advance(4)
					Timing.Mark("b")
					Timing.Finish()
					measure = Timing.Last()
					RunFrames(frame, {})
				end)
			end)
		end)
		AssertEq(measure.steps[1].dropKB, 0, "step a gave back nothing")
		AssertEq(measure.steps[2].dropKB, 40, "step b gave back 40 KB")
		AssertEq(#calls, 1, "one line")
		AssertEq(calls[1].data.collectedIn, "b", "the step named in the line")
		AssertEq(calls[1].data.collectedKB, 40, "and the memory it gave back")
	end)

	-- Selections (a click on an item row): the steps in order, the slowest of the session, a warn for a slow click (rate-limited),
	-- nothing for a normal one, the nested click, and the report line in es and en.
	local function WithGetTime(now, fn)
		local saved = _G.GetTime
		_G.GetTime = function() return now.sec end
		local ok, err = pcall(fn)
		_G.GetTime = saved
		if not ok then error(err, 0) end
	end

	Test("Selection measure: the steps are timed in order and the click is the slowest of the session", function()
		WithClock(function(advance)
			local now = { sec = 0 }
			WithGetTime(now, function()
				AssertEq(Timing.BeginSelection("buy"), true, "a click starts a measure")
				advance(3)
				Timing.MarkSelection(1)
				advance(5)
				Timing.MarkSelection(2)
				AssertEq(Timing.FinishSelection(), 8, "the click's milliseconds")
				local slow = Timing.Slowest()
				AssertEq(slow.ms, 8, "the slowest click of the session")
				AssertEq(slow.route, "buy", "its route")
				AssertEq(slow.steps, "offers 3, history 5, search 0, list 0, rows 0, chart 0, event 0", "its steps in order")
			end)
		end)
	end)

	Test("Selection measure: a click inside a click is part of the outer one; a finish without a start does nothing", function()
		WithClock(function(advance)
			AssertEq(Timing.FinishSelection(), nil, "no click, nothing to finish")
			AssertEq(Timing.BeginSelection("browse"), true, "the outer click")
			advance(2)
			AssertEq(Timing.BeginSelection("lists"), false, "the inner click is not measured on its own")
			Timing.MarkSelection(1)
			AssertEq(Timing.FinishSelection(), 2, "one measure, the outer one")
			AssertEq(Timing.Slowest().route, "browse", "the outer route is kept")
		end)
	end)

	Test("Selection measure: a slow click is logged at warn once in 10 s; a normal click logs nothing", function()
		local now = { sec = 100 }
		local calls = Capture(function()
			WithClock(function(advance)
				WithGetTime(now, function()
					Timing.BeginSelection("buy")
					advance(60)
					Timing.MarkSelection(4)
					Timing.FinishSelection()
					now.sec = 105
					Timing.BeginSelection("buy")
					advance(70)
					Timing.FinishSelection()
					now.sec = 111
					Timing.BeginSelection("browse")
					advance(20)
					Timing.FinishSelection()
					now.sec = 112
					Timing.BeginSelection("browse")
					advance(90)
					Timing.FinishSelection()
				end)
			end)
		end)
		AssertEq(#calls, 2, "the first slow click, and the first one after the 10 s gap (not the 5 s one, not the normal one)")
		AssertEq(calls[1].level, "warn", "a slow click is a warning")
		AssertEq(calls[1].evt, "select.slow", "the event")
		AssertEq(calls[1].data.route, "buy", "the route in the line")
		AssertEq(calls[1].data.stepsMs, 60, "the milliseconds in the line")
		AssertEq(calls[2].data.route, "browse", "the second line is the 112 s click")
	end)

	Test("Selection measure: the report has the slowest selection of the session, in the labels given", function()
		WithWatchFrame({ 100 }, function()
		WithClock(function(advance)
			local now = { sec = 0 }
			WithGetTime(now, function()
				Timing.BeginSelection("lists")
				advance(12)
				Timing.MarkSelection(5)
				Timing.FinishSelection()
			end)
			local es = { selection = "Selección más lenta de la sesión: %d ms en %s (%s); memoria liberada: %d KB",
				routes = { lists = "Listas de compra" } }
			local en = { selection = "Slowest selection of the session: %d ms in %s (%s); memory freed: %d KB",
				routes = { lists = "Buy lists" } }
			local textEs = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), es)
			local textEn = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), en)
			AssertTrue(textEs:find("Selección más lenta de la sesión: 12 ms en Listas de compra (offers 0, history 0, search 0, list 0, rows 12, chart 0, event 0); memoria liberada: 0 KB", 1, true) ~= nil, textEs)
			AssertTrue(textEn:find("Slowest selection of the session: 12 ms in Buy lists", 1, true) ~= nil, textEn)
		end)
		end)
	end)
end
