-- Offline tests of the opening measure (Agio/Core/OpenTiming.lua, #269) and of its line in the error report.
return function(Test, AssertEq, AssertTrue, ioOpen)
	local Agio = _G.Agio
	local Timing = Agio.OpenTiming

	local function WithClock(fn)
		local saved = _G.debugprofilestop
		local now = 100
		_G.debugprofilestop = function() return now end
		Timing.ResetForTests()
		local ok, err = pcall(fn, function(ms) now = now + ms end)
		_G.debugprofilestop = saved
		Timing.ResetForTests()
		if not ok then error(err, 0) end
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

	Test("Opening measure: a ranking step ends on its time budget although GetTime stands still inside a frame", function()
		local handle = assert(ioOpen("Agio/Core/PriceEngine.lua", "rb"))
		local source = handle:read("*a")
		handle:close()
		AssertTrue(source:find("maxSec and BudgetClock() - chunkStarted", 1, true) ~= nil, "the budget reads the profiler clock")
	end)
end
