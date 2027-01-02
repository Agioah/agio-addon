-- Saved results store for Agio_LiveTests (AgioLiveTestsDB).
-- Keeps the last 20 runs with a plain, stable shape and NO character, realm or account names.

local _, LT = ...
LT = LT or {}

local Store = {}
LT.Store = Store

Store.SCHEMA = 1
Store.MAX_RUNS = 20
Store.MAX_RECORDINGS = 3

local function GetDB()
	if type(_G.AgioLiveTestsDB) ~= "table" then
		_G.AgioLiveTestsDB = { schema = Store.SCHEMA, runs = {}, recordings = {} }
	end
	local db = _G.AgioLiveTestsDB
	if db.schema ~= Store.SCHEMA then
		db.schema = Store.SCHEMA
	end
	if type(db.runs) ~= "table" then
		db.runs = {}
	end
	if type(db.recordings) ~= "table" then
		db.recordings = {}
	end
	return db
end

--- Returns the current timestamp string without personal data.
---@return string
function Store.NowDate()
	if type(_G.date) == "function" then
		local ok, val = pcall(_G.date, "!%Y-%m-%d %H:%M:%S")
		if ok and type(val) == "string" then
			return val
		end
	end
	if type(_G.time) == "function" then
		local ok, val = pcall(_G.time)
		if ok and type(val) == "number" then
			return tostring(val)
		end
	end
	return "0"
end

--- Reads the installed Agio version via TOC metadata or namespace.
---@return string
function Store.AgioVersion()
	if _G.C_AddOns and type(_G.C_AddOns.GetAddOnMetadata) == "function" then
		local ok, ver = pcall(_G.C_AddOns.GetAddOnMetadata, "Agio", "Version")
		if ok and type(ver) == "string" and ver ~= "" then
			return ver
		end
	end
	if type(_G.GetAddOnMetadata) == "function" then
		local ok, ver = pcall(_G.GetAddOnMetadata, "Agio", "Version")
		if ok and type(ver) == "string" and ver ~= "" then
			return ver
		end
	end
	local agio = _G.Agio
	if agio and type(agio.VERSION) == "string" and agio.VERSION ~= "" then
		return agio.VERSION
	end
	return "unknown"
end

--- Reads the WoW client build number without personal data.
---@return string
function Store.ClientBuild()
	if type(_G.GetBuildInfo) == "function" then
		local ok, _, build = pcall(_G.GetBuildInfo)
		if ok and build ~= nil then
			return tostring(build)
		end
	end
	return "unknown"
end

--- Copies flat scalar numbers/strings/booleans so saved results stay plain and stable.
---@param src table|nil
---@return table
local function CleanNumbers(src)
	local out = {}
	if type(src) ~= "table" then
		return out
	end
	for k, v in pairs(src) do
		local tv = type(v)
		if (type(k) == "string" or type(k) == "number") and (tv == "number" or tv == "string" or tv == "boolean") then
			out[tostring(k)] = v
		end
	end
	return out
end

--- Saves a run record and keeps only the last MAX_RUNS (20) runs.
---@param run table
---@return table savedRun
function Store.SaveRun(run)
	local db = GetDB()
	local totals = { pass = 0, fail = 0, na = 0, skipped = 0 }
	local cleanResults = {}
	local list = type(run.results) == "table" and run.results or {}
	for i = 1, #list do
		local r = list[i]
		local status = tostring(r.status or "fail")
		if status == "pass" then
			totals.pass = totals.pass + 1
		elseif status == "na" then
			totals.na = totals.na + 1
		elseif status == "skipped" or status == "stopped" then
			totals.skipped = totals.skipped + 1
		else
			totals.fail = totals.fail + 1
		end
		cleanResults[i] = {
			name = tostring(r.name or ""),
			code = tostring(r.code or ""),
			revision = tonumber(r.revision) or 1,
			status = status,
			reason = tostring(r.reason or ""),
			numbers = CleanNumbers(r.numbers),
		}
	end
	local record = {
		date = tostring(run.date or Store.NowDate()),
		agioVersion = tostring(run.agioVersion or Store.AgioVersion()),
		clientBuild = tostring(run.clientBuild or Store.ClientBuild()),
		fingerprintOk = run.fingerprintOk ~= false,
		totals = totals,
		results = cleanResults,
	}
	db.runs[#db.runs + 1] = record
	while #db.runs > Store.MAX_RUNS do
		table.remove(db.runs, 1)
	end
	return record
end

--- Returns the saved runs array (oldest first).
---@return table[]
function Store.GetRuns()
	return GetDB().runs
end

--- Returns the latest saved run, or nil if none.
---@return table|nil
function Store.GetLatestRun()
	local runs = GetDB().runs
	return runs[#runs]
end

--- Returns the most recent result entry for a given check name (and optionally code).
---@param name string
---@return table|nil
function Store.GetLastResult(name)
	local runs = GetDB().runs
	for i = #runs, 1, -1 do
		local results = runs[i].results
		if type(results) == "table" then
			for j = #results, 1, -1 do
				if results[j].name == name then
					return results[j]
				end
			end
		end
	end
	return nil
end

--- Saves or clears pending state for guided multi-turn checks (e.g. scan-close-arriving).
---@param key string
---@param value any
function Store.SetPending(key, value)
	local db = GetDB()
	if value == nil then
		if type(db.pending) == "table" then
			db.pending[key] = nil
		end
		return
	end
	if type(db.pending) ~= "table" then
		db.pending = {}
	end
	db.pending[key] = value
end

---@param key string
---@return any
function Store.GetPending(key)
	local db = GetDB()
	return type(db.pending) == "table" and db.pending[key] or nil
end

--- Saves a traffic recording and keeps only the last MAX_RECORDINGS (3).
---@param rec table
---@return table savedRecording
function Store.SaveRecording(rec)
	local db = GetDB()
	local cleanLines = {}
	local src = type(rec.lines) == "table" and rec.lines or {}
	for i = 1, #src do
		cleanLines[i] = tostring(src[i])
	end
	local record = {
		date = tostring(rec.date or Store.NowDate()),
		agioVersion = tostring(rec.agioVersion or Store.AgioVersion()),
		clientBuild = tostring(rec.clientBuild or Store.ClientBuild()),
		reason = tostring(rec.reason or "manual"),
		lines = cleanLines,
	}
	db.recordings[#db.recordings + 1] = record
	while #db.recordings > Store.MAX_RECORDINGS do
		table.remove(db.recordings, 1)
	end
	return record
end

--- Returns saved recordings (oldest first).
---@return table[]
function Store.GetRecordings()
	return GetDB().recordings
end

--- Returns the latest saved recording, or nil if none.
---@return table|nil
function Store.GetLatestRecording()
	local list = GetDB().recordings
	return list[#list]
end
