local Agio = _G.Agio or {}
_G.Agio = Agio

-- QA memory report (Agio_QA, development only): where the core's memory goes, by root. It estimates the size of every
-- table and string reachable from the addon's roots (the pricebook tables, the saved variables and the module namespaces),
-- calibrates the estimate against the client's real cost of a table, and compares the total with the memory the client
-- measures for the Agio addons. The walk runs in slices (a frame each) so the game does not freeze. The window that shows
-- the report is UI/MemoryWindow.lua (Agio.QA.Memory.Open).
local QA = Agio.QA or {}
Agio.QA = QA

local Memory = QA.Memory or {}
QA.Memory = Memory

local LOG = "qa"
local SLICE_OBJECTS = 4000 -- objects walked per slice (a frame)
local CALIB_TABLES = 20000 -- tables built to measure what one table really costs in this client
local MB = 1024 * 1024
local FUNCTION_BYTES = 40 -- a function object's header (its prototype and upvalues are not counted)

-- The report of the last finished run in this session: root name -> bytes. Read for the delta of the next one.
local previousBytes = nil
-- The run in progress (nil when none): Memory.Report refuses to start a second one; Memory.Cancel stops it.
local currentJob = nil

---@param n integer
---@return integer
local function NextPow2(n)
	if n <= 0 then
		return 0
	end
	local p = 1
	while p < n do
		p = p * 2
	end
	return p
end

--- Milliseconds on the client clock (debugprofilestop), or 0 when the client has no clock.
---@return number
local function NowMs()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	if type(_G.GetTime) == "function" then
		return _G.GetTime() * 1000
	end
	return 0
end

--- The local date and time as text, or "-" when the client has no date function.
---@return string
local function Stamp()
	if type(_G.date) == "function" then
		-- The format is text, so the client returns text (the table form of date needs "*t").
		return tostring(_G.date("%Y-%m-%d %H:%M:%S"))
	end
	return "-"
end

--- The estimated bytes of ONE object in Lua 5.1 64-bit, not counting what it references (the walker follows references).
--- A string is its 24-byte header, its text and the terminating zero; a table is 64 bytes, 16 per array slot and 40 per hash
--- node, the hash part being a power of two; a function is 40 bytes; userdata is C memory and counts 0. When visited is
--- given, an object already in it counts 0 (the walker counts each object once).
---@param value any
---@param visited table|nil
---@return number
function Memory.EstimateSize(value, visited)
	if visited ~= nil and visited[value] then
		return 0
	end
	local kind = type(value)
	if kind == "string" then
		return 24 + #value + 1
	elseif kind == "function" then
		return FUNCTION_BYTES
	elseif kind == "table" then
		local arrayCount = 0
		while rawget(value, arrayCount + 1) ~= nil do
			arrayCount = arrayCount + 1
		end
		local total = 0
		for _ in pairs(value) do
			total = total + 1
		end
		return 64 + 16 * arrayCount + 40 * NextPow2(total - arrayCount)
	end
	return 0
end

--- Measures what one table of the calibration shape really costs in this client: builds CALIB_TABLES of them, reads the
--- Lua heap before and after, and returns the factor real bytes / estimated bytes. The array that holds the tables is
--- subtracted from the real bytes (its power-of-two size). Garbage is collected before and after.
---@return number factor
local function Calibrate()
	collectgarbage("collect")
	local before = collectgarbage("count")
	local list = {}
	for i = 1, CALIB_TABLES do
		list[i] = { 1, 2, 3, 4, 5, 6, 7, 8 }
	end
	-- The list's earlier arrays (left behind as it grew) are garbage: collect them so only the live tables are measured.
	collectgarbage("collect")
	local after = collectgarbage("count")
	local realBytes = (after - before) * 1024 - (64 + 16 * NextPow2(CALIB_TABLES))
	local estimate = CALIB_TABLES * Memory.EstimateSize({ 1, 2, 3, 4, 5, 6, 7, 8 })
	list = nil
	collectgarbage("collect")
	if estimate > 0 and realBytes > 0 then
		return realBytes / estimate
	end
	return 1
end

--- The client's addon function of that name: C_AddOns first, the legacy global otherwise. nil when neither exists.
---@param name string
---@return function|nil
local function AddonFunction(name)
	if _G.C_AddOns and type(_G.C_AddOns[name]) == "function" then
		return _G.C_AddOns[name]
	end
	if type(_G[name]) == "function" then
		return _G[name]
	end
	return nil
end

--- The Agio addon folders loaded now, in the client's order. Without a load reader every installed Agio folder counts.
---@return string[]
local function LoadedAgioAddons()
	local out = {}
	local adapter = Agio.AddonsAdapter
	if type(adapter) ~= "table" or type(adapter.ListInstalled) ~= "function" then
		return out
	end
	local isLoaded = AddonFunction("IsAddOnLoaded")
	for _, addon in ipairs(adapter.ListInstalled()) do
		local name = addon.name
		if type(name) == "string" and name:sub(1, 4) == "Agio" then
			local loaded = true
			if isLoaded then
				local ok, value = Agio.SafeCall(LOG, "memory.addon_loaded", isLoaded, name)
				loaded = ok and value == true
			end
			if loaded then
				out[#out + 1] = name
			end
		end
	end
	return out
end

--- The client's memory of each loaded Agio addon, in KB (kb is nil when the client gives no reader). Returns the rows and
--- the total of the rows that have a value (nil when none has).
---@return { name: string, kb: number|nil }[]
---@return number|nil
local function MeasureAddons()
	local update = AddonFunction("UpdateAddOnMemoryUsage")
	local memory = AddonFunction("GetAddOnMemoryUsage")
	if update then
		Agio.SafeCall(LOG, "memory.addon_update", update)
	end
	local rows, total = {}, nil
	for _, name in ipairs(LoadedAgioAddons()) do
		local kb = nil
		if memory then
			local ok, value = Agio.SafeCall(LOG, "memory.addon_read", memory, name)
			if ok and type(value) == "number" then
				kb = value
			end
		end
		rows[#rows + 1] = { name = name, kb = kb }
		if kb then
			total = (total or 0) + kb
		end
	end
	return rows, total
end

---@param t table
---@return any[] keys sorted by their text
local function SortedKeys(t)
	local keys = {}
	for k in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	return keys
end

--- The tables the walk never enters: _G, every table that is the value of a global not named Agio* (Blizzard tables such as
--- UIParent or C_AuctionHouse), and the walker's own state (the Memory module, and the skip set itself).
---@param skip table
local function BuildSkip(skip, own)
	skip[_G] = true
	for name, value in pairs(_G) do
		if type(value) == "table" and not (type(name) == "string" and name:sub(1, 4) == "Agio") then
			skip[value] = true
		end
	end
	for _, value in ipairs(own) do
		skip[value] = true
	end
end

--- The roots in the order of the first-reach attribution: the pricebook tables, the saved variables (AgioDB first by its
--- top-level keys), then the keys of the Agio namespace and the namespace itself.
---@return { name: string, value: any }[]
local function BuildRoots()
	local roots = {}
	local function Add(name, value)
		roots[#roots + 1] = { name = name, value = value }
	end

	local provider = Agio.MarketProvider
	if type(provider) == "table" and type(provider.DebugTables) == "function" then
		local ok, tables = Agio.SafeCall(LOG, "memory.debug_tables", provider.DebugTables)
		if ok and type(tables) == "table" then
			for _, key in ipairs(SortedKeys(tables)) do
				Add("pricebook/" .. tostring(key), tables[key])
			end
		end
	end

	local saved = {}
	for name, value in pairs(_G) do
		if type(name) == "string" and name ~= "Agio" and name:sub(1, 4) == "Agio" and type(value) == "table" then
			saved[#saved + 1] = name
		end
	end
	table.sort(saved)
	for _, name in ipairs(saved) do
		if name == "AgioDB" then
			for _, key in ipairs(SortedKeys(_G.AgioDB)) do
				Add("saved/AgioDB." .. tostring(key), _G.AgioDB[key])
			end
		end
		Add("saved/" .. name, _G[name])
	end

	for _, key in ipairs(SortedKeys(Agio)) do
		local value = Agio[key]
		if type(value) == "table" then
			Add("agio/" .. tostring(key), value)
		end
	end
	Add("agio/(root)", Agio)
	return roots
end

--- The bytes, tables, strings and functions attributed to one root (created on first use, in order).
---@param job table
---@param name string
---@return table
local function Stat(job, name)
	local stat = job.stats[name]
	if not stat then
		stat = { name = name, bytes = 0, tables = 0, strings = 0, functions = 0 }
		job.stats[name] = stat
		job.order[#job.order + 1] = name
	end
	return stat
end

--- Takes one value reached from the current root: a table waits on the stack to be walked; a string or a function is
--- counted here. Every object is marked visited when it is first reached, so the first root that reaches it keeps it.
---@param job table
---@param value any
local function Reach(job, value)
	local kind = type(value)
	if kind == "table" then
		if job.visited[value] or job.skip[value] then
			return
		end
		job.visited[value] = true
		job.stack[#job.stack + 1] = value
	elseif kind == "string" or kind == "function" then
		if job.visited[value] then
			return
		end
		job.visited[value] = true
		local stat = job.current
		if kind == "string" then
			stat.strings = stat.strings + 1
			stat.bytes = stat.bytes + Memory.EstimateSize(value)
		else
			stat.functions = stat.functions + 1
			stat.bytes = stat.bytes + FUNCTION_BYTES
		end
		job.objects = job.objects + 1
	end
end

--- Counts one table of the current root and reaches its keys, values and metatable (not recursive: they wait on the stack).
---@param job table
---@param t table
local function ProcessTable(job, t)
	local stat = job.current
	stat.tables = stat.tables + 1
	stat.bytes = stat.bytes + Memory.EstimateSize(t) * job.scale
	job.objects = job.objects + 1
	for k, v in pairs(t) do
		Reach(job, k)
		Reach(job, v)
	end
	local mt = getmetatable(t)
	if type(mt) == "table" then
		Reach(job, mt)
	end
end

--- Walks up to SLICE_OBJECTS objects. A root is walked to its end before the next one starts. Returns true when more is left.
---@param job table
---@return boolean
local function Step(job)
	local limit = job.objects + SLICE_OBJECTS
	while job.objects < limit do
		local n = #job.stack
		if n > 0 then
			local t = job.stack[n]
			job.stack[n] = nil
			ProcessTable(job, t)
		else
			if job.rootIndex >= #job.roots then
				return false
			end
			job.rootIndex = job.rootIndex + 1
			local root = job.roots[job.rootIndex]
			job.current = Stat(job, root.name)
			Reach(job, root.value)
		end
	end
	return true
end

---@param v number|nil
---@return string
local function KBText(v)
	if type(v) == "number" then
		return string.format("%.1f", v)
	end
	return QA.Text("mem_r_na")
end

--- The plain-text report of a finished job, in the client language. Returns the lines.
---@param job table
---@return string[]
local function BuildLines(job)
	local T = QA.Text
	local lines = {}
	local function Add(text)
		lines[#lines + 1] = text
	end

	Add(T("mem_r_title"))
	Add(T("mem_r_date", Stamp()))
	Add(T("mem_r_version", tostring(Agio.VERSION)))
	Add(T("mem_r_factor", job.factor))
	Add(T("mem_r_duration", math.floor(job.walkMs + 0.5)))
	Add(T("mem_r_note"))

	Add("")
	Add(T("mem_r_measured"))
	local afterKB = {}
	for _, row in ipairs(job.measure.after) do
		afterKB[row.name] = row.kb
	end
	if #job.measure.before == 0 then
		Add("  " .. T("mem_r_no_addons"))
	end
	for _, row in ipairs(job.measure.before) do
		Add("  " .. T("mem_r_measured_row", row.name, KBText(row.kb), KBText(afterKB[row.name])))
	end

	Add("")
	Add(T("mem_r_breakdown"))
	local withDelta = job.previous ~= nil
	local header = string.format(
		"  %-46s %9s %9s %9s %9s",
		T("mem_r_col_root"),
		T("mem_r_col_mb"),
		T("mem_r_col_tables"),
		T("mem_r_col_strings"),
		T("mem_r_col_functions")
	)
	if withDelta then
		header = header .. string.format(" %10s", T("mem_r_col_delta"))
	end
	Add(header)

	local rows = {}
	for _, name in ipairs(job.order) do
		local s = job.stats[name]
		if s.bytes > 0 or s.tables > 0 or s.strings > 0 or s.functions > 0 then
			rows[#rows + 1] = s
		end
	end
	table.sort(rows, function(a, b)
		if a.bytes ~= b.bytes then
			return a.bytes > b.bytes
		end
		return a.name < b.name
	end)
	if #rows == 0 then
		Add("  " .. T("mem_r_none"))
	end
	for _, s in ipairs(rows) do
		local line = string.format("  %-46s %9.2f %9d %9d %9d", s.name, s.bytes / MB, s.tables, s.strings, s.functions)
		if withDelta then
			local prev = job.previous[s.name] or 0
			line = line .. string.format(" %+10.2f", (s.bytes - prev) / MB)
		end
		Add(line)
	end

	local counted = 0
	for _, name in ipairs(job.order) do
		counted = counted + job.stats[name].bytes
	end
	Add("")
	Add(T("mem_r_totals"))
	Add(T("mem_r_counted", counted / MB))
	local measuredKB = job.measure.total
	if measuredKB then
		Add(T("mem_r_measured_total", measuredKB / 1024))
		Add(T("mem_r_unreached", math.max(0, measuredKB * 1024 - counted) / MB))
	else
		Add(T("mem_r_measured_total_na"))
		Add(T("mem_r_unreached_na"))
	end
	job.counted = counted
	return lines
end

--- Ends a job: stops it as the current run, drops the walker state, collects, and reports the result to the caller.
--- err is nil on success; "cancelled" when Memory.Cancel stopped it; any other text is the error of a slice.
---@param job table
---@param err string|nil
local function Finish(job, err)
	if job.finished then
		return
	end
	job.finished = true
	if currentJob == job then
		currentJob = nil
	end
	job.walkMs = NowMs() - job.walkStartMs
	local durationMs = math.floor(NowMs() - job.startedMs + 0.5)
	job.visited = nil
	job.stack = nil
	job.skip = nil
	collectgarbage("collect")

	if err == nil then
		local okLines, lines = Agio.SafeCall(LOG, "memory.build", BuildLines, job)
		if okLines then
			job.lines = lines
			local bytes = {}
			for name, s in pairs(job.stats) do
				bytes[name] = s.bytes
			end
			previousBytes = bytes
			local measuredKB = job.measure.total
			Agio.Log("info", LOG, "memory.report.done", "Memory report finished", {
				duration_ms = durationMs,
				counted_kb = math.floor(job.counted / 1024 + 0.5),
				measured_kb = measuredKB and math.floor(measuredKB + 0.5) or -1,
				roots = #job.roots,
			}, durationMs)
		else
			err = "build"
		end
	end
	if err == "cancelled" then
		Agio.Log("info", LOG, "memory.report.cancelled", "Memory report cancelled", { duration_ms = durationMs }, durationMs)
	elseif err ~= nil then
		Agio.Log("error", LOG, "memory.report.failed", "Memory report failed", { error = tostring(err), duration_ms = durationMs }, durationMs)
	end
	if job.onDone then
		if err then
			Agio.SafeCall(LOG, "memory.report.callback", job.onDone, nil, err)
		else
			Agio.SafeCall(LOG, "memory.report.callback", job.onDone, job.lines, nil)
		end
	end
end

--- Runs one slice of the job. Returns true when another slice is due.
---@param job table
---@return boolean
local function Slice(job)
	if job.cancelled then
		Finish(job, "cancelled")
		return false
	end
	local ok, more = Agio.SafeCall(LOG, "memory.slice", Step, job)
	if not ok then
		Finish(job, tostring(more))
		return false
	end
	if more then
		if job.onProgress then
			Agio.SafeCall(LOG, "memory.progress", job.onProgress, job.objects)
		end
		return true
	end
	Finish(job, nil)
	return false
end

--- Drives the job: one slice per frame through C_Timer.After(0). Without a timer (the offline stub) it runs to the end here.
---@param job table
local function Drive(job)
	local timer = _G.C_Timer
	if type(timer) == "table" and type(timer.After) == "function" then
		timer.After(0, function()
			if Slice(job) then
				Drive(job)
			end
		end)
		return
	end
	while Slice(job) do
	end
end

--- Stops the run in progress (its window was closed, or a new run replaces it). Its onDone gets "cancelled".
function Memory.Cancel()
	local job = currentJob
	if job then
		job.cancelled = true
		currentJob = nil
	end
end

---@return boolean
function Memory.IsRunning()
	return currentJob ~= nil
end

--- Runs the report: calibrates, measures the Agio addons before and after a full collection, walks the roots in slices and
--- builds the text. opts.onProgress(objects) runs per slice; opts.onDone(lines, err) runs at the end (err is set on failure
--- or cancellation). Returns the job, or nil when a run is already in progress. Without a client timer the walk finishes
--- before this returns.
---@param opts { onProgress: fun(objects: integer)|nil, onDone: fun(lines: string[]|nil, err: string|nil)|nil }|nil
---@return table|nil
function Memory.Report(opts)
	opts = opts or {}
	if currentJob then
		Agio.Log("warn", LOG, "memory.report.busy", "A memory report is already running", {})
		return nil
	end
	local startedMs = NowMs()
	Agio.Log("info", LOG, "memory.report.start", "Memory report started", { version = tostring(Agio.VERSION) })

	local beforeRows, beforeTotal = MeasureAddons()
	collectgarbage("collect")
	local afterRows, afterTotal = MeasureAddons()
	local factor = Calibrate()

	local skip = {}
	local job = {
		roots = BuildRoots(),
		rootIndex = 0,
		stack = {},
		visited = {},
		skip = skip,
		stats = {},
		order = {},
		current = nil,
		objects = 0,
		scale = factor,
		factor = factor,
		previous = previousBytes,
		measure = { before = beforeRows, after = afterRows, total = afterTotal, beforeTotal = beforeTotal },
		onProgress = opts.onProgress,
		onDone = opts.onDone,
		startedMs = startedMs,
		cancelled = false,
		finished = false,
	}
	BuildSkip(skip, { Memory, skip, job.visited, job.stack })
	job.walkStartMs = NowMs()
	currentJob = job
	Drive(job)
	return job
end

return Memory
