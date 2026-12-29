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
-- (scripts/wow_sandbox.lua) plus the event frames below. Sync data files (pricebook_*.lua) are not loaded: the scenarios
-- do not use them.

local ioOpen, osExit, loadChunk, osTmpName, osRemove, ioPopen, osExecute =
	io.open, os.exit, loadfile, os.tmpname, os.remove, io.popen, os.execute

local CORE_FILES = {
	"Agio/Core/Strings.lua",
	"Agio/Core/Init.lua",
	"Agio/Core/Enums.lua",
	"Agio/Core/Log.lua",
	"Agio/Core/Json.lua",
	"Agio/Core/Events.lua",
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
	"Agio/Core/HistoryStore.lua",
	"Agio/Core/HistoryWanted.lua",
	"Agio/Core/PriceLatest.lua",
	"Agio/Core/HouseLatest.lua",
	"Agio/Core/Imports.lua",
	"Agio/Core/PriceEngine.lua",
}

local SERIES = "us.normal.horde"

-- The modules with saved data, as the client loads them (TOC order). `saved` lists the saved globals of the TOC.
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
		},
		saved = { "AgioHistoryStore", "AgioHistoryUsual" },
	},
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

local SCENARIOS = {
	history = function(session, env)
		local Agio = _G.Agio
		local Store = Agio.HistoryStore
		-- The client loads Agio_History when the Auction House needs it: the real path, through the client's loader.
		Expect(Store.Ensure("test") == true, "Agio_History did not load")
		local H = Agio.History365
		local today = Store.TodayKey()
		local hour = Store.HourKey()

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
}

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

local function RunSession(scenario, session, statePath)
	local Sandbox = assert(loadChunk("../scripts/wow_sandbox.lua"))()
	Sandbox.InstallClock()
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

	local ns = {}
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
		for _, path in ipairs(mod.files) do
			local fn = assert(loadChunk(path))
			fn(mod.name, ns)
		end
		if mod.name == "Agio" then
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

	local mod = assert(MODULES[scenario.module])
	local result = { ok = false }
	local function Finish()
		local out = {}
		local state = {}
		for _, m in pairs(MODULES) do
			for _, name in ipairs(m.saved) do
				if type(_G[name]) == "table" then
					state[#state + 1] = name
				end
			end
		end
		table.sort(state)
		local body = {}
		for i = 1, #state do
			body[#body + 1] = "[" .. string.format("%q", state[i]) .. "]="
			Serialize(_G[state[i]], body)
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
		FireEvent("PLAYER_LOGIN")
		scenario.run(session, ns)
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
	local name, session, statePath = arg[2], tonumber(arg[3]), arg[4]
	local scenario = SCENARIOS[name]
	if not scenario or not session or not statePath then
		io.stderr:write("usage: luajit client_order.lua session <scenario> <1|2|3> <state file>\n")
		osExit(2)
	end
	local result = RunSession({
		module = name == "history" and "history" or "core",
		run = scenario,
	}, session, statePath)
	if result.ok then
		print("CLIENT_ORDER_RESULT ok=1")
		osExit(0)
	end
	print("CLIENT_ORDER_RESULT ok=0 " .. (result.error or ""))
	osExit(1)
end

-- Parent: run by tests/run.lua with its Test, AssertEq and AssertTrue.
return function(Test, AssertEq, AssertTrue)
	Test("Client load order: Agio_History keeps its daily, hourly, viewed and usual prices across sessions", function()
		local state = osTmpName()
		local sessions = {}
		for session = 1, 3 do
			local cmd = string.format('luajit ../tests/client_order.lua session history %d "%s" 2>&1', session, state)
			local pipe = assert(ioPopen(cmd), "the session cannot start")
			local out = pipe:read("*a") or ""
			pipe:close()
			sessions[session] = out
			local line = out:match("CLIENT_ORDER_RESULT ok=1")
			if not line then
				osRemove(state)
				error("session " .. session .. " failed: " .. out:gsub("\n", " | "), 0)
			end
		end
		osRemove(state)
		AssertTrue(#sessions == 3, "three sessions ran")
	end)
end
