-- Offline tests of the log (Agio/Core/Log.lua): with debug mode off (the default) a player build persists warn and error only,
-- the debug mode (Agio.LogDebugOn) is the same switch in both builds and the logLevel preference applies with it on (in a
-- development build it also applies with debug mode off), the per-day cap keeps one summary line, the compact line
-- round-trips, saved days survive debug mode off, and 7 days are kept.
-- The clock is a stand-in (_G.time), restored afterwards. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Codec = Agio.LogCodec
	local NOW = 1795700000
	local DAY = 86400

	-- Runs fn with a fresh saved store, a clean session and the given build; restores the clock, the build and the
	-- preferences afterwards.
	local function WithBuild(devMode, fn)
		Agio.Config.Init()
		local savedTime, savedDB, savedDev = _G.time, _G.AgioLogDB, Agio.DEV_MODE
		local savedDebug, savedLevel = Agio.Config.Get("debugLogEnabled"), Agio.Config.Get("logLevel")
		_G.time = function() return NOW end
		Agio.DEV_MODE = devMode
		_G.AgioLogDB = { schema = 3, days = {} }
		Agio.ClearLog()
		local ok, err = pcall(fn)
		Agio.Config.Set("debugLogEnabled", savedDebug)
		Agio.Config.Set("logLevel", savedLevel)
		Agio.DEV_MODE = savedDev
		_G.time, _G.AgioLogDB = savedTime, savedDB
		Agio.ClearLog()
		if not ok then
			error(err, 0)
		end
	end

	-- The events of the saved entries of the newest day, oldest first.
	local function SavedEvents()
		local days = Agio.GetLogDays()
		local out = {}
		local last = days[#days]
		for _, e in ipairs(last and last.entries or {}) do
			out[#out + 1] = e.event
		end
		return out
	end

	Test("Log: a player build with debug mode off (the default) persists only warn and error; info and debug stay in the session ring", function()
		WithBuild(nil, function()
			Agio.Config.Set("debugLogEnabled", false)
			Agio.Config.Set("logLevel", "debug") -- ignored by a player build while debug mode is off
			Agio.Log("debug", "t", "d", "debug line")
			Agio.Log("info", "t", "i", "info line")
			Agio.Log("warn", "t", "w", "warn line")
			Agio.Log("error", "t", "e", "error line")
			local ringLevels = 0
			for _, e in ipairs(Agio.GetLogs()) do
				if e.module == "t" then
					ringLevels = ringLevels + 1
				end
			end
			AssertEq(ringLevels, 4, "the session ring keeps every level")
			local events = SavedEvents()
			AssertEq(#events, 2, "only warn and error are saved")
			AssertEq(events[1], "w", "warn is saved")
			AssertEq(events[2], "e", "error is saved")
			AssertEq(#_G.AgioLogDB.days[1].entries, 2, "the saved store holds two lines")
		end)
	end)

	Test("Log: a player build with debug mode on saves the logLevel preference (info by default), and debug only at debug level", function()
		WithBuild(nil, function()
			Agio.Config.Set("debugLogEnabled", true)
			Agio.Config.Set("logLevel", "info")
			Agio.Log("debug", "t", "dbg.info", "debug is not saved at the info level")
			Agio.Log("info", "t", "info.on", "info is saved in a player build with debug mode on")
			local saved = {}
			for _, e in ipairs(SavedEvents()) do
				if e ~= "config.change" then saved[#saved + 1] = e end
			end
			AssertEq(saved[#saved], "info.on", "the info line is saved")
			for _, e in ipairs(saved) do
				AssertTrue(e ~= "dbg.info", "debug is not saved at the info level")
			end
			local ring = 0
			for _, e in ipairs(Agio.GetLogs()) do
				if e.module == "t" then ring = ring + 1 end
			end
			AssertEq(ring, 2, "the session ring keeps debug too")

			Agio.Config.Set("logLevel", "debug")
			Agio.Log("debug", "t", "dbg.debug", "debug is saved at the debug level")
			AssertEq(SavedEvents()[#SavedEvents()], "dbg.debug", "debug is saved at the chosen debug level")
		end)
	end)

	Test("Log: a player build with debug mode off ignores the saved logLevel and writes no debug line", function()
		WithBuild(nil, function()
			Agio.Config.Set("debugLogEnabled", false)
			Agio.Config.Set("logLevel", "debug")
			Agio.Log("info", "t", "info.off", "info is not saved with debug mode off in a player build")
			Agio.Log("warn", "t", "warn.off", "warn is saved with debug mode off in a player build")
			local events = SavedEvents()
			AssertEq(events[#events], "warn.off", "warn is saved")
			for _, e in ipairs(events) do
				AssertTrue(e ~= "info.off", "info is not saved, whatever the logLevel preference says")
			end
			AssertEq(Agio.Config.Get("logLevel"), "debug", "the preference value is kept")
		end)
	end)

	Test("Log: the per-day cap keeps 500 entries and one summary line that counts the dropped ones", function()
		WithBuild(nil, function()
			for i = 1, 600 do
				Agio.Log("warn", "t", "bulk", "entry " .. tostring(i))
			end
			local day = _G.AgioLogDB.days[1]
			AssertEq(#day.entries, Agio.LOG_DAY_MAX + 1, "500 entries and one summary line")
			local decoded = Agio.GetLogDays()[1]
			AssertEq(decoded.entries[1].event, Codec.SummaryEvent, "the summary line comes first")
			AssertEq(decoded.entries[1].data.dropped, "100", "the summary counts the 100 dropped entries")
			AssertEq(decoded.dropped, 100, "the day records the drops")
			local summaries = 0
			for _, e in ipairs(decoded.entries) do
				if e.event == Codec.SummaryEvent then
					summaries = summaries + 1
				end
			end
			AssertEq(summaries, 1, "exactly one summary line per day")
			AssertEq(decoded.entries[2].message, "entry 101", "the oldest entries were the ones dropped")
			AssertEq(decoded.entries[#decoded.entries].message, "entry 600", "the newest entry is kept")
			Agio.Log("warn", "t", "bulk", "entry 601")
			AssertEq(Agio.GetLogDays()[1].dropped, 101, "the summary keeps counting")
			AssertEq(#_G.AgioLogDB.days[1].entries, Agio.LOG_DAY_MAX + 1, "the cap holds")
		end)
	end)

	Test("Log: a saved line round-trips every field, escaped characters included", function()
		local entry = {
			seq = 7,
			time = NOW,
			level = "warn",
			module = "mail",
			event = "send.done",
			message = "a|b;c=d%e\nf",
			data = { key = "v;=|%", _odd = true, n = 12, nested = { a = 1 }, seq = "data seq" },
			duration = 12.5,
			op = "op-3",
			version = "0.8.2",
		}
		local line = Codec.Encode(entry)
		local _, pipes = string.gsub(line, "|", "")
		AssertEq(pipes, 5, "the line has six parts: five delimiters")
		local back = Codec.Decode(line)
		AssertEq(back.time, NOW, "time")
		AssertEq(back.level, "warn", "level")
		AssertEq(back.module, "mail", "module")
		AssertEq(back.event, "send.done", "event")
		AssertEq(back.message, "a|b;c=d%e\nf", "message with delimiters and a line break")
		AssertEq(back.seq, 7, "seq is a meta field")
		AssertEq(back.duration, 12.5, "duration is a meta field")
		AssertEq(back.op, "op-3", "op is a meta field")
		AssertEq(back.version, "0.8.2", "version is a meta field")
		AssertEq(back.data.key, "v;=|%", "a data value with delimiters")
		AssertEq(back.data._odd, "true", "a data key with a leading underscore is not a meta field")
		AssertEq(back.data.n, "12", "a number value is kept as text")
		AssertEq(back.data["nested.a"], "1", "a nested table is flattened with dots")
		AssertEq(back.data.seq, "data seq", "a data key named seq is not the meta seq")

		local plain = Codec.Decode(Codec.Encode({ time = NOW, level = "error", module = "m", event = "e", message = "x" }))
		AssertEq(plain.data, nil, "no data pairs decode to nil data")
		AssertEq(plain.seq, nil, "no seq decodes to nil")
		AssertEq(Codec.Decode("no delimiters here"), nil, "a line without the six parts is not an entry")
	end)

	Test("Log: saved days survive debug mode off, and a development build persists from the chosen level", function()
		WithBuild(true, function()
			-- A saved warn from an earlier session: the debug mode never clears it.
			_G.AgioLogDB = { schema = 3, days = { { day = "2026-01-01", dropped = 0, entries = {
				Codec.Encode({ seq = 1, time = NOW, level = "warn", module = "t", event = "kept", message = "" }),
			} } } }
			Agio.Config.Set("debugLogEnabled", false)
			Agio.Config.Set("logLevel", "debug")
			Agio.FlushLog()
			AssertEq(#_G.AgioLogDB.days, 1, "the saved day is not cleared with debug off")
			Agio.Log("info", "t", "info.off", "debug off: info is not saved")
			Agio.Log("warn", "t", "warn.off", "debug off: warn is saved")
			local events = SavedEvents()
			AssertEq(events[#events], "warn.off", "warn is saved with debug off")
			for _, e in ipairs(events) do
				AssertTrue(e ~= "info.off", "info is not saved with debug off")
			end

			Agio.Config.Set("debugLogEnabled", true)
			Agio.Config.Set("logLevel", "info")
			Agio.Log("debug", "t", "debug.on", "debug is below the chosen info level")
			Agio.Log("info", "t", "info.on", "info is saved at the chosen level")
			events = SavedEvents()
			AssertEq(events[#events], "info.on", "the chosen info level is saved")
			for _, e in ipairs(events) do
				AssertTrue(e ~= "debug.on", "debug is not saved when the chosen level is info")
			end

			Agio.Config.Set("logLevel", "debug")
			Agio.Log("debug", "t", "debug.saved", "debug is saved at the chosen debug level")
			AssertEq(SavedEvents()[#SavedEvents()], "debug.saved", "debug is saved at the chosen debug level")
		end)
	end)

	Test("Log: 7 days are kept, the oldest go first", function()
		WithBuild(nil, function()
			for d = 0, 8 do
				_G.time = function() return NOW + d * DAY end
				Agio.Log("error", "t", "day." .. tostring(d), "one error a day")
			end
			local days = Agio.GetLogDays()
			AssertEq(#days, Agio.LOG_DAYS_KEPT, "seven days are kept")
			AssertEq(days[#days].entries[1].event, "day.8", "the newest day is kept")
			AssertEq(days[1].entries[1].event, "day.2", "the two oldest days are gone")
		end)
	end)

	Test("Log: /agio log and /agio debug are not slash commands in any build (the help text answers, nothing changes); the log API keeps working", function()
		local savedChat = _G.DEFAULT_CHAT_FRAME
		local printed = {}
		_G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) printed[#printed + 1] = msg end }
		local help = Agio.Strings.T("slash", "help")
		local ok, err = pcall(function()
			for _, devMode in ipairs({ false, true }) do
				WithBuild(devMode, function()
					Agio.Config.Set("debugLogEnabled", false)
					Agio.Config.Set("logLevel", "info")
					Agio.Log("info", "t", "kept", "a line that the slash log clear must not remove")
					local before = #Agio.GetLogs()
					for _, input in ipairs({ "debug on", "debug", "log", "log clear" }) do
						printed = {}
						Agio.HandleSlashCommand(input)
						AssertEq(#printed, 1, "/agio " .. input .. " prints one line (dev " .. tostring(devMode) .. ")")
						AssertTrue(printed[1]:find(help, 1, true) ~= nil,
							"/agio " .. input .. " prints the help text (dev " .. tostring(devMode) .. ")")
					end
					AssertEq(Agio.Config.Get("debugLogEnabled"), false, "the slash debug does not turn debug on")
					AssertEq(Agio.Config.Get("logLevel"), "info", "the slash debug does not change the log level")
					AssertEq(#Agio.GetLogs(), before, "the slash log clear does not clear the log")
					-- The feature itself stays: the log API clears the ring.
					Agio.ClearLog()
					AssertEq(#Agio.GetLogs(), 0, "Agio.ClearLog still clears the log")
				end)
			end
		end)
		_G.DEFAULT_CHAT_FRAME = savedChat
		if not ok then
			error(err, 0)
		end
	end)
end
