-- Offline tests of the preference farmAutoStart (Agio_Farm/Core/FarmSession.lua): at the first entering world of a client
-- run a session starts from idle, exactly as the player's own start does (reason "auto" in its log); nothing starts while the
-- preference is off; a session restored after a /reload is left as it is; turning the preference on in game starts a session
-- when none runs, and turning it off stops nothing.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/farm_auto_start.lua"))()(Test, AssertEq, AssertTrue)
-- Every global and configuration value it changes is restored afterwards.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local L = Agio.FarmSession
	local Events = Agio.Events

	local T0 = 1800000000

	-- Runs fn with a fresh database, the preference farmAutoStart as given, and a fixed clock.
	local function World(opts, fn)
		local savedDb, savedTwDb, savedFarmDb = _G.AgioDB, Agio.db, _G.AgioFarmDB
		local savedTime = _G.time
		local clock = { now = T0 }
		_G.time = function() return clock.now end
		_G.AgioDB = nil
		_G.AgioFarmDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.Config.Set("farmAutoStart", opts.autoStart == true)
		L.ResetForTests()
		local ok, err = pcall(fn, clock)
		L.ResetForTests()
		_G.AgioDB, Agio.db, _G.AgioFarmDB = savedDb, savedTwDb, savedFarmDb
		_G.time = savedTime
		if not ok then
			error(err, 0)
		end
	end

	-- The first entering world of a client run: a real login, or a /reload when `reloading` is true.
	local function EnterWorld(reloading)
		Events.FireWoWEventForTests("PLAYER_ENTERING_WORLD", not reloading, reloading == true)
	end

	-- The log lines of fn: { level, evt, data } in order.
	local function CaptureLog(fn)
		local lines = {}
		local saved = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			lines[#lines + 1] = { level = level, evt = evt, data = data }
			return saved(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = saved
		if not ok then
			error(err, 0)
		end
		return lines
	end

	local function FindLog(lines, evt)
		for i = #lines, 1, -1 do
			if lines[i].evt == evt then
				return lines[i]
			end
		end
		return nil
	end

	Test("farmAutoStart on: the first entering world of a login starts a session, as the player's own start does", function()
		World({ autoStart = true }, function()
			local lines = CaptureLog(function()
				EnterWorld(false)
			end)
			AssertEq(L.GetState(), "running", "the session runs after the login")
			local started = FindLog(lines, "farm.started")
			AssertTrue(started ~= nil, "the start is logged as a farm session start")
			AssertEq(started.data.reason, "auto", "the start is marked as the preference's")
			local by = FindLog(lines, "farm.autostart")
			AssertEq(by.data.trigger, "login", "the start is triggered by the login")
			AssertEq(by.data.started, true, "the start by the preference succeeded")
		end)
	end)

	Test("farmAutoStart off: a login starts nothing; the session stays idle", function()
		World({ autoStart = false }, function()
			local lines = CaptureLog(function()
				EnterWorld(false)
			end)
			AssertEq(L.GetState(), "idle", "no session runs")
			AssertEq(FindLog(lines, "farm.started"), nil, "no start is logged")
			AssertEq(FindLog(lines, "farm.autostart.skipped").data.trigger, "login", "the skip is logged with its trigger")
		end)
	end)

	Test("farmAutoStart: only the first entering world of a client run starts a session; a later one does not", function()
		World({ autoStart = true }, function()
			EnterWorld(false)
			AssertEq(L.GetState(), "running", "the login starts the session")
			L.Reset()
			AssertEq(L.GetState(), "idle", "the player resets the session")
			EnterWorld(false)
			AssertEq(L.GetState(), "idle", "a later entering world (a zone change) starts nothing")
		end)
	end)

	Test("farmAutoStart: after a /reload a restored session is left as it is, and no second session starts", function()
		World({ autoStart = true }, function(clock)
			EnterWorld(false)
			AssertEq(L.GetState(), "running", "the login starts the session")
			clock.now = T0 + 100
			Events.FireWoWEventForTests("PLAYER_LOGOUT")
			L.ResetForTests()
			clock.now = T0 + 150
			local lines = CaptureLog(function()
				EnterWorld(true)
			end)
			AssertEq(L.GetState(), "running", "the saved session is restored running")
			AssertEq(L.GetSnapshot().elapsedSeconds, 100, "its clock is counted up to the logout")
			local skipped = FindLog(lines, "farm.autostart.skipped")
			AssertTrue(skipped ~= nil, "the auto-start skips the restored session")
			AssertEq(skipped.data.state, "running", "it skips because a session exists")
			AssertEq(FindLog(lines, "farm.started"), nil, "no second session starts")
		end)
	end)

	Test("farmAutoStart on in game: turning it on starts a session when none runs", function()
		World({ autoStart = false }, function()
			EnterWorld(false)
			AssertEq(L.GetState(), "idle", "nothing starts at the login while the preference is off")
			Agio.Config.Set("farmAutoStart", true)
			AssertEq(L.GetState(), "running", "turning the preference on starts the session")
		end)
	end)

	Test("farmAutoStart on in game: turning it on while a session runs starts no second one", function()
		World({ autoStart = false }, function()
			EnterWorld(false)
			AssertEq(L.Start(), true, "the player starts a session by hand")
			local lines = CaptureLog(function()
				Agio.Config.Set("farmAutoStart", true)
			end)
			AssertEq(L.GetState(), "running", "the session goes on")
			AssertEq(FindLog(lines, "farm.started"), nil, "no second session starts")
		end)
	end)

	Test("farmAutoStart off in game: turning it off stops nothing; a running session goes on", function()
		World({ autoStart = true }, function()
			EnterWorld(false)
			AssertEq(L.GetState(), "running", "the login starts the session")
			Agio.Config.Set("farmAutoStart", false)
			AssertEq(L.GetState(), "running", "the running session is not stopped")
		end)
	end)
end
