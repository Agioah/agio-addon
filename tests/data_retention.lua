-- Offline tests for the data retention preference (AgioDB.dataRetention, Core/DataRetention.lua): its choices and default,
-- the days of each choice ("forever" has none), the validation with its warn log, and the write through Agio.Config. The purge
-- and the prune that read it are tested in accounting_retention.lua and farm_history.lua. Loaded by tests/run.lua:
--   assert(loadfile("../tests/data_retention.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local DR = Agio.DataRetention

	-- Runs fn with a fresh configuration; restores the database afterwards.
	local function Fresh(fn)
		local savedDB, savedTWDB = _G.AgioDB, Agio.db
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		local ok, err = pcall(fn)
		_G.AgioDB, Agio.db = savedDB, savedTWDB
		if not ok then
			error(err, 0)
		end
	end

	-- Captures the log records of fn: returns the list of { level, event, data } recorded while it runs.
	local function CaptureLog(fn)
		local captured = {}
		local realLog = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			captured[#captured + 1] = { level = level, event = evt, data = data }
			return realLog(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = realLog
		if not ok then
			error(err, 0)
		end
		return captured
	end

	Test("Data retention: the choices run from 30D to 365D and forever, and the default is 365D", function()
		AssertEq(#DR.CHOICES, 6, "six choices")
		AssertEq(DR.CHOICES[1], "30D", "the shortest first")
		AssertEq(DR.CHOICES[5], "365D", "the default before forever")
		AssertEq(DR.CHOICES[6], "forever", "forever is the last choice")
		AssertEq(DR.Defaults(), "365D", "the default is 365 days")
		AssertEq(DR.DEFAULT, "365D", "the default constant")
		AssertEq(DR.FOREVER, "forever", "the forever constant")
	end)

	Test("Data retention: the days of a choice; forever has none; a value that is not a choice counts as the default", function()
		AssertEq(DR.Days("30D"), 30, "30D is 30 days")
		AssertEq(DR.Days("60D"), 60, "60D is 60 days")
		AssertEq(DR.Days("90D"), 90, "90D is 90 days")
		AssertEq(DR.Days("180D"), 180, "180D is 180 days")
		AssertEq(DR.Days("365D"), 365, "365D is 365 days")
		AssertEq(DR.Days("forever"), nil, "forever keeps no window")
		AssertEq(DR.Days("99D"), 365, "an unknown choice reads as the default")
		AssertEq(DR.Days(nil), 365, "no choice reads as the default")
	end)

	Test("Data retention: IsChoice accepts the six choices only", function()
		AssertEq(DR.IsChoice("90D"), true, "90D is a choice")
		AssertEq(DR.IsChoice("forever"), true, "forever is a choice")
		AssertEq(DR.IsChoice("91D"), false, "91D is not a choice")
		AssertEq(DR.IsChoice("Forever"), false, "the words are case sensitive")
		AssertEq(DR.IsChoice(nil), false, "nothing is not a choice")
	end)

	Test("Data retention: Sanitize keeps a choice, and an unknown value falls back to the default with a warn log", function()
		AssertEq(DR.Sanitize("180D"), "180D", "a choice is kept")
		AssertEq(DR.Sanitize("forever"), "forever", "forever is kept")
		local none = CaptureLog(function()
			AssertEq(DR.Sanitize(nil), "365D", "a missing value (a fresh profile) takes the default")
		end)
		AssertEq(#none, 0, "a missing value is not logged")
		local logged = CaptureLog(function()
			AssertEq(DR.Sanitize("99D"), "365D", "an unknown value takes the default")
		end)
		AssertEq(#logged, 1, "one record for the unknown value")
		AssertEq(logged[1].event, "dataRetention.invalid", "the event names the preference")
		AssertEq(logged[1].level, "warn", "at warn")
		AssertEq(logged[1].data.value, "99D", "the record names the value it dropped")
	end)

	Test("Data retention: Config reads the default, stores a choice and sanitizes an unknown one", function()
		Fresh(function()
			AssertEq(Agio.Config.Get("dataRetention"), "365D", "a fresh profile keeps 365 days")
			Agio.Config.Set("dataRetention", "180D")
			AssertEq(Agio.Config.Get("dataRetention"), "180D", "the choice is stored")
			Agio.Config.Set("dataRetention", "forever")
			AssertEq(Agio.Config.Get("dataRetention"), "forever", "forever is stored")
			local logged = CaptureLog(function()
				Agio.Config.Set("dataRetention", "bogus")
			end)
			AssertEq(Agio.Config.Get("dataRetention"), "365D", "an unknown write takes the default")
			AssertEq(logged[1].event, "dataRetention.invalid", "and is logged as warn")
		end)
	end)

	Test("Data retention: the schema declares the preference with the default and Sanitize", function()
		local field = Agio.ConfigSchema.BY_KEY["dataRetention"]
		AssertTrue(field ~= nil, "dataRetention is in the schema")
		AssertEq(field.default, "365D", "its default")
		AssertEq(field.sanitize, DR.Sanitize, "its validation is Sanitize")
		AssertEq(Agio.Config.Sanitize("dataRetention", "99D"), "365D", "the schema validation takes the default")
	end)
end
