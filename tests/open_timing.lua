-- Offline tests of the opening measure (Agio/Core/OpenTiming.lua, #269, #71) and of its line in the error report.
return function(Test, AssertEq, AssertTrue, ioOpen)
	local Agio = _G.Agio
	local Timing = Agio.OpenTiming

	-- Debug mode (the debugLogEnabled preference, Agio.LogDebugOn) is the only switch of the measures: it is on inside the
	-- helpers below and restored after them. A test of the off state sets it itself.
	-- The preference is written to the saved table: Config.Set would write its own log line into the capture of a test. The
	-- measure reads the preference at each call, so no event is needed.
	local function SetDebug(on)
		Agio.db.debugLogEnabled = on == true
	end
	local function WithDebug(on, fn)
		local saved = Agio.Config.Get("debugLogEnabled") == true
		SetDebug(on)
		local ok, err = pcall(fn)
		SetDebug(saved)
		if not ok then error(err, 0) end
	end
	if not Agio.db then
		Agio.Config.Init()
	end

	-- Runs fn with a fixed profiler clock; advance(ms) moves it. Restores the clock and the measure after. The client's frames
	-- are off inside (a click is then closed at once); a test that watches the frames uses WithSelectionFrame inside.
	local function WithClock(fn)
		WithDebug(true, function()
			local savedClock, savedCreate = _G.debugprofilestop, _G.CreateFrame
			local now = 100
			_G.debugprofilestop = function() return now end
			_G.CreateFrame = nil
			Timing.ResetForTests()
			local ok, err = pcall(fn, function(ms) now = now + ms end)
			_G.debugprofilestop = savedClock
			_G.CreateFrame = savedCreate
			Timing.ResetForTests()
			if not ok then error(err, 0) end
		end)
	end

	-- Runs fn with a fake client frame for the watch of a click (its OnUpdate is kept, so a test runs the frames by hand). The
	-- memory reading is fixed: the real one falls whenever Lua collects, which depends on the tests that ran before.
	local function WithSelectionFrame(fn)
		WithDebug(true, function()
			local savedCreate, savedCollect = _G.CreateFrame, _G.collectgarbage
			_G.collectgarbage = function() return 100 end
			local frame = { scripts = {} }
			function frame.SetScript(self, name, handler)
				self.scripts[name] = handler
			end
			_G.CreateFrame = function() return frame end
			local ok, err = pcall(fn, frame)
			_G.CreateFrame, _G.collectgarbage = savedCreate, savedCollect
			if not ok then error(err, 0) end
		end)
	end

	-- Runs the frames of a click's watch until it ends: frame i lasts slow[i] seconds, the others 16 ms. Returns the frame count.
	local function RunSelectionFrames(frame, slow)
		local count = 0
		while frame.scripts.OnUpdate do
			count = count + 1
			assert(count < 1000, "the watch does not end")
			frame.scripts.OnUpdate(frame, slow[count] or 0.016)
		end
		return count
	end

	-- A listener of a search answer that costs the time the test sets (nil: no cost). It is registered once for the file.
	local answerWork = { advance = nil }
	Agio.Events.RegisterWoWEvent("ITEM_SEARCH_RESULTS_UPDATED", function()
		if answerWork.advance then
			answerWork.advance(30)
		end
	end)

	-- Runs fn with a fake client frame for the watch and a collector that answers the given KB readings in turn (the last one
	-- repeats). The frame keeps the OnUpdate its SetScript gives it, so a test runs the frames by hand.
	local function WithWatchFrame(memoryKB, fn)
		WithDebug(true, function()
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
		end)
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
			-- One frame: the client's GetTime does not move inside it.
			WithGetTime({ sec = 100 }, function()
				AssertEq(Timing.FinishSelection(), nil, "no click, nothing to finish")
				AssertEq(Timing.BeginSelection("browse"), true, "the outer click")
				advance(2)
				AssertEq(Timing.BeginSelection("lists"), false, "the inner click is not measured on its own")
				Timing.MarkSelection(1)
				AssertEq(Timing.FinishSelection(), 2, "one measure, the outer one")
				AssertEq(Timing.Slowest().route, "browse", "the outer route is kept")
			end)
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
		AssertEq(calls[1].data.clickMs, 60, "the click's milliseconds in the line")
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
			local es = { selection = "Selección más lenta de la sesión: %d ms (clic %d ms, respuesta %d ms, fotograma más lento %d ms a los %.1f s). Ruta: %s. Pasos: %s. Memoria liberada en el peor paso: %d KB",
				routes = { lists = "Listas de compra" } }
			local en = { selection = "Slowest selection of the session: %d ms (click %d ms, answer %d ms, slowest frame %d ms at %.1f s). Route: %s. Steps: %s. Memory freed in the worst step: %d KB",
				routes = { lists = "Buy lists" } }
			local textEs = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), es)
			local textEn = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), en)
			AssertTrue(textEs:find("Selección más lenta de la sesión: 12 ms (clic 12 ms, respuesta 0 ms, fotograma más lento 0 ms a los 0.0 s). Ruta: Listas de compra. Pasos: offers 0, history 0, search 0, list 0, rows 12, chart 0, event 0. Memoria liberada en el peor paso: 0 KB", 1, true) ~= nil, textEs)
			AssertTrue(textEn:find("Slowest selection of the session: 12 ms (click 12 ms, answer 0 ms, slowest frame 0 ms at 0.0 s). Route: Buy lists. Steps:", 1, true) ~= nil, textEn)
		end)
		end)
	end)

	Test("Selection measure: a click that raised an error is dropped; the next frame starts a new measure, a click in the same frame does not", function()
		WithClock(function(advance)
			local now = { sec = 10 }
			WithGetTime(now, function()
				local ok = pcall(function()
					Timing.BeginSelection("buy")
					error("SelectItem failed")
				end)
				AssertEq(ok, false, "the click raised an error")
				AssertEq(Timing.BeginSelection("browse"), false, "a click in the same frame is part of the one that raised: not measured")
				AssertEq(Timing.Slowest(), nil, "the click that raised is never ranked")
				now.sec = 10.016
				AssertEq(Timing.BeginSelection("lists"), true, "the next frame starts a new measure")
				advance(4)
				Timing.MarkSelection(3)
				AssertEq(Timing.FinishSelection(), 4, "the new click is measured")
				AssertEq(Timing.Slowest().route, "lists", "the route of the new click")
			end)
		end)
	end)

	Test("Selection measure: the answer and the slowest frame join the click, and the slowest selection is the worst of the three", function()
		local calls = Capture(function()
			WithClock(function(advance)
				local now = { sec = 20 }
				WithGetTime(now, function()
					WithSelectionFrame(function(frame)
						Timing.BeginSelection("buy")
						advance(6)
						Timing.MarkSelection(1)
						AssertEq(Timing.FinishSelection(), 6, "the click's milliseconds")
						local started = Timing.AnswerBegin("COMMODITY_SEARCH_RESULTS_UPDATED")
						advance(30)
						Timing.AnswerEnd(started)
						AssertEq(Timing.AnswerBegin("CHAT_MSG_SAY"), nil, "an event that is not an answer is not timed")
						local count = RunSelectionFrames(frame, { 0.016, 0.12 })
						AssertTrue(count > 100 and count < 130, "the watch runs for about 2 s, frame by frame: " .. count)
						AssertEq(frame.scripts.OnUpdate, nil, "the watch is over and its script is removed")
						local slow = Timing.Slowest()
						AssertEq(slow.ms, 120, "ranked by the worst of the three: the frame")
						AssertEq(slow.clickMs, 6, "the click")
						AssertEq(slow.answerMs, 30, "the answer")
						AssertEq(slow.frameMs, 120, "the slowest frame")
						AssertTrue(math.abs(slow.frameAtSec - 0.016) < 1e-9, "the slowest frame at 0.016 s of the watch")
						AssertEq(slow.route, "buy", "the route")
						AssertEq(slow.dropKB, 0, "no collection in the frames: nothing freed")
					end)
				end)
			end)
		end)
		AssertEq(#calls, 1, "one line for the click: the frame is over 100 ms")
		AssertEq(calls[1].level, "warn", "a slow frame is a warning")
		AssertEq(calls[1].evt, "select.slow", "the event")
		AssertEq(calls[1].data.clickMs, 6, "the click in the line")
		AssertEq(calls[1].data.answerMs, 30, "the answer in the line")
		AssertEq(calls[1].data.slowestMs, 120, "the slowest frame in the line")
		AssertTrue(math.abs(calls[1].data.slowestAtSec - 0.016) < 1e-9, "its moment in the line")
		AssertEq(calls[1].data.steps, "offers 6, history 0, search 0, list 0, rows 0, chart 0, event 0", "the steps in the line")
	end)

	Test("Selection measure: a new click closes the watch of the one before (logged once); an answer after the watch is not counted", function()
		local now = { sec = 40 }
		local calls = Capture(function()
			WithClock(function(advance)
				WithGetTime(now, function()
					WithSelectionFrame(function(frame)
						Timing.BeginSelection("lists")
						advance(5)
						Timing.FinishSelection()
						RunSelectionFrames(frame, {})
						AssertEq(Timing.AnswerBegin("ITEM_SEARCH_RESULTS_UPDATED"), nil, "the watch is over: a late answer is not timed")
						now.sec = 50
						Timing.BeginSelection("buy")
						advance(60)
						Timing.FinishSelection()
						AssertTrue(Timing.AnswerBegin("ITEM_SEARCH_RESULTS_UPDATED") ~= nil, "the watch of this click is open")
						now.sec = 51
						Timing.BeginSelection("browse")
						advance(4)
						Timing.FinishSelection()
						RunSelectionFrames(frame, {})
						AssertEq(Timing.Slowest().route, "buy", "the slowest is the 60 ms click, still the one of the session")
					end)
				end)
			end)
		end)
		AssertEq(#calls, 1, "the 60 ms click is logged once; the 5 ms and the 4 ms clicks are not")
		AssertEq(calls[1].data.route, "buy", "the line is the click that was closed")
		AssertEq(calls[1].data.clickMs, 60, "its click")
	end)

	Test("Selection measure: the event hub times the listeners of a search answer while the click is watched, and no other event", function()
		local now = { sec = 60 }
		WithClock(function(advance)
			WithGetTime(now, function()
				WithSelectionFrame(function(frame)
					Timing.BeginSelection("buy")
					advance(3)
					Timing.FinishSelection()
					answerWork.advance = advance
					Agio.Events.FireWoWEventForTests("ITEM_SEARCH_RESULTS_UPDATED", 920001)
					answerWork.advance = nil
					Agio.Events.FireWoWEventForTests("CHAT_MSG_SAY", "a line with no listener")
					RunSelectionFrames(frame, {})
					local slow = Timing.Slowest()
					AssertEq(slow.answerMs, 30, "the listeners of the answer: 30 ms, added to the click")
					AssertEq(slow.ms, 30, "ranked by the answer")
					AssertEq(slow.clickMs, 3, "the click")
				end)
			end)
		end)
	end)

	Test("Selection measure: an answer over 50 ms makes the line a warning, and a click with normal times writes nothing", function()
		local now = { sec = 90 }
		local calls = Capture(function()
			WithClock(function(advance)
				WithGetTime(now, function()
					WithSelectionFrame(function(frame)
						Timing.BeginSelection("buy")
						advance(2)
						Timing.FinishSelection()
						local started = Timing.AnswerBegin("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
						advance(55)
						Timing.AnswerEnd(started)
						RunSelectionFrames(frame, {})
						now.sec = 200
						Timing.BeginSelection("lists")
						advance(3)
						Timing.FinishSelection()
						RunSelectionFrames(frame, { 0.09 })
					end)
				end)
			end)
		end)
		AssertEq(#calls, 1, "the answer line only: the normal click is not written")
		AssertEq(calls[1].data.answerMs, 55, "the answer in the line")
		AssertEq(calls[1].data.route, "buy", "its route")
	end)

	-- Debug mode: the measures run only while debugLogEnabled is on, in both builds (the player build too, off by default).
	-- A build is set by Agio.DEV_MODE; the helpers below count every call that a measure could make.
	local function WithBuild(devMode, fn)
		local saved = Agio.DEV_MODE
		Agio.DEV_MODE = devMode
		local ok, err = pcall(fn)
		Agio.DEV_MODE = saved
		if not ok then error(err, 0) end
	end

	-- Runs fn with the frame, collector and profiler stand-ins counting their calls (they still answer). counts.frame is the
	-- last frame made, so a test runs its frames by hand. Returns the counts.
	local function WithCounters(fn)
		local counts = { frames = 0, scripts = 0, collect = 0, clock = 0, frame = nil }
		local savedCreate, savedCollect, savedClock = _G.CreateFrame, _G.collectgarbage, _G.debugprofilestop
		local now = 100
		_G.CreateFrame = function()
			counts.frames = counts.frames + 1
			local frame = {}
			function frame.SetScript(_, name, handler)
				if name == "OnUpdate" then
					counts.scripts = counts.scripts + 1
					frame.script = handler
				end
			end
			counts.frame = frame
			return frame
		end
		_G.collectgarbage = function()
			counts.collect = counts.collect + 1
			return 100
		end
		_G.debugprofilestop = function()
			counts.clock = counts.clock + 1
			return now
		end
		Timing.ResetForTests()
		local ok, err = pcall(fn, counts)
		_G.CreateFrame, _G.collectgarbage, _G.debugprofilestop = savedCreate, savedCollect, savedClock
		Timing.ResetForTests()
		if not ok then error(err, 0) end
		return counts
	end

	-- Every entry point of the measure: one opening (with its frame) and one click (with an answer).
	local function RunEverything()
		Timing.Begin("browse")
		Timing.Mark("house")
		Timing.Finish()
		Timing.Watch()
		local started = Timing.BeginSelection("buy")
		Timing.MarkSelection(1)
		Timing.FinishSelection()
		Timing.AnswerEnd(Timing.AnswerBegin("ITEM_SEARCH_RESULTS_UPDATED"))
		return started
	end

	local function NoMeasureCalls(counts)
		return counts.frames + counts.scripts + counts.collect + counts.clock
	end

	Test("Debug mode off, player build (the default): nothing is measured, no line is written, the report has no timing line", function()
		WithBuild(nil, function()
			SetDebug(false)
			local counts, calls
			calls = Capture(function()
				counts = WithCounters(function()
					AssertEq(RunEverything(), false, "a click is not started")
					AssertEq(Timing.Last(), nil, "no opening is kept")
					AssertEq(Timing.Slowest(), nil, "no click is kept")
					local text = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), {})
					AssertTrue(text:find("Auction House opening", 1, true) == nil, "the report has no opening line")
					AssertTrue(text:find("Slowest selection", 1, true) == nil, "the report has no selection line")
				end)
			end)
			AssertEq(NoMeasureCalls(counts), 0, "no frame, no memory read and no clock read")
			AssertEq(#calls, 0, "no timing line is written")
		end)
	end)

	Test("Debug mode off, development build: nothing is measured, the same as a player build", function()
		WithBuild(true, function()
			SetDebug(false)
			local counts, calls
			calls = Capture(function()
				counts = WithCounters(function()
					AssertEq(RunEverything(), false, "a click is not started")
					AssertEq(Timing.Last(), nil, "no opening is kept")
					AssertEq(Timing.Slowest(), nil, "no click is kept")
				end)
			end)
			AssertEq(NoMeasureCalls(counts), 0, "no frame, no memory read and no clock read")
			AssertEq(#calls, 0, "no timing line is written")
		end)
	end)

	Test("Debug mode on, player build: an opening and a click are measured, the line is written and the report has it", function()
		WithBuild(nil, function()
			SetDebug(true)
			local counts, calls, text
			calls = Capture(function()
				counts = WithCounters(function(c)
					Timing.Begin("browse")
					Timing.Mark("house")
					Timing.Finish()
					AssertTrue(c.frame.script ~= nil, "the watch of the opening runs")
					RunFrames(c.frame, {})
					AssertEq(RunEverything(), true, "a click is started")
					text = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), {})
				end)
			end)
			AssertTrue(counts.frames > 0 and counts.clock > 0 and counts.collect > 0, "the measure reads the frames, the clock and the memory")
			local opening = 0
			for _, c in ipairs(calls) do
				if c.evt == "open.timing" then opening = opening + 1 end
			end
			AssertEq(opening, 1, "one opening line")
			AssertTrue(text:find("Auction House opening", 1, true) ~= nil, "the report has the opening line")
			AssertTrue(text:find("Slowest selection", 1, true) ~= nil, "the report has the selection line")
		end)
	end)

	Test("Debug mode turned off during an opening's watch: the next frame stops the watch, nothing is logged or kept", function()
		WithBuild(nil, function()
			SetDebug(true)
			local calls = Capture(function()
				WithCounters(function(c)
					Timing.Begin("auctioneer")
					Timing.Mark("house")
					Timing.Finish()
					c.frame.script(c.frame, 0.016)
					AssertTrue(c.frame.script ~= nil, "the watch still runs with debug mode on")
					SetDebug(false)
					c.frame.script(c.frame, 0.016)
					AssertEq(c.frame.script, nil, "the watch stops at its next frame")
					AssertEq(Timing.Last(), nil, "no opening is kept with debug mode off")
				end)
			end)
			AssertEq(#calls, 0, "no line is written by the stopped watch")
		end)
	end)

	Test("Debug mode turned off during a click's watch: the next frame ends the click without ranking or logging it", function()
		WithBuild(nil, function()
			SetDebug(true)
			local calls = Capture(function()
				WithCounters(function(c)
					AssertEq(Timing.BeginSelection("buy"), true, "the click starts with debug mode on")
					Timing.MarkSelection(1)
					Timing.FinishSelection()
					AssertTrue(c.frame.script ~= nil, "the watch of the click runs")
					SetDebug(false)
					c.frame.script(c.frame, 0.2)
					AssertEq(c.frame.script, nil, "the watch of the click stops at its next frame")
					AssertEq(Timing.Slowest(), nil, "the click is not kept")
					AssertEq(Timing.BeginSelection("buy"), false, "no click starts with debug mode off")
				end)
			end)
			AssertEq(#calls, 0, "no line is written for the click")
		end)
	end)

	Test("Debug mode off again: a measure from before is dropped by the next opening, and debug mode on measures the next one", function()
		WithBuild(nil, function()
			SetDebug(true)
			WithCounters(function(c)
				Timing.Begin("browse")
				Timing.Finish()
				AssertTrue(c.frame.script ~= nil, "the first watch runs")
				SetDebug(false)
				Timing.Begin("auctioneer")
				AssertEq(c.frame.script, nil, "the earlier watch is ended by the next opening, even with debug mode off")
				AssertEq(Timing.Last(), nil, "no measure is kept with debug mode off")
				SetDebug(true)
				Timing.Begin("browse")
				AssertEq(Timing.Last().route, "browse", "with debug mode on again the next opening is measured")
				AssertEq(Timing.Last().open, true, "and it is open")
			end)
		end)
	end)

	Test("Debug mode off: the error report has no timing line after a measured opening and click, and the line returns with debug mode", function()
		WithBuild(nil, function()
			SetDebug(true)
			local labels = {
				opening = "Auction House opening: %d ms (%s); slowest frame %d ms at %.1f s",
				selection = "Slowest selection of the session: %d ms (click %d ms, answer %d ms, slowest frame %d ms at %.1f s). Route: %s. Steps: %s. Memory freed in the worst step: %d KB",
				routes = { buy = "Buy" },
			}
			WithClock(function(advance)
				Timing.Begin("browse")
				advance(7)
				Timing.Mark("house")
				Timing.Finish()
				Timing.BeginSelection("buy")
				advance(3)
				Timing.MarkSelection(1)
				Timing.FinishSelection()
				local on = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), labels)
				AssertTrue(on:find("Auction House opening: 7 ms", 1, true) ~= nil, "debug mode on: the opening line")
				AssertTrue(on:find("Slowest selection of the session: 3 ms", 1, true) ~= nil, "debug mode on: the selection line")
				SetDebug(false)
				local off = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), labels)
				AssertTrue(off:find("Auction House opening", 1, true) == nil, "debug mode off: no opening line")
				AssertTrue(off:find("Slowest selection", 1, true) == nil, "debug mode off: no selection line")
				SetDebug(true)
				local back = Agio.ErrorReport.Build(Agio.ErrorReport.Collect({}), labels)
				AssertTrue(back:find("Auction House opening: 7 ms", 1, true) ~= nil, "debug mode on again: the measure of this session is shown again")
			end)
		end)
	end)
end
