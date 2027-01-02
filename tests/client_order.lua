-- Offline test of the load order of the WoW client for saved data (SavedVariables).
--
-- The client loads an addon this way: it runs the addon's files, then it sets each saved global to the table read from
-- disk (a fresh table, when the account has saved data), then it fires ADDON_LOADED for the addon. At logout it writes
-- the saved globals back to disk. A module that reads or creates its saved global while its files run, or that keeps a
-- reference to it, loses what it writes after the client has replaced the global. This is the class of bug this test
-- catches, for every module with saved data.
--
-- Each scenario runs in three sessions, each one its own luajit process (a clean global state), because the files of an
-- addon can only run once per process:
--   session 1: no saved data yet. The scenario writes its data, then logs out (the saved globals are serialized).
--   session 2: the saved globals are restored as fresh tables. The scenario checks session 1's data, writes more, logs out.
--   session 3: the saved globals are restored again. The scenario checks the data of sessions 1 and 2.
-- The parent (run by tests/run.lua) runs the three sessions in order and reads the result line of each one.
--
-- A session is this file run as a script, with the scenario and the state file as arguments:
--   luajit ../tests/client_order.lua session <scenario> <1|2|3> <state file>
-- From addons/. The files of the core and of the addon are the real ones; the client API is the one of the sandbox
-- (scripts/wow_sandbox.lua) plus the event frames below. The files of Agio Sync (pricebook_*.lua) come from the scenario, or from the
-- package, where they are empty: that is an install right after an update. An addon that a session does not load keeps its
-- saved data, as in the client.

local ioOpen, osExit, loadChunk, osTmpName, osRemove, ioPopen, osExecute =
	io.open, os.exit, loadfile, os.tmpname, os.remove, io.popen, os.execute

local CORE_FILES = {
	"Agio/Core/Strings.lua",
	"Agio/Core/Init.lua",
	"Agio/Core/Enums.lua",
	"Agio/Core/Log.lua",
	"Agio/Core/Json.lua",
	"Agio/Core/Events.lua",
	"Agio/Core/FrameJobs.lua",
	"Agio/Core/Modules.lua",
	"Agio/Core/ErrorReport.lua",
	"Agio/Core/OpenTiming.lua",
	"Agio/Core/LocalTime.lua",
	"Agio/Core/Money.lua",
	"Agio/Core/Client.lua",
	"Agio/Core/ItemKey.lua",
	"Agio/Core/ItemInfo.lua",
	"Agio/Core/Contracts.lua",
	"Agio/Core/GridColumns.lua",
	"Agio/Core/PriceDownload.lua",
	"Agio/Core/DataRetention.lua",
	"Agio/Core/SniperSelection.lua",
	"Agio/UI/Theme/TokensData.lua",
	"Agio/UI/Theme/SkinFormat.lua",
	"Agio/UI/Theme/Skins.lua",
	"Agio/Core/ConfigSchema.lua",
	"Agio/Core/Config.lua",
	"Agio/Core/PackedRow.lua",
	"Agio/Core/PriceRows.lua",
	"Agio/Core/PriceDates.lua",
	"Agio/Core/Pricebook.lua",
	"Agio/Core/SavedPrices.lua",
	"Agio/Core/HistoryStore.lua",
	"Agio/Core/HistoryWanted.lua",
	"Agio/Core/PriceLatest.lua",
	"Agio/Core/HouseLatest.lua",
	"Agio/Core/Imports.lua",
	"Agio/Core/PriceEngine.lua",
}

local SERIES = "us.normal.horde"

-- The modules with saved data, as the client loads them (TOC order). `saved` lists the saved globals of the TOC.
-- `sync` names the files of Agio Sync: a scenario gives them (syncFile), else the ones of the package run.
local MODULES = {
	core = {
		name = "Agio",
		files = CORE_FILES,
		saved = { "AgioDB", "AgioLogDB", "AgioItemDB", "AgioDisenchantDB" },
	},
	history = {
		name = "Agio_History",
		loadOnDemand = true,
		files = {
			"Agio_History/HistoryCodec.lua",
			"Agio_History/History365.lua",
			"Agio_History/UsualPrice.lua",
			"Agio_History/PricebookPublish.lua",
		},
		sync = { "Agio_History/pricebook_history.lua" },
		saved = { "AgioHistoryStore", "AgioHistoryUsual" },
	},
	prices = {
		name = "Agio_Prices",
		sync = { "Agio_Prices/pricebook_active.lua", "Agio_Prices/pricebook_status.lua", "Agio_Prices/pricebook_extras.lua" },
		files = { "Agio_Prices/Publish.lua" },
		saved = { "AgioPricesCopy" },
	},
	houses = {
		name = "Agio_Houses",
		loadOnDemand = true,
		sync = { "Agio_Houses/pricebook_houses.lua" },
		files = { "Agio_Houses/Publish.lua" },
		saved = { "AgioHousesCopy" },
	},
	historyCopy = {
		name = "Agio_HistoryCopy",
		loadOnDemand = true,
		files = { "Agio_HistoryCopy/HistoryCopy.lua" },
		saved = { "AgioHistoryCopy" },
	},
}
-- The core files of the scenarios that read the prices of Agio Sync through the real market provider.
local PROVIDER_FILES = {
	"Agio/Adapters/AddonsAdapter.lua",
	"Agio/Core/WebPrices.lua",
	"Agio/Adapters/MarketProviderAdapter.lua",
	"Agio/Core/Sync.lua",
}

-- ---------------------------------------------------------------------------
-- The scenarios: what each session writes and checks. A check fails with error().
-- ---------------------------------------------------------------------------

local ITEM_A, ITEM_B = "i:1001", "i:1002"

local function Expect(cond, msg)
	if not cond then
		error(msg, 0)
	end
end

-- The player's own records: what a session writes, and what a later one finds.
local function PlayerRecords()
	local Agio = _G.Agio
	local Store, H = Agio.HistoryStore, Agio.History365
	local today, hour = Store.TodayKey(), Store.HourKey()

	local function Write(key, price)
		H.MarkViewed(key)
		H.RecordSnapshot(key, price, price + 20, price + 10, today)
		H.BufferHourly(key, price + 30, hour)
		H.FlushHourly(today, hour)
		Expect(Agio.UsualPrice.RecordFor("neutral", key, price + 5), "usual price not stored for " .. key)
		Expect(Agio.UsualPrice.MarkScanDay("neutral"), "usual scan day not stored")
	end

	local function Check(key, price)
		local db = H.EnsureDB()
		Expect(db.viewed[key] == today, key .. ": the view day is not in the saved store")
		local days = H.ReadRecords("prices", SERIES, key)
		Expect(days[today] ~= nil, key .. ": the daily price of today is not in the saved store")
		local hourly = H.ReadRecords("hourly", SERIES, key)
		Expect(hourly[hour] ~= nil, key .. ": the hourly price is not in the saved store")
		local usual = Agio.UsualPrice.Get("neutral", key)
		Expect(usual == price + 5, key .. ": the usual price is " .. tostring(usual) .. ", expected " .. tostring(price + 5))
	end
	return Write, Check
end

local Tables = nil -- tests/fixtures/sync_tables.lua, read before the sandbox closes

local SCENARIOS = {
	history = function(session)
		local Agio = _G.Agio
		local Store = Agio.HistoryStore
		-- The client loads Agio_History when the Auction House needs it: the real path, through the client's loader.
		Expect(Store.Ensure("test") == true, "Agio_History did not load")
		local Write, Check = PlayerRecords()
		if session == 1 then
			Write(ITEM_A, 100)
		elseif session == 2 then
			Check(ITEM_A, 100)
			Write(ITEM_B, 200)
		else
			Check(ITEM_A, 100)
			Check(ITEM_B, 200)
		end
	end,

	-- The saved copy of the Agio Sync tables. Sessions 1, 4 and 5 have the files of Agio Sync (4 and 5 newer ones); 2, 3 and 6
	-- have the ones of the package, as after an update or a new install. Session 2 does not open the other houses, and it
	-- loads the addon of the history copy before the history.
	copy = function(session)
		local Agio = _G.Agio
		local Bridge = Agio.MarketProvider
		local base = session >= 4 and 4000 or 1000
		local function Lowest(what, row)
			Expect(row and row.lowest == base, ("session %d, %s: the lowest is %s, expected %d"):format(session, what, tostring(row and row.lowest), base))
		end
		Lowest("own house", Bridge.GetItemPrices("i:990100"))
		Lowest("own house, a variant without a row", Bridge.GetItemPrices("i:990100:5"))
		Expect(Bridge.GetStats().downloadTime == base * 100000, "session " .. session .. ": the date of the last sync")
		if session ~= 2 then
			Lowest("neutral house", Bridge.GetHouseItemPrices("neutral", "i:990100"))
			Expect(Bridge.GetHouseAsOfDay("neutral") == Agio.PriceDates.DayOfIso(base == 1000 and "2026-12-10" or "2026-12-12"), "the day of the house")
		else
			Expect(_G.C_AddOns.LoadAddOn("Agio_HistoryCopy") == true, "the addon of the history copy")
		end
		Expect(Agio.HistoryStore.Ensure("test") == true, "Agio_History did not load")
		local points = Bridge.GetHistoryPoints("i:990100")
		Expect(points and points.daily[1].lowest == base, "session " .. session .. ": the history")
		local Write, Check = PlayerRecords()
		for before = 1, session - 1 do
			Check("i:" .. (1000 + before), before * 100)
		end
		Write("i:" .. (1000 + session), session * 100)
	end,
}
-- The same player without any copy and without the files of Agio Sync: only the player's own data is written.
SCENARIOS.player = function(session)
	Expect(_G.Agio.HistoryStore.Ensure("test") == true, "Agio_History did not load")
	local Write = PlayerRecords()
	Write("i:" .. (1000 + session), session * 100)
end

-- The files of Agio Sync that a session of the copy scenario has, nil for the ones of the package.
local function SyncFile(path, session)
	if session == 2 or session == 3 or session == 6 then
		return nil
	end
	local base, date = 1000, "2026-12-10"
	if session >= 4 then
		base, date = 4000, "2026-12-12"
	end
	local opts = { base = base, date = date }
	if path == "Agio_Prices/pricebook_active.lua" then
		return "PricebookData", Tables.Active(opts)
	elseif path == "Agio_Prices/pricebook_status.lua" then
		return "PricebookClientStatus", { state = "running", last_check_unix = base * 100000, last_sync_unix = base * 100000 }
	elseif path == "Agio_Houses/pricebook_houses.lua" then
		return "PricebookHouses", Tables.Houses({ houses = { neutral = opts } })
	elseif path == "Agio_History/pricebook_history.lua" then
		return "PricebookHistory", Tables.History(opts)
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Session: the client's order (files, saved globals, ADDON_LOADED, login, logout)
-- ---------------------------------------------------------------------------

local function Serialize(v, out)
	local t = type(v)
	if t == "table" then
		local keys = {}
		for k in pairs(v) do
			keys[#keys + 1] = k
		end
		table.sort(keys, function(a, b)
			if type(a) == type(b) then
				return a < b
			end
			return type(a) == "number"
		end)
		out[#out + 1] = "{"
		for i = 1, #keys do
			out[#out + 1] = "["
			Serialize(keys[i], out)
			out[#out + 1] = "]="
			Serialize(v[keys[i]], out)
			out[#out + 1] = ","
		end
		out[#out + 1] = "}"
	elseif t == "string" then
		out[#out + 1] = string.format("%q", v)
	elseif t == "number" then
		out[#out + 1] = string.format("%.17g", v)
	elseif t == "boolean" then
		out[#out + 1] = tostring(v)
	else
		error("the saved data holds a " .. t .. ", the client cannot write it", 0)
	end
end

local function RunSession(scenario, session, statePath, now)
	Tables = assert(loadChunk("../tests/fixtures/sync_tables.lua"))()
	local Sandbox = assert(loadChunk("../scripts/wow_sandbox.lua"))()
	Sandbox.InstallClock()
	if now then
		local realDate, realTime = _G.date, _G.time
		_G.time = function(t)
			return t and realTime(t) or now
		end
		_G.date = function(fmt, t)
			return realDate(fmt, t or now)
		end
	end
	-- From here on the addon code runs as in the client: no os, io, require, package, dofile or loadfile.
	Sandbox.Seal()

	-- The state file of the previous logout (empty for session 1: the account has no saved data yet).
	local stateText = ""
	local fh = ioOpen(statePath, "rb")
	if fh then
		stateText = fh:read("*a") or ""
		fh:close()
	end

	-- Event frames: the client delivers an event to every frame that registered it.
	local frames = {}
	local FrameMethods = {}
	function FrameMethods:RegisterEvent(event)
		self.events[event] = true
	end
	function FrameMethods:UnregisterEvent(event)
		self.events[event] = nil
	end
	function FrameMethods:SetScript(name, fn)
		self.scripts[name] = fn
	end
	function FrameMethods:GetScript(name)
		return self.scripts[name]
	end
	_G.CreateFrame = function(_, name)
		local frame = setmetatable({ name = name, events = {}, scripts = {} }, { __index = FrameMethods })
		frames[#frames + 1] = frame
		if name then
			_G[name] = frame
		end
		return frame
	end
	local function FireEvent(event, ...)
		for i = 1, #frames do
			local frame = frames[i]
			if frame.events[event] and frame.scripts.OnEvent then
				frame.scripts.OnEvent(frame, event, ...)
			end
		end
	end

	local spaces = {} -- addon name -> its namespace
	local loaded = {}
	-- The saved globals of the state file (fresh tables each time: the text is read again).
	local function SavedFromState()
		if stateText == "" then
			return nil
		end
		local chunk = assert(loadstring(stateText, "state"))
		return chunk()
	end

	-- The client's load of one addon: its files run first, then its saved globals are set, then ADDON_LOADED fires.
	local function ClientLoad(mod)
		local ns = {}
		spaces[mod.name] = ns
		for _, path in ipairs(mod.sync or {}) do
			local field, value
			if scenario.provider then
				field, value = SyncFile(path, session)
			end
			if field then
				ns[field] = value
			else
				assert(loadChunk(path))(mod.name, ns)
			end
		end
		for _, path in ipairs(mod.files) do
			local fn = assert(loadChunk(path))
			fn(mod.name, ns)
		end
		if mod.name == "Agio" and scenario.provider then
			for _, path in ipairs(PROVIDER_FILES) do
				assert(loadChunk(path))(mod.name, ns)
			end
			_G.Agio.MarketProvider.GetActiveSeriesId = function()
				return SERIES
			end
			_G.Agio.MarketProvider.GetActiveRegionRuleset = function()
				return "us.normal"
			end
			_G.Agio.Config.Get = (function(real)
				return function(key, ...)
					return key == "priceDownload" and _G.Agio.PriceDownload.Preset("full") or real(key, ...)
				end
			end)(_G.Agio.Config.Get)
		elseif mod.name == "Agio" then
			-- The market provider of the client (the active series is the one the tests use; no realm data here).
			_G.Agio.MarketProvider = {
				GetActiveSeriesId = function()
					return SERIES
				end,
				GetActiveRegionRuleset = function()
					return "us.normal"
				end,
				GetItemPrices = function()
					return nil
				end,
			}
		end
		local state = SavedFromState()
		if state then
			for _, name in ipairs(mod.saved) do
				if state[name] ~= nil then
					_G[name] = state[name]
				end
			end
		end
		loaded[mod.name] = true
		FireEvent("ADDON_LOADED", mod.name)
	end

	_G.C_AddOns = {
		LoadAddOn = function(name)
			if loaded[name] then
				return true
			end
			for _, mod in pairs(MODULES) do
				if mod.loadOnDemand and mod.name == name then
					ClientLoad(mod)
					return true
				end
			end
			return false, "MISSING"
		end,
	}
	_G.AgioDB, _G.AgioLogDB, _G.AgioItemDB, _G.AgioDisenchantDB = nil, nil, nil, nil
	_G.AgioHistoryStore, _G.AgioHistoryUsual = nil, nil

	local result = { ok = false }
	local function Finish()
		local out = {}
		local state = {}
		local values = {}
		local before = SavedFromState() or {}
		for _, m in pairs(MODULES) do
			for _, name in ipairs(m.saved) do
				-- The saved file of an addon that was not loaded is not written: it keeps what it had.
				local value = before[name]
				if loaded[m.name] then
					value = _G[name]
				end
				if type(value) == "table" then
					state[#state + 1] = name
					values[name] = value
				end
			end
		end
		table.sort(state)
		local body = {}
		for i = 1, #state do
			body[#body + 1] = "[" .. string.format("%q", state[i]) .. "]="
			Serialize(values[state[i]], body)
			body[#body + 1] = ","
		end
		out[#out + 1] = "return {" .. table.concat(body) .. "}"
		local f = assert(ioOpen(statePath, "wb"))
		f:write(table.concat(out))
		f:close()
	end

	-- Log in: the core loads, the login fires, the scenario runs, the client logs out.
	local ok, err = pcall(function()
		ClientLoad(MODULES.core)
		if scenario.provider then
			ClientLoad(MODULES.prices)
		end
		FireEvent("PLAYER_LOGIN")
		scenario.run(session)
	end)
	FireEvent("PLAYER_LOGOUT")
	pcall(Finish)
	if ok then
		result.ok = true
	else
		result.error = tostring(err)
	end
	return result
end

-- ---------------------------------------------------------------------------
-- Entry points
-- ---------------------------------------------------------------------------

if arg and arg[1] == "session" then
	local name, session, statePath, now = arg[2], tonumber(arg[3]), arg[4], tonumber(arg[5])
	local scenario = SCENARIOS[name]
	if not scenario or not session or not statePath then
		io.stderr:write("usage: luajit client_order.lua session <scenario> <1|2|3> <state file>\n")
		osExit(2)
	end
	local result = RunSession({
		provider = name == "copy",
		run = scenario,
	}, session, statePath, now)
	if result.ok then
		print("CLIENT_ORDER_RESULT ok=1")
		osExit(0)
	end
	print("CLIENT_ORDER_RESULT ok=0 " .. (result.error or ""))
	osExit(1)
end

-- Parent: run by tests/run.lua with its Test, AssertEq and AssertTrue.
return function(Test, AssertEq, AssertTrue)
	-- Runs the sessions of a scenario in order, each one with the saved data of the one before. Returns what is on disk at the end.
	-- Global: tests/saved_prices.lua uses it too.
	-- With `now` the clock of every session stands still there, so two runs write the same dates.
	_G.TestClientOrder = function(scenario, count, now)
		local state = osTmpName()
		for session = 1, count do
			local cmd = string.format('luajit ../tests/client_order.lua session %s %d "%s" %s 2>&1', scenario, session, state, now or "")
			local pipe = assert(ioPopen(cmd), "the session cannot start")
			local out = pipe:read("*a") or ""
			pipe:close()
			if not out:match("CLIENT_ORDER_RESULT ok=1") then
				osRemove(state)
				error("session " .. session .. " failed: " .. out:gsub("\n", " | "), 0)
			end
		end
		local fh = assert(ioOpen(state, "rb"))
		local text = fh:read("*a")
		fh:close()
		osRemove(state)
		return text
	end

	Test("Client load order: Agio_History keeps its daily, hourly, viewed and usual prices across sessions", function()
		AssertTrue(#_G.TestClientOrder("history", 3) > 0, "three sessions ran")
	end)
end
