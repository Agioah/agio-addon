-- Offline tests of the early prewarm and of the top sellers ranking. The prewarm trigger in the Auction House frame runs on
-- PLAYER_LOGIN (or at once when the addon loads after the login), with no timer wait. The ranking ("Más vendidos") is built
-- in memory when the Auction House opens and is never saved: no slot in the saved data, a new session builds it again from
-- the provider, a data change rebuilds it, and its entries hold keys and sales only (the prices are read on access).
-- The provider and the client timer are stand-ins; everything is restored afterwards. Loaded by tests/run.lua:
--   assert(loadfile("../tests/prewarm_cache.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PE = Agio.PriceEngine

	-- ---------------------------------------------------------------- helpers
	-- Runs fn with no client timer (offline tools): the warm-up runs to its end at once.
	local function WithoutTimer(fn)
		local realTimer = _G.C_Timer
		_G.C_Timer = nil
		local ok, err = pcall(fn)
		_G.C_Timer = realTimer
		if not ok then
			error(err, 0)
		end
	end

	-- Records every Agio.Log call of fn (the real logger still runs).
	local function CaptureLogs(fn)
		local realLog = Agio.Log
		local seen = {}
		Agio.Log = function(level, mod, evt, msg, data, ...)
			seen[#seen + 1] = { level = level, mod = mod, evt = evt, data = data }
			return realLog(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = realLog
		if not ok then
			error(err, 0)
		end
		return seen
	end

	-- A provider stand-in. rows: item key -> { sold = units per day, typical = copper, lowest = copper }.
	-- stamp: the download time the stats report. scopes: the realm and region the stats report (default: a resolved
	-- Normal-Horde / Forever-US). Every stand-in is a new session: its data version is new, as the client's counter starts again.
	-- readKeys: the item keys whose prices the stand-in was asked for.
	local versionSeq = 9000
	local DEFAULT_SCOPES = { realm = "Normal-Horde", region = "Forever-US" }
	local function Provider(rows, stamp, scopes)
		versionSeq = versionSeq + 1
		local provider = { reads = 0, readKeys = {}, version = versionSeq, scopes = scopes or DEFAULT_SCOPES }
		function provider.GetAllItemKeys()
			local out = {}
			for key in pairs(rows) do
				out[#out + 1] = key
			end
			table.sort(out)
			return out
		end
		function provider.GetItemPrices(key)
			provider.reads = provider.reads + 1
			provider.readKeys[key] = true
			local r = rows[key]
			if not r then
				return nil
			end
			return { lowest = r.lowest, typical = r.typical, salesPerDay = r.sold, source = "provider" }
		end
		function provider.GetStats()
			local n = 0
			for _ in pairs(rows) do
				n = n + 1
			end
			return { blocks = 1, rows = n, loadedRows = n, downloadTime = stamp, scopes = provider.scopes }
		end
		function provider.GetDataVersion()
			return provider.version
		end
		return provider
	end

	local function WithProvider(provider, fn)
		local real = Agio.MarketProvider
		Agio.MarketProvider = provider
		local ok, err = pcall(fn)
		Agio.MarketProvider = real
		if not ok then
			error(err, 0)
		end
	end

	local function Key(n)
		return "i:" .. tostring(920000 + n)
	end

	local function Rows()
		return {
			[Key(1)] = { sold = 4, typical = 1000 },
			[Key(2)] = { sold = 9, typical = 2000, lowest = 1500 },
			[Key(3)] = { sold = 2, lowest = 300 },
			[Key(4)] = { sold = 7 },
		}
	end

	local function Summary(list)
		local out = {}
		for i = 1, #list do
			out[i] = list[i].key .. "=" .. tostring(list[i].salesPerDay)
		end
		return table.concat(out, ",")
	end

	-- Warms the ranking once (a session) and returns the list handed to the callback.
	local function Warm()
		local got = nil
		PE.WarmTopSellers(function(list)
			got = list
		end)
		return got
	end

	-- ---------------------------------------------------------------- the Auction House prewarm trigger
	-- Loads AHFrame.lua again with its event registrations captured, the prewarm runner replaced by a spy and the
	-- client timer replaced by a recorder. fn gets the captured handlers, the runner's calls and the timer calls.
	-- Everything is put back afterwards (the module table of the other tests too).
	local function WithAHFrame(loggedIn, fn)
		local realUI = Agio.UI.AHFrame
		local realRegister = Agio.Events.RegisterWoWEvent
		local realRun = Agio.Prewarm.Run
		local realLoggedIn = _G.IsLoggedIn
		local realTimer = _G.C_Timer
		local captured = { handlers = {}, runs = {}, timers = {} }
		Agio.Events.RegisterWoWEvent = function(name, handler)
			captured.handlers[name] = captured.handlers[name] or {}
			table.insert(captured.handlers[name], handler)
		end
		Agio.Prewarm.Run = function(steps)
			captured.runs[#captured.runs + 1] = steps
		end
		_G.IsLoggedIn = loggedIn and function() return true end or nil
		_G.C_Timer = { After = function(sec) captured.timers[#captured.timers + 1] = sec end }
		local ok, err = pcall(function()
			assert(loadfile("Agio_AH/UI/AHFrame.lua"))()
			fn(captured)
		end)
		Agio.UI.AHFrame = realUI
		Agio.Events.RegisterWoWEvent = realRegister
		Agio.Prewarm.Run = realRun
		_G.IsLoggedIn = realLoggedIn
		_G.C_Timer = realTimer
		if not ok then
			error(err, 0)
		end
	end

	Test("Prewarm trigger: starts on PLAYER_LOGIN with no timer wait, and only once", function()
		WithAHFrame(false, function(captured)
			AssertEq(#captured.runs, 0, "nothing starts while the player is not logged in")
			AssertEq(#(captured.handlers.PLAYER_LOGIN or {}), 1, "one PLAYER_LOGIN listener")
			AssertEq(captured.handlers.PLAYER_ENTERING_WORLD, nil, "no PLAYER_ENTERING_WORLD wait any more")
			local login = captured.handlers.PLAYER_LOGIN[1]
			login("PLAYER_LOGIN")
			AssertEq(#captured.runs, 1, "the prewarm runs at once on PLAYER_LOGIN")
			AssertEq(#captured.timers, 0, "no fixed timer wait before it")
			AssertTrue(type(captured.runs[1]) == "table" and #captured.runs[1] > 0, "with the prewarm steps")
			login("PLAYER_LOGIN")
			AssertEq(#captured.runs, 1, "a second login event does not run it again")
		end)
	end)

	Test("Prewarm trigger: an addon loaded after the login starts at once, without a listener", function()
		WithAHFrame(true, function(captured)
			AssertEq(#captured.runs, 1, "the prewarm starts while the addon loads")
			AssertEq(#captured.timers, 0, "no fixed timer wait")
			AssertEq(captured.handlers.PLAYER_LOGIN, nil, "no PLAYER_LOGIN listener is needed")
		end)
	end)

	Test("Prewarm trigger: login prewarm omits history, browse index and top sellers", function()
		WithAHFrame(false, function(captured)
			captured.handlers.PLAYER_LOGIN[1]("PLAYER_LOGIN")
			AssertEq(#captured.runs, 1, "login prewarm runs once")
			local names = {}
			for i = 1, #captured.runs[1] do
				names[captured.runs[1][i].name] = true
			end
			AssertEq(names.history, nil, "history is not loaded at login")
			AssertEq(names["browse.index"], nil, "browse index is not built at login")
			AssertEq(names.topsellers, nil, "top sellers ranking is not built at login")
		end)
	end)

	Test("Prewarm trigger: first AUCTION_HOUSE_SHOW and OpenBrowse share a once-per-session data prewarm", function()
		local f = assert(io.open("Agio_AH/UI/AHFrame.lua", "r"))
		local src = f:read("*a")
		f:close()
		AssertTrue(src:find("local dataPrewarmStarted = false", 1, true) ~= nil, "has once-per-session flag")
		AssertTrue(src:find("if dataPrewarmStarted then return false end", 1, true) ~= nil, "guards against running twice")
		AssertTrue(src:find('StartDataPrewarm("ah.open", openHouse)', 1, true) ~= nil, "AUCTION_HOUSE_SHOW starts data prewarm")
		AssertTrue(src:find('StartDataPrewarm("ah.browse", nil)', 1, true) ~= nil, "OpenBrowse starts data prewarm")
		AssertTrue(src:find("Agio.Prewarm.Run(DataPrewarmSteps(reason, openHouse))", 1, true) ~= nil, "uses Agio.Prewarm.Run for per-frame steps")
		AssertTrue(src:find('{ name = "history",', 1, true) ~= nil, "includes history step")
		AssertTrue(src:find('{ name = "browse.index",', 1, true) ~= nil, "includes browse.index step")
		AssertTrue(src:find('{ name = "topsellers",', 1, true) ~= nil, "includes topsellers step")
		AssertTrue(src:find("if ahOpen then", 1, true) ~= nil, "passive scan step checks whether AH is still open")
		AssertTrue(src:find("if BI.Peek() and Agio.Events and Agio.Events.Emit then", 1, true) ~= nil, "browse.index step emits BROWSE_INDEX_CHANGED only when index exists")
	end)

	Test("BrowseIndex: cancelling a browse build calls onDone once immediately so Prewarm advances", function()
		local BI = Agio.MODULES and Agio.MODULES.BrowseIndex
		AssertTrue(BI ~= nil and type(BI.StartPrewarm) == "function", "BrowseIndex.StartPrewarm exists")
		local realTimer = _G.C_Timer
		local realKeys = PE.GetKnownItemKeys
		local queue = {}
		_G.C_Timer = { After = function(_, fn) queue[#queue + 1] = fn end }
		PE.GetKnownItemKeys = function()
			return { "i:950001", "i:950002", "i:950003" }
		end
		local ok, err = pcall(function()
			BI.Invalidate("test")
			local doneCalls = 0
			BI.StartPrewarm(function()
				doneCalls = doneCalls + 1
			end, { browse = true })
			AssertEq(doneCalls, 0, "not done yet while queued")
			AssertEq(BI.CancelBrowseWork("window_closed"), 1, "cancels the browse build")
			AssertEq(doneCalls, 1, "onDone fires immediately on cancel so Prewarm does not stall")
			AssertEq(BI.Peek(), nil, "index is not built after cancel")
			-- Running the stale queued Step() must not fire onDone a second time.
			local stale = table.remove(queue, 1)
			if stale then stale() end
			AssertEq(doneCalls, 1, "onDone does not fire twice")
			-- Opening again restarts and completes the build cleanly.
			BI.StartPrewarm(function()
				doneCalls = doneCalls + 1
			end, { browse = true })
			local guard = 0
			while #queue > 0 and guard < 20 do
				guard = guard + 1
				table.remove(queue, 1)()
			end
			AssertEq(doneCalls, 2, "second build finishes once")
			AssertTrue(BI.Peek() ~= nil, "index is ready after second build")
		end)
		_G.C_Timer = realTimer
		PE.GetKnownItemKeys = realKeys
		BI.Invalidate("test")
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------- the ranking is built in memory, never saved
	Test("Top sellers: built in memory when the Auction House opens, never written to the saved data", function()
		local db = Agio.History365.EnsureDB() or {}
		WithoutTimer(function()
			local first = Provider(Rows(), 100)
			local built = nil
			WithProvider(first, function()
				built = Warm()
			end)
			AssertEq(Summary(built), Key(2) .. "=9," .. Key(4) .. "=7," .. Key(1) .. "=4," .. Key(3) .. "=2",
				"the session builds the ranking, most units sold first")
			AssertEq(db.topSellersCache, nil, "no ranking slot is saved")

			PE.ResetForTests()
			local second = Provider(Rows(), 100)
			local logs, again = nil, nil
			logs = CaptureLogs(function()
				WithProvider(second, function()
					again = Warm()
				end)
			end)
			AssertTrue(second.reads > 0, "a new session reads the provider again: nothing was kept")
			AssertEq(Summary(again), Summary(built), "and builds the same list")
			local built_logged = false
			for i = 1, #logs do
				if logs[i].evt == "topsellers.build" or logs[i].evt == "topsellers.warm.end" then
					built_logged = true
				end
			end
			AssertTrue(built_logged, "the build is logged")
		end)
	end)

	Test("Top sellers: a data version change within the session rebuilds the ranking", function()
		WithoutTimer(function()
			local first = Provider(Rows(), 100)
			WithProvider(first, function()
				Warm()
			end)
			local rows = Rows()
			rows[Key(5)] = { sold = 20, typical = 50 }
			local second = Provider(rows, 101)
			local rebuilt = nil
			WithProvider(second, function()
				rebuilt = Warm()
			end)
			AssertEq(rebuilt[1].key, Key(5), "the new item leads the rebuilt ranking")
			AssertEq(#rebuilt, 5, "with every item of the new data")
		end)
	end)

	Test("Top sellers: the entries hold keys and sales only; a price is read on access, from its own key", function()
		PE.ResetForTests()
		WithoutTimer(function()
			local provider = Provider(Rows(), 100)
			WithProvider(provider, function()
				local list = Warm()
				AssertTrue(provider.reads > 0, "the ranking reads the sales of the provider while it is built")
				AssertEq(rawget(list[1], "lowest"), nil, "no price is stored on an entry")
				AssertEq(rawget(list[1], "typical"), nil, "no market is stored on an entry")
				AssertEq(list[1].lowest, 1500, "the price of the row is read on access")
				AssertTrue(provider.readKeys[list[1].key] == true, "from the item's own key")
			end)
		end)
	end)
end
