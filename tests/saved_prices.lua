-- Offline tests of the saved copy of the Agio Sync tables (Core/SavedPrices.lua; docs/spec/02, "Saved copy of the Agio Sync tables"):
-- which source is published, what is saved and when, the packing in steps, the realms, the limits, and the sessions of a player across
-- updates in the client's load order (tests/client_order.lua). Loaded by tests/run.lua:
--   assert(loadfile("../tests/saved_prices.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Bridge, Pricebook, SavedPrices, PriceRows = Agio.MarketProvider, Agio.Pricebook, Agio.SavedPrices, Agio.PriceRows
	local Tables = assert(loadfile("../tests/fixtures/sync_tables.lua"))()
	local KEY, ID = "i:990100", 990100
	local COPIES = { "AgioPricesCopy", "AgioHousesCopy", "AgioRealmsCopy", "AgioHistoryCopy" }
	local TODAY = math.floor(_G.time() / 86400)
	local function Day(offset)
		return os.date("!%Y-%m-%d", (TODAY + offset) * 86400)
	end

	-- A clean state, restored after. env.scope, env.choice, env.loads and env.logs are read or filled by the test. env.Frame() runs
	-- the next frame of the client's timer; without a call of env.Timer() there is no timer and the packing runs at once.
	local function Fresh(fn)
		local env = { scope = "us.normal", choice = Agio.PriceDownload.Preset("full"), loads = {}, logs = {}, combat = false }
		local old = {
			scope = Bridge.GetActiveRegionRuleset, series = Bridge.GetActiveSeriesId, timer = _G.C_Timer, combat = _G.InCombatLockdown,
			load = Agio.AddonsAdapter.Load, current = Agio.Characters.GetCurrent, get = Agio.Config.Get, log = Agio.Log,
			stop = _G.debugprofilestop, max = SavedPrices.MAX_CONSTANTS, others = SavedPrices.KEEP_OTHER_REALMS, history = SavedPrices.KEEP_HISTORY,
		}
		local fields = {}
		for _, field in ipairs({ "PricebookData", "PricebookHistory", "PricebookHouses", "PricebookClientStatus", "PricebookExtras" }) do
			fields[field] = _G.TestAddonNs[field]
			_G.TestAddonNs[field] = nil
		end
		-- A /reload: the memory of the session is gone, the saved globals stay.
		function env.Reload()
			Pricebook.ResetForTests()
			SavedPrices.ResetForTests()
			Bridge.ResetForTests()
			env.queue = env.queue and {}
		end
		function env.Timer()
			env.queue = {}
			_G.C_Timer = { After = function(sec, call)
				env.queue[#env.queue + 1] = { sec = sec, call = call }
			end }
		end
		function env.Frame()
			local due = env.queue
			env.queue = {}
			for i = 1, #due do
				due[i].call()
			end
			return #due > 0
		end
		function env.Log(event, kind)
			for i = #env.logs, 1, -1 do
				if env.logs[i].event == event and (not kind or env.logs[i].data.kind == kind) then
					return env.logs[i].data, env.logs[i]
				end
			end
			return nil
		end
		for _, name in ipairs(COPIES) do
			_G[name] = nil
		end
		_G.C_Timer = nil
		_G.InCombatLockdown = function() return env.combat end
		Bridge.GetActiveRegionRuleset = function() return env.scope end
		Bridge.GetActiveSeriesId = function() return env.scope and env.scope .. ".horde" end
		Agio.Characters.GetCurrent = function() return { faction = "Horde", realm = "Test" } end
		Agio.AddonsAdapter.Load = function(folder)
			env.loads[#env.loads + 1] = folder
			if env.onLoad then
				env.onLoad(folder)
			end
			return env.loadFails ~= folder
		end
		Agio.Config.Get = function(key, ...)
			if key == "priceDownload" then
				return env.choice
			end
			return old.get(key, ...)
		end
		Agio.Log = function(level, mod, event, message, data, ms, ...)
			if mod == "pricebook" then
				env.logs[#env.logs + 1] = { level = level, event = event, data = data or {}, ms = ms }
			end
			return old.log(level, mod, event, message, data, ms, ...)
		end
		env.Reload()
		local ok, err = pcall(fn, env)
		Agio.Log = old.log
		env.Reload()
		for _, name in ipairs(COPIES) do
			_G[name] = nil
		end
		Bridge.GetActiveRegionRuleset, Bridge.GetActiveSeriesId, _G.C_Timer, _G.InCombatLockdown = old.scope, old.series, old.timer, old.combat
		Agio.AddonsAdapter.Load, Agio.Characters.GetCurrent, Agio.Config.Get = old.load, old.current, old.get
		_G.debugprofilestop = old.stop
		SavedPrices.MAX_CONSTANTS, SavedPrices.KEEP_OTHER_REALMS, SavedPrices.KEEP_HISTORY = old.max, old.others, old.history
		for field, value in pairs(fields) do
			_G.TestAddonNs[field] = value
		end
		Bridge.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- What the client does with an addon that has files: its tables are offered, its saved data is there, ADDON_LOADED fires.
	local function LoadPrices(active, status, extras)
		SavedPrices.Offer("Agio_Prices", { A = active, S = status, E = extras }, { active = "A", status = "S", extras = "E" })
		Agio.Events.FireWoWEventForTests("ADDON_LOADED", "Agio_Prices")
	end
	local function LoadHouses(book)
		SavedPrices.Offer("Agio_Houses", { H = book }, { houses = "H" })
		Agio.Events.FireWoWEventForTests("ADDON_LOADED", "Agio_Houses")
	end
	local function LoadHistory(history)
		SavedPrices.Offer("Agio_History", { H = history }, { history = "H" })
		Agio.Events.FireWoWEventForTests("ADDON_LOADED", "Agio_History")
	end
	local function LoadRealms(slots)
		SavedPrices.Offer("Agio_Realms", { R = slots }, { realms = "R" })
		Agio.Events.FireWoWEventForTests("ADDON_LOADED", "Agio_Realms")
	end
	local function Lowest(kind)
		local tbl = Pricebook.Get(kind)
		if kind == "active" then
			local row = tbl and PriceRows.Get(tbl.items.data, ID, nil, 8)
			return row and row[1]
		end
		local points = tbl and PriceRows.Points(tbl.items, ID)
		return points and points.daily[1].lowest
	end

	-- What the package has in place of the files of Agio Sync after an update.
	local EMPTY_HOUSES = { schema = "agio_vault.pricebook_houses", schema_version = 1, houses = {} }
	local EMPTY_HISTORY = { schema = "agio_vault.history", schema_version = 1, items = {} }

	-- One case table for the two kinds that have one house: { file, copy, the winner, the reason of the refusal }.
	local function Compare(kind, Load, Make, global)
		local function Copy(tbl)
			return { format = 1, [kind] = tbl }
		end
		local cases = {
			{ "the file is newer", Make(1000, Day(-1)), Copy(Make(2000, Day(-2))), 1000, "not_newer" },
			{ "the copy is newer", Make(1000, Day(-2)), Copy(Make(2000, Day(-1))), 2000 },
			{ "the same day", Make(1000, Day(-1)), Copy(Make(2000, Day(-1))), 1000, "not_newer" },
			{ "the file is missing", nil, Copy(Make(2000, Day(-3))), 2000 },
			{ "the file is empty", kind == "history" and EMPTY_HISTORY or {}, Copy(Make(2000, Day(-3))), 2000 },
			{ "the file is broken", { items = 5 }, Copy(Make(2000, Day(-3))), 2000 },
			{ "there is no copy yet", Make(1000, Day(-1)), nil, 1000, "missing" },
			{ "the copy is broken", Make(1000, Day(-1)), Copy({ items = "x" }), 1000, "broken" },
			{ "the copy is not a table", Make(1000, Day(-1)), Copy("x"), 1000, "broken" },
			{ "the copy is empty", Make(1000, Day(-1)), Copy({ items = { columns = { "a" }, data = {} } }), 1000 },
			{ "the copy has another format", Make(1000, Day(-2)), { format = 2, [kind] = Make(2000, Day(-1)) }, 1000 },
			{ "the copy is from the future", Make(1000, Day(-1)), Copy(Make(2000, Day(9))), 1000, "future_date" },
			{ "the copy is of another ruleset", Make(1000, Day(-2)), Copy(Make(2000, Day(-1), "pvp")), 1000, "other_series" },
			{ "nobody has data", nil, nil, nil },
		}
		for _, case in ipairs(cases) do
			Fresh(function(env)
				_G[global] = case[3]
				Load(case[2])
				AssertEq(Lowest(kind), case[4], kind .. ", " .. case[1])
				if case[4] then
					AssertEq(Pricebook.Origin(kind), case[4] == 2000 and "copy" or "file", kind .. ", " .. case[1] .. ": origin")
					local saved = _G[global]
					AssertTrue(saved ~= nil and saved[kind] == Pricebook.Get(kind), kind .. ", " .. case[1] .. ": the saved table is the published one")
				end
				if case[5] then
					AssertEq((env.Log("copy.refused", kind) or {}).reason, case[5], kind .. ", " .. case[1] .. ": the log says why")
				end
			end)
		end
	end

	Test("Saved copy: the pricebook is the newest of the file and the copy, and data beats none", function()
		Compare("active", LoadPrices, function(base, date, ruleset)
			return Tables.Active({ base = base, date = date, ruleset = ruleset })
		end, "AgioPricesCopy")
	end)

	Test("Saved copy: the history is the newest of the file and the copy, and data beats none", function()
		Compare("history", LoadHistory, function(base, date, ruleset)
			return Tables.History({ base = base, date = date, ruleset = ruleset })
		end, "AgioHistoryCopy")
	end)

	Test("Saved copy: the status and the extras, and a copied status does not say that the app is running", function()
		Fresh(function(env)
			local now = _G.time()
			local status = { state = "running", last_check_unix = now - 600, last_sync_unix = now - 4000 }
			local extras = { updated_at = "2026-12-03T19:00:00Z", datasets = { x = { 1 } } }
			LoadPrices(Tables.Active({ base = 1000, date = Day(-1) }), status, extras)
			AssertEq(Bridge.GetClientStatus().state, "running", "from the file: the state is of today")
			env.Reload()
			-- The update: the package has no status and extras without data.
			LoadPrices(nil, nil, { datasets = {} })
			AssertEq(Lowest("active"), 1000, "the prices are the ones of the copy")
			AssertEq(Pricebook.Get("extras"), extras, "the extras too")
			local seen = Bridge.GetClientStatus()
			AssertEq(seen.state, nil, "a copy does not know the state")
			AssertEq(seen.last_sync_unix, now - 4000, "the date is the real one")
			AssertEq(Agio.Sync.State().running, false, "nothing says that the app is open")
			AssertEq(Agio.Sync.State().lastSyncAt, now - 4000, "the last sync is the saved one")
			AssertEq(_G.AgioPricesCopy.status.state, "running", "the saved table is not changed")
			env.Reload()
			LoadPrices(nil, { state = "stopped", last_check_unix = now, last_sync_unix = now }, { updated_at = "2026-12-04T19:00:00Z", datasets = { x = { 2 } } })
			AssertEq(Bridge.GetClientStatus().state, "stopped", "a newer file wins again")
			AssertEq(Pricebook.Get("extras").datasets.x[1], 2, "and newer extras")
		end)
	end)

	Test("Saved copy: the houses are chosen one by one", function()
		Fresh(function(env)
			_G.AgioHousesCopy = { format = 1, houses = Tables.Houses({ houses = {
				alliance = { base = 2000, date = Day(-1) }, neutral = { base = 2500, date = Day(-3) },
			} }) }
			LoadHouses(Tables.Houses({ houses = { alliance = { base = 1000, date = Day(-2) }, neutral = { base = 1500, date = Day(-2) } } }))
			AssertEq(Bridge.GetHouseItemPrices("alliance", KEY).lowest, 2000, "the newer copy of one house")
			AssertEq(Bridge.GetHouseItemPrices("neutral", KEY).lowest, 1500, "the newer file of the other")
			AssertEq(Pricebook.Origin("houses"), "mixed", "the origin says both")
			AssertEq(Bridge.GetHouseAsOfDay("alliance"), TODAY - 1, "each house keeps its date")
			env.Reload()
			LoadHouses(EMPTY_HOUSES)
			AssertEq(Bridge.GetHouseItemPrices("alliance", KEY).lowest, 2000, "after an update, both come from the copy")
			AssertEq(Bridge.GetHouseItemPrices("neutral", KEY).lowest, 1500, "the other one too")
		end)
	end)

	Test("Saved copy: a house or a history that the player does not download any more is not taken from it", function()
		Fresh(function(env)
			LoadHouses(Tables.Houses({ houses = { alliance = { base = 1000, date = Day(-1) }, neutral = { base = 1500, date = Day(-1) } } }))
			LoadHistory(Tables.History({ base = 1000, date = Day(-1) }))
			env.Reload()
			env.choice = { historyRange = "none", historyItems = "own", houses = { neutral = false, other = true } }
			LoadHouses(EMPTY_HOUSES)
			LoadHistory(EMPTY_HISTORY)
			AssertEq(Bridge.GetHouseItemPrices("neutral", KEY), nil, "the neutral house is off")
			AssertEq(Bridge.GetHouseItemPrices("alliance", KEY).lowest, 1000, "the other faction is on")
			AssertEq(Lowest("history"), nil, "no history")
		end)
	end)

	Test("Saved copy: compact files are used as they are, with no packing", function()
		Fresh(function(env)
			env.Timer()
			local ns = {}
			for _, name in ipairs({ "pricebook_active", "pricebook_houses", "pricebook_history" }) do
				assert(loadfile("../tests/fixtures/compact/" .. name .. ".lua"))("Agio_Test", ns)
			end
			local rows = ns.PricebookData.items.data
			LoadPrices(ns.PricebookData)
			LoadHouses(ns.PricebookHouses)
			LoadHistory(ns.PricebookHistory)
			AssertEq(env.Log("pack.rows"), nil, "nothing is packed")
			AssertEq(Pricebook.Get("active").items.data, rows, "the rows of the file")
			AssertEq(_G.AgioPricesCopy.active, Pricebook.Get("active"), "they are saved at once, without a frame")
			AssertEq(Bridge.GetItemPrices("i:765").lowest, 12345, "the own house")
			AssertEq(Bridge.GetItemPrices("i:10057:14299").lowest, 5200, "a variant")
			AssertEq(Bridge.GetHouseItemPrices("neutral", "i:765").salesPerDay, 0.5, "another house")
			AssertEq(Bridge.GetHistoryPoints("i:765").daily[2].lowest, 120, "the history")
			AssertEq(Bridge.GetHouseAsOfHour("horde"), 499650, "the newest hour")
		end)
	end)

	Test("Saved copy: compact rows that are broken or of another version are refused, and the other source answers", function()
		local function Broken(change)
			local tbl = Tables.Active({ base = 9000, date = Day(-1) })
			local rows = assert(PriceRows.Pack(tbl.items.data, 8, function() end))
			change(rows)
			tbl.items.data = rows
			return tbl
		end
		local changes = {
			form = function(r) r.compact = 7 end,
			broken = function(r) r.base.blocks[1] = r.base.blocks[1]:sub(1, -4) end,
		}
		for reason, change in pairs(changes) do
			Fresh(function(env)
				_G.AgioPricesCopy = { format = 1, active = Broken(change) }
				LoadPrices(Tables.Active({ base = 1000, date = Day(-5) }))
				AssertEq(Lowest("active"), 1000, reason .. ": a broken copy, the file answers")
				local data = env.Log("rows.refused", "active") or {}
				AssertEq(data.reason, reason, "the log has the reason")
				AssertEq(data.source, "copy", "and the source")
				env.Reload()
				LoadPrices(Broken(change))
				AssertEq(Lowest("active"), 1000, reason .. ": a broken file, the copy answers")
				env.Reload()
				_G.AgioPricesCopy = nil
				LoadPrices(Broken(change))
				AssertEq(Bridge.GetItemPrices(KEY), nil, reason .. ": nobody has rows, no price and no error")
			end)
		end
	end)

	-- Packing in steps ---------------------------------------------------------------------------------------------------

	-- A clock that moves 1 ms at each look, so a frame ends after a few of them.
	local function SlowClock()
		local ms = 0
		_G.debugprofilestop = function()
			ms = ms + 1
			return ms
		end
	end

	Test("Packing: it runs in many frames, every read is the same meanwhile, and the old copy stays whole until the end", function()
		Fresh(function(env)
			env.Timer()
			SlowClock()
			local before = { format = 1, active = Tables.Active({ base = 2000, date = Day(-4) }) }
			_G.AgioPricesCopy = before
			local file = Tables.Active({ base = 1000, date = Day(-1), hour = (TODAY - 1) * 24, count = 400 })
			LoadPrices(file)
			local frames = 0
			repeat
				AssertEq(_G.AgioPricesCopy, before, "a logout now writes the copy of before")
				AssertEq(before.active.items.data[ID] ~= nil, true, "whole")
				AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "the price is the one of the file")
				AssertEq(Bridge.GetItemPrices("i:990499:77").lowest, 1899, "and of a variant")
				AssertEq(#Bridge.GetHouseItemIds("horde"), 400, "all the items")
				frames = frames + 1
				local more = env.Frame()
				assert(frames < 5000, "the packing ends")
			until not more or PriceRows.IsPacked(file.items.data)
			while env.Frame() do end
			AssertTrue(frames > 20, "it took many frames (" .. frames .. ")")
			AssertTrue(PriceRows.IsPacked(Pricebook.Get("active").items.data), "the rows are packed")
			AssertEq(_G.AgioPricesCopy.active, Pricebook.Get("active"), "the saved table is the published one: one table in memory")
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "the same price after")
			AssertEq(Bridge.GetHouseAsOfHour("horde"), (TODAY - 1) * 24, "and the same hour")
			local data = env.Log("pack.done") or {}
			AssertTrue((data.frames or 0) > 20 and data.longestMs ~= nil, "the log has the frames and the longest one")
		end)
	end)

	Test("Packing: a reload in the middle loses nothing, and it is done again", function()
		Fresh(function(env)
			env.Timer()
			SlowClock()
			_G.AgioPricesCopy = { format = 1, active = Tables.Active({ base = 2000, date = Day(-4) }) }
			LoadPrices(Tables.Active({ base = 1000, date = Day(-1), count = 200 }))
			env.Frame()
			env.Frame()
			env.Reload()
			AssertEq(PriceRows.Get(_G.AgioPricesCopy.active.items.data, ID, nil, 8)[1], 2000, "the copy of before")
			LoadPrices(Tables.Active({ base = 1000, date = Day(-1), count = 200 }))
			while env.Frame() do end
			AssertEq(PriceRows.Get(_G.AgioPricesCopy.active.items.data, ID, nil, 8)[1], 1000, "the new one")
		end)
	end)

	Test("Packing: it waits for the end of the combat", function()
		Fresh(function(env)
			env.Timer()
			SlowClock()
			LoadPrices(Tables.Active({ base = 1000, date = Day(-1), count = 100 }))
			env.Frame()
			env.combat = true
			for _ = 1, 50 do
				env.Frame()
			end
			AssertEq(PriceRows.IsPacked(Pricebook.Get("active").items.data), false, "nothing is done in combat")
			AssertEq(env.queue[1].sec, 1, "it looks again each second, not each frame")
			env.combat = false
			while env.Frame() do end
			AssertTrue(PriceRows.IsPacked(Pricebook.Get("active").items.data), "it goes on after the combat")
		end)
	end)

	Test("Packing: the same rows of the same day take the copy, with no packing", function()
		Fresh(function(env)
			local function Make()
				return Tables.Active({ base = 1000, date = Day(-1), count = 50 })
			end
			LoadPrices(Make())
			local rows = _G.AgioPricesCopy.active.items.data
			AssertEq((env.Log("pack.rows", "active") or {}).result, "packed", "the first time it packs")
			env.Reload()
			LoadPrices(Make())
			AssertEq((env.Log("pack.rows", "active") or {}).result, "same", "the second one it does not")
			AssertEq(Pricebook.Get("active").items.data, rows, "the rows of the copy are in use")
			env.Reload()
			local changed = Make()
			changed.items.data[ID] = "7,8,9,1,1,1,1,"
			LoadPrices(changed)
			AssertEq((env.Log("pack.rows", "active") or {}).result, "packed", "one different price of the same day is packed")
			AssertEq(Lowest("active"), 7, "and the file answers")
		end)
	end)

	Test("Packing: rows that do not fit stay as they are, with a warning, and are saved whole", function()
		Fresh(function(env)
			local tbl = Tables.Active({ base = 1000, date = Day(-1) })
			tbl.items.data[ID + 1] = "5,text"
			LoadPrices(tbl)
			AssertEq(PriceRows.IsPacked(tbl.items.data), false, "not packed")
			AssertEq((env.Log("pack.refused", "active") or {}).reason, "value", "the log says why")
			AssertEq(Lowest("active"), 1000, "every row is read")
			AssertEq(_G.AgioPricesCopy.active, tbl, "and saved")
			env.Reload()
			LoadPrices(nil)
			AssertEq(Lowest("active"), 1000, "it comes back after an update")
		end)
	end)

	-- Limits -------------------------------------------------------------------------------------------------------------

	Test("Saved copy: a table over the limit of constants is not saved, and the copy of before stays", function()
		-- The distinct constants of the table, counted apart from the code.
		local function Constants(tbl, seen)
			for k, v in pairs(tbl) do
				seen[k] = true
				if type(v) == "table" then
					Constants(v, seen)
				elseif type(v) ~= "boolean" then
					seen[v] = true
				end
			end
			return seen
		end
		local function Raw()
			local tbl = Tables.Active({ base = 1000, date = Day(-1), count = 30 })
			tbl.items.data[ID + 1] = "5,text"
			return tbl
		end
		local n = 0
		for _ in pairs(Constants(Raw(), {})) do
			n = n + 1
		end
		Fresh(function()
			SavedPrices.MAX_CONSTANTS = n
			LoadPrices(Raw())
			AssertTrue(_G.AgioPricesCopy ~= nil and _G.AgioPricesCopy.active ~= nil, "at the limit it is saved")
		end)
		Fresh(function(env)
			SavedPrices.MAX_CONSTANTS = n - 1
			local before = Tables.Active({ base = 2000, date = Day(-6) })
			before.items.data = assert(PriceRows.Pack(before.items.data, 8, function() end))
			_G.AgioPricesCopy = { format = 1, active = before }
			LoadPrices(Raw(), { last_check_unix = 5, last_sync_unix = 5 })
			AssertEq(Lowest("active"), 1000, "one over the limit: it is published")
			AssertEq(_G.AgioPricesCopy.active, before, "but the copy of before stays, whole")
			AssertEq(_G.AgioPricesCopy.status.last_check_unix, 5, "the small tables are saved")
			local data, line = env.Log("copy.not_saved", "active")
			AssertEq(data and data.reason, "constants", "the log says why")
			AssertEq(line and line.level, "warn", "as a warning")
		end)
	end)

	Test("Saved copy: a value that the client cannot write is not saved", function()
		for _, value in ipairs({ math.huge, 0 / 0, function() end }) do
			Fresh(function(env)
				LoadPrices(nil, nil, { updated_at = "2026-12-03T19:00:00Z", datasets = { x = value } })
				AssertTrue(Pricebook.Get("extras") ~= nil, "it is published")
				AssertEq(_G.AgioPricesCopy and _G.AgioPricesCopy.extras, nil, "and not saved")
				AssertEq((env.Log("copy.not_saved", "extras") or {}).reason, "value", "the log says why")
			end)
		end
	end)

	-- History host -------------------------------------------------------------------------------------------------------

	Test("Saved copy: the history copy lives in its own addon, whichever loads first, and one constant turns it off", function()
		Fresh(function(env)
			env.onLoad = function(folder)
				-- The client fires ADDON_LOADED inside the load, after it sets the saved global.
				_G.AgioHistoryCopy = _G.AgioHistoryCopy or { format = 1, history = Tables.History({ base = 2000, date = Day(-2) }) }
				Agio.Events.FireWoWEventForTests("ADDON_LOADED", folder)
			end
			LoadHistory(EMPTY_HISTORY)
			AssertEq(table.concat(env.loads, " "), "Agio_HistoryCopy", "it is loaded once, with the history")
			AssertEq(Lowest("history"), 2000, "the copy answers")
			env.Reload()
			env.onLoad = nil
			LoadHistory(EMPTY_HISTORY)
			AssertEq(Lowest("history"), 2000, "the same when its addon was loaded before")
		end)
		Fresh(function(env)
			SavedPrices.KEEP_HISTORY = false
			LoadHistory(Tables.History({ base = 1000, date = Day(-1) }))
			AssertEq(#env.loads, 0, "the addon is never loaded")
			AssertEq(Lowest("history"), 1000, "the file answers")
			AssertEq(_G.AgioHistoryCopy, nil, "nothing is saved")
		end)
		Fresh(function(env)
			env.loadFails = "Agio_HistoryCopy"
			LoadHistory(Tables.History({ base = 1000, date = Day(-1) }))
			AssertEq(Lowest("history"), 1000, "without that addon the file answers")
			AssertEq(PriceRows.IsPacked(Pricebook.Get("history").items), true, "and is packed")
		end)
	end)

	Test("Saved copy: an error in the middle publishes the file and leaves the copy alone", function()
		Fresh(function()
			local before = { format = 1, active = Tables.Active({ base = 2000, date = Day(-1) }) }
			_G.AgioPricesCopy = before
			local real = Agio.PriceDates.IsNewer
			Agio.PriceDates.IsNewer = function() error("broken on purpose") end
			local ok, err = pcall(LoadPrices, Tables.Active({ base = 1000, date = Day(-2) }))
			Agio.PriceDates.IsNewer = real
			AssertTrue(ok, tostring(err))
			AssertEq(Lowest("active"), 1000, "the file answers")
			AssertEq(_G.AgioPricesCopy, before, "the copy is as it was")
		end)
	end)

	-- Realms -------------------------------------------------------------------------------------------------------------

	local function Realm(ruleset, base, date)
		local house = { base = base, date = date or Day(-1) }
		return Tables.Houses({ ruleset = ruleset, houses = { horde = house, alliance = house, neutral = house } })
	end
	-- The realm that Agio Sync is on: us.normal. The character is on env.scope.
	local function CurrentFiles()
		LoadPrices(Tables.Active({ base = 100, date = Day(-1) }))
	end

	Test("Saved copy of the realms: only the realm in use is saved, and the log says which are left out", function()
		Fresh(function(env)
			env.scope = "us.pvp"
			env.onLoad = function(folder)
				if folder == "Agio_Realms" then
					LoadRealms({ Realm("pvp", 1000), Realm("roleplay", 5000), Realm("hardcore", 6000) })
				end
			end
			CurrentFiles()
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "the realm of the character")
			AssertEq(next(_G.AgioRealmsCopy.realms), "us.pvp", "is the one saved")
			AssertEq(next(_G.AgioRealmsCopy.realms, "us.pvp"), nil, "alone")
			AssertEq((env.Log("copy.left_out") or {}).realms, "us.hardcore us.roleplay", "the others are in the log")
			AssertTrue(PriceRows.IsPacked(_G.AgioRealmsCopy.realms["us.pvp"].houses.horde.data), "packed")
			-- An update.
			env.Reload()
			env.onLoad = function() LoadRealms(nil) end
			CurrentFiles()
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "it comes back after an update")
			AssertEq(Bridge.GetHouseItemPrices("neutral", KEY).lowest, 1000, "with its other houses")
			AssertEq(Pricebook.Origin("realms"), "copy", "from the copy")
		end)
	end)

	Test("Saved copy of the realms: a session that does not use them leaves them, and another realm is never shown", function()
		Fresh(function(env)
			env.scope = "us.pvp"
			env.onLoad = function() LoadRealms({ Realm("pvp", 1000) }) end
			CurrentFiles()
			Bridge.GetItemPrices(KEY)
			local copy = _G.AgioRealmsCopy
			-- The main realm: Agio_Realms is not loaded.
			env.Reload()
			env.scope, env.loads = "us.normal", {}
			CurrentFiles()
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 100, "the main realm")
			AssertEq(#env.loads, 0, "nothing is loaded")
			AssertEq(_G.AgioRealmsCopy, copy, "the copy is as it was")
			-- A realm without data anywhere.
			env.Reload()
			env.scope = "us.roleplay"
			env.onLoad = function() LoadRealms(nil) end
			CurrentFiles()
			AssertEq(Bridge.GetItemPrices(KEY), nil, "no price of another realm")
			AssertEq(Bridge.GetHouseItemPrices("neutral", KEY), nil, "in no house")
			AssertTrue(_G.AgioRealmsCopy.realms["us.pvp"] ~= nil, "the copy of the other realm stays")
			-- A realm with data takes its place.
			env.Reload()
			env.onLoad = function() LoadRealms({ Realm("roleplay", 5000) }) end
			CurrentFiles()
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 5000, "the realm of the character")
			AssertEq(_G.AgioRealmsCopy.realms["us.pvp"], nil, "it replaces the other one")
		end)
	end)

	Test("Saved copy of the realms: with the constant on, every realm is saved", function()
		Fresh(function(env)
			SavedPrices.KEEP_OTHER_REALMS = true
			env.scope = "us.pvp"
			env.onLoad = function() LoadRealms({ Realm("pvp", 1000), Realm("roleplay", 5000) }) end
			CurrentFiles()
			Bridge.GetItemPrices(KEY)
			env.Reload()
			env.scope = "us.roleplay"
			env.onLoad = function() LoadRealms(nil) end
			CurrentFiles()
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 5000, "the realm that was not in use")
			AssertTrue(_G.AgioRealmsCopy.realms["us.pvp"] ~= nil, "and the other one stays")
		end)
	end)

	Test("Saved copy of the realms: they wait until the realm of the character is known", function()
		Fresh(function(env)
			env.scope = nil
			LoadRealms({ Realm("pvp", 1000) })
			AssertEq(Pricebook.Get("realms"), nil, "nothing is published before")
			env.scope = "us.pvp"
			AssertTrue(SavedPrices.Settle("Agio_Realms"), "it is settled later")
			AssertTrue(Pricebook.Get("realms") ~= nil, "and published")
			AssertEq(SavedPrices.Settle("Agio_Realms"), false, "once")
		end)
	end)

	Test("Raw files only: an Agio Sync that is never updated has prices, houses, history, realms and a copy of them", function()
		-- The rows of an item as the oldest Agio Sync wrote them: a table, not a text.
		local function TableRows(data)
			for key, row in pairs(data) do
				data[key] = Agio.PackedRow.Decode(row, #Tables.COLUMNS)
			end
		end
		for _, form in ipairs({ "text", "table" }) do
			for _, scope in ipairs({ "us.normal", "us.pvp" }) do
				Fresh(function(env)
					env.scope = scope
					env.Timer()
					local full = true
					local function Files()
						local active = Tables.Active({ base = 100, date = Day(-1), hour = (TODAY - 1) * 24 })
						local houses = Tables.Houses({ houses = {
							alliance = { base = 200, date = Day(-1) }, neutral = { base = 300, date = Day(-1) },
						} })
						local realm = Realm("pvp", 1000)
						if form == "table" then
							active.items.packed = nil
							TableRows(active.items.data)
							for _, book in ipairs({ houses, realm }) do
								for _, house in pairs(book.houses) do
									TableRows(house.data)
								end
							end
						end
						return active, houses, realm
					end
					-- The client loads the addon that the core asks for.
					env.onLoad = function(folder)
						local _, houses, realm = Files()
						if folder == "Agio_Houses" then
							LoadHouses(full and houses or EMPTY_HOUSES)
						elseif folder == "Agio_Realms" then
							LoadRealms(full and { realm } or {})
						end
					end
					local ruleset = scope:match("%.(.+)$")
					local function Login()
						env.Reload()
						LoadPrices(full and Files() or {})
						LoadHistory(full and Tables.History({ base = 400, date = Day(-1), ruleset = ruleset }) or EMPTY_HISTORY)
					end
					local function Answers()
						local out = {}
						local function Add(name, row)
							AssertTrue(row ~= nil, form .. ", " .. scope .. ": " .. name .. " answers")
							for _, field in ipairs({ "lowest", "typical", "longTerm", "recent", "salesPerDay", "listings", "asOfDay", "asOfHour" }) do
								out[#out + 1] = name .. "." .. field .. "=" .. tostring(row[field])
							end
						end
						Add("own", Bridge.GetItemPrices(KEY))
						Add("variant", Bridge.GetItemPrices(KEY .. ":77"))
						Add("alliance", Bridge.GetHouseItemPrices("alliance", KEY))
						Add("neutral", Bridge.GetHouseItemPrices("neutral", KEY))
						out[#out + 1] = "sold=" .. tostring(Bridge.GetHouseSalesPerDay("neutral", ID))
						out[#out + 1] = "ids=" .. table.concat(Bridge.GetHouseItemIds("neutral"), ",")
						local points = Bridge.GetHistoryPoints(KEY)
						AssertTrue(points ~= nil, form .. ", " .. scope .. ": the history answers")
						for _, list in ipairs({ points.hourly, points.daily }) do
							for _, point in ipairs(list) do
								out[#out + 1] = ("%s:%s:%s:%s"):format(point.key, tostring(point.lowest), tostring(point.typical), tostring(point.listings))
							end
						end
						return table.concat(out, " ")
					end
					Login()
					local raw = Answers()
					AssertTrue(raw:find(scope == "us.normal" and "own.lowest=100 " or "own.lowest=1000 ", 1, true) ~= nil, "the right realm: " .. raw)
					while env.Frame() do end
					local house = Pricebook.Get("history")
					AssertTrue(PriceRows.IsPacked(house.items), "the history was packed")
					AssertEq(Answers(), raw, form .. ", " .. scope .. ": the same after the packing")
					-- The addon is updated: every file is empty.
					full = false
					Login()
					while env.Frame() do end
					AssertEq(Answers(), raw, form .. ", " .. scope .. ": the same from the copy")
					for _, kind in ipairs(scope == "us.normal" and { "active", "houses", "history" } or { "realms", "history" }) do
						AssertEq(Pricebook.Origin(kind), "copy", form .. ", " .. scope .. ": " .. kind .. " is the copy")
					end
				end)
			end
		end
	end)

	-- Where it is saved, and whole sessions --------------------------------------------------------------------------------

	Test("Saved copy: no copy is in the saved file of an addon that holds data of the player", function()
		local owners = { Agio_Prices = "AgioPricesCopy", Agio_Houses = "AgioHousesCopy", Agio_Realms = "AgioRealmsCopy", Agio_HistoryCopy = "AgioHistoryCopy" }
		for _, folder in ipairs({ "Agio", "Agio_AH", "Agio_Accounting", "Agio_Mail", "Agio_Tooltips", "Agio_Professions", "Agio_Farm", "Agio_Deals",
			"Agio_History", "Agio_Import", "Agio_Prices", "Agio_Houses", "Agio_Realms", "Agio_HistoryCopy" }) do
			local fh = assert(io.open(folder .. "/" .. folder .. ".toc", "r"))
			local saved = (fh:read("*a"):match("## SavedVariables:%s*([^\r\n]+)") or "")
			fh:close()
			if owners[folder] then
				AssertEq(saved, owners[folder], folder .. ": only the copy")
			else
				AssertEq(saved:match("Copy"), nil, folder .. ": no copy")
			end
		end
	end)

	Test("Saved copy: the sessions of a player across updates, in the client's load order", function()
		-- Six sessions with updates, and the same player without Agio Sync.
		local now = _G.time()
		local with, without = _G.TestClientOrder("copy", 6, now), _G.TestClientOrder("player", 6, now)
		for _, name in ipairs({ "AgioDB", "AgioHistoryStore", "AgioHistoryUsual", "AgioItemDB", "AgioDisenchantDB" }) do
			local function Saved(text)
				local from = text:find('["' .. name .. '"]=', 1, true)
				local to = from and text:find(',["Agio', from + 1, true) or #text
				return from and text:sub(from, to) or nil
			end
			AssertEq(Saved(with), Saved(without), name .. ": the player's own data, byte for byte")
		end
		AssertTrue(with:find('["AgioHistoryStore"]=', 1, true) ~= nil, "the player has data")
		for _, name in ipairs({ "AgioPricesCopy", "AgioHousesCopy", "AgioHistoryCopy" }) do
			AssertTrue(with:find('["' .. name .. '"]=', 1, true) ~= nil, name .. " is on disk")
			AssertEq(without:find('["' .. name .. '"]=', 1, true), nil, name .. " only with Agio Sync")
		end
	end)
end
