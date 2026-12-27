---@class AgioLogEntry
---@field seq? number the sequence number; a day's summary line has none
---@field time number
---@field level string
---@field module string
---@field event string
---@field message string
---@field data table|nil
---@field duration number|nil
---@field op string|nil
---@field version string|nil  the addon version that wrote the entry

local Agio = _G.Agio or {}
_G.Agio = Agio

-- Two stores, in both builds (Agio.DEV_MODE is true only in a development build, see DevMode.lua):
--   The session ring: memory only, the newest RING_MAX entries. The log viewer reads it. Nothing in it survives a reload.
--   The saved store AgioLogDB: the entries kept across sessions, DAYS_KEPT days at most, DAY_MAX entries per day.
--
-- Debug mode (Agio.LogDebugOn, in both builds): the debugLogEnabled preference, off by default, read only once the
-- configuration is ready. It is the one rule of the measures (OpenTiming, search timing) and of the debug lines.
--
-- Levels:
--   Debug mode off, player build: the ring keeps every level; the saved store keeps warn and error only. The logLevel
--     preference is ignored (not deleted).
--   Debug mode off, development build: the ring keeps the logLevel preference and the saved store keeps warn and error.
--   Debug mode on, either build: the ring keeps debug and up and the saved store keeps the logLevel preference (info by
--     default).
--
-- Saved shape (schema 3), oldest day first:
--   AgioLogDB = { schema = 3, days = { { day = "YYYY-MM-DD", dropped = n, entries = { line, ... } }, ... } }
-- Every entry is ONE string (see EncodeLine): "time|level|module|event|message|k=v;k=v". The meta fields seq, duration,
-- op and version are written as the reserved pairs _seq, _dur, _op and _ver. When a day reaches DAY_MAX entries the
-- oldest one is dropped and the day keeps ONE summary line at its start (entries[1], event "log.summary", data
-- dropped = the count of the dropped entries). The readers (Agio.GetLogs, Agio.GetLogDays) return decoded tables.
local SCHEMA = 3
local DAYS_KEPT = 7
local DAY_MAX = 500
local RING_MAX = 500
-- Entries written before the configuration is ready (FlushLog moves them to their store); capped as a safety net only.
local PENDING_MAX = 3000
local MAX_DATA_DEPTH = 3
local LEVELS = { debug = 1, info = 2, warn = 3, error = 4 }
local SUMMARY_MODULE = "log"
local SUMMARY_EVENT = "log.summary"
local SUMMARY_MESSAGE = "Entries dropped by the per-day cap"

local pending = {}
local ring = {}
local lastSeq = 0
local opCounter = 0
local unpackArgs = unpack -- Lua 5.1 (the WoW client and LuaJIT): the global unpack

local function NowStamp()
	if type(_G.time) == "function" then
		return _G.time()
	end
	return 0
end

-- The local calendar day of a timestamp ("YYYY-MM-DD"); the UTC day number without the client's date().
local function DayOf(stamp)
	local t = tonumber(stamp) or 0
	if type(_G.date) == "function" then
		local ok, d = pcall(_G.date, "%Y-%m-%d", t)
		if ok and type(d) == "string" then
			return d
		end
	end
	return "day-" .. tostring(math.floor(t / 86400))
end

-- ---------------------------------------------------------------------------
-- Compact line codec
-- ---------------------------------------------------------------------------

-- Escapes the characters that delimit the line ("|", ";", "=") plus "%" and the line breaks.
local function Escape(text)
	return (string.gsub(text, "[%%|;=\r\n]", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

local function Unescape(text)
	return (string.gsub(text, "%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end))
end

-- A data key is escaped like a value, and a leading underscore is escaped too, so the reserved meta keys (_seq, _dur,
-- _op, _ver) can never collide with a data key.
local function EscapeKey(key)
	local k = Escape(key)
	if string.sub(k, 1, 1) == "_" then
		k = "%5F" .. string.sub(k, 2)
	end
	return k
end

-- Adds the scalar leaves of a data value as key/value pairs; nested tables are flattened with dots, deeper ones cut.
local function AddPairs(out, key, value, depth)
	local kind = type(value)
	if kind == "table" then
		if depth >= MAX_DATA_DEPTH then
			out[#out + 1] = { key, "{...}" }
			return
		end
		for k, v in pairs(value) do
			AddPairs(out, key .. "." .. tostring(k), v, depth + 1)
		end
		return
	end
	local text
	if kind == "string" then
		text = value
	elseif kind == "number" or kind == "boolean" then
		text = tostring(value)
	else
		text = "<" .. kind .. ">"
	end
	out[#out + 1] = { key, text }
end

--- One saved line for an entry: "time|level|module|event|message|k=v;k=v".
---@param entry AgioLogEntry
---@return string
local function EncodeLine(entry)
	local pieces = {}
	if entry.seq ~= nil then
		pieces[#pieces + 1] = "_seq=" .. tostring(entry.seq)
	end
	if entry.duration ~= nil then
		pieces[#pieces + 1] = "_dur=" .. tostring(entry.duration)
	end
	if entry.op ~= nil then
		pieces[#pieces + 1] = "_op=" .. Escape(tostring(entry.op))
	end
	if entry.version ~= nil then
		pieces[#pieces + 1] = "_ver=" .. Escape(tostring(entry.version))
	end
	if type(entry.data) == "table" then
		local pairsOut = {}
		for k, v in pairs(entry.data) do
			AddPairs(pairsOut, tostring(k), v, 1)
		end
		for i = 1, #pairsOut do
			pieces[#pieces + 1] = EscapeKey(pairsOut[i][1]) .. "=" .. Escape(pairsOut[i][2])
		end
	end
	return table.concat({
		tostring(math.floor(tonumber(entry.time) or 0)),
		tostring(entry.level),
		Escape(tostring(entry.module)),
		Escape(tostring(entry.event)),
		Escape(tostring(entry.message)),
		table.concat(pieces, ";"),
	}, "|")
end

-- Splits a line into its six parts; the data part may be empty. Nil when the line has fewer parts.
local function SplitLine(line)
	local parts = {}
	local start = 1
	for i = 1, 5 do
		local p = string.find(line, "|", start, true)
		if not p then
			return nil
		end
		parts[i] = string.sub(line, start, p - 1)
		start = p + 1
	end
	parts[6] = string.sub(line, start)
	return parts
end

--- The entry of a saved line, or nil when the line is not a saved entry.
---@param line string
---@return AgioLogEntry|nil
local function DecodeLine(line)
	if type(line) ~= "string" then
		return nil
	end
	local parts = SplitLine(line)
	if not parts then
		return nil
	end
	local entry = {
		time = tonumber(parts[1]) or 0,
		level = Unescape(parts[2]),
		module = Unescape(parts[3]),
		event = Unescape(parts[4]),
		message = Unescape(parts[5]),
	}
	local data = nil
	if parts[6] ~= "" then
		for piece in string.gmatch(parts[6], "[^;]+") do
			local eq = string.find(piece, "=", 1, true)
			if eq then
				local rawKey = string.sub(piece, 1, eq - 1)
				local value = Unescape(string.sub(piece, eq + 1))
				-- The meta keys are checked on the raw key: an escaped data key (%5F...) is never one of them.
				if rawKey == "_seq" then
					entry.seq = tonumber(value)
				elseif rawKey == "_dur" then
					entry.duration = tonumber(value)
				elseif rawKey == "_op" then
					entry.op = value
				elseif rawKey == "_ver" then
					entry.version = value
				else
					data = data or {}
					data[Unescape(rawKey)] = value
				end
			end
		end
	end
	entry.data = data
	return entry
end

-- ---------------------------------------------------------------------------
-- Build and level policy
-- ---------------------------------------------------------------------------

--- True once Config.Init has loaded the preferences (before that the levels are unknown).
---@return boolean
local function ConfigReady()
	return type(Agio.db) == "table"
end

--- True only in a development build.
---@return boolean
local function DevBuild()
	return Agio.DEV_MODE == true
end

--- True when debug mode is on: the debugLogEnabled preference, once the configuration is ready. Off by default, in both
--- builds. The one rule of the debug mode: the measures (OpenTiming, search timing) and the debug lines read it.
---@return boolean
function Agio.LogDebugOn()
	return ConfigReady() and Agio.Config.Get("debugLogEnabled") == true
end

--- The logLevel preference as a level number (nil before the configuration is ready). A player build reads it only in
--- debug mode (see RingThreshold and PersistThreshold).
---@return number|nil
local function LevelPreference()
	if not ConfigReady() then
		return nil
	end
	return LEVELS[Agio.Config.Get("logLevel")]
end

--- The lowest level the session ring keeps.
---@return number
local function RingThreshold()
	if Agio.LogDebugOn() then
		return LEVELS.debug
	end
	if DevBuild() then
		return LevelPreference() or LEVELS.info
	end
	return LEVELS.debug
end

--- The lowest level saved to AgioLogDB.
---@return number
local function PersistThreshold()
	if Agio.LogDebugOn() then
		return LevelPreference() or LEVELS.debug
	end
	return LEVELS.warn
end

-- ---------------------------------------------------------------------------
-- Saved store
-- ---------------------------------------------------------------------------

local function SortDays(days)
	table.sort(days, function(a, b) return tostring(a.day) < tostring(b.day) end)
end

--- Keeps the DAYS_KEPT newest days, oldest first.
---@param days table[]
local function PruneDays(days)
	SortDays(days)
	local excess = #days - DAYS_KEPT
	for _ = 1, excess do
		table.remove(days, 1)
	end
end

--- The saved day of a timestamp, created (and placed in order) when it is new.
---@param days table[]
---@param stamp number
---@return table
local function DayRecord(days, stamp)
	local key = DayOf(stamp)
	local last = days[#days]
	if last and last.day == key then
		return last
	end
	for i = #days, 1, -1 do
		if days[i].day == key then
			return days[i]
		end
	end
	local record = { day = key, dropped = 0, entries = {} }
	days[#days + 1] = record
	SortDays(days)
	return record
end

--- The summary line of a day: one line whatever the number of drops.
---@param dropped number
---@param stamp number
---@return string
local function SummaryLine(dropped, stamp)
	return EncodeLine({
		time = stamp,
		level = "warn",
		module = SUMMARY_MODULE,
		event = SUMMARY_EVENT,
		message = SUMMARY_MESSAGE,
		data = { dropped = dropped },
	})
end

--- Appends a line to a day. At DAY_MAX entries the oldest entry is dropped and counted in the day's summary line, which
--- stays first in the day (day.dropped > 0 exactly when entries[1] is that summary).
---@param day table
---@param line string
---@param stamp number
local function AddLine(day, line, stamp)
	local entries = day.entries
	local dropped = tonumber(day.dropped) or 0
	local hasSummary = dropped > 0
	local real = #entries - (hasSummary and 1 or 0)
	if real >= DAY_MAX then
		if not hasSummary then
			table.insert(entries, 1, "")
		end
		table.remove(entries, 2)
		dropped = dropped + 1
		day.dropped = dropped
		entries[1] = SummaryLine(dropped, stamp)
	end
	entries[#entries + 1] = line
end

--- The saved days (oldest first) of AgioLogDB in the current schema. Nil when AgioLogDB is not loaded; a store of
--- another shape starts empty.
---@return table[]|nil
local function GetDays()
	local db = _G.AgioLogDB
	if type(db) ~= "table" then
		return nil
	end
	if db.schema ~= SCHEMA or type(db.days) ~= "table" then
		db.schema = SCHEMA
		db.days = {}
	end
	return db.days
end

--- Writes one entry to the saved store, when the store is loaded.
---@param entry AgioLogEntry
local function PersistEntry(entry)
	local days = GetDays()
	if not days then
		return
	end
	local stamp = tonumber(entry.time) or 0
	AddLine(DayRecord(days, stamp), EncodeLine(entry), stamp)
	if #days > DAYS_KEPT then
		PruneDays(days)
	end
end

--- Appends an entry to a bounded list and drops the oldest entries beyond max.
---@param list AgioLogEntry[]
---@param entry AgioLogEntry
---@param max number
local function Append(list, entry, max)
	list[#list + 1] = entry
	while #list > max do
		table.remove(list, 1)
	end
end

--- Sends an entry to the stores its level qualifies for.
---@param entry AgioLogEntry
local function RouteEntry(entry)
	local level = LEVELS[entry.level] or LEVELS.info
	if level >= RingThreshold() then
		Append(ring, entry, RING_MAX)
	end
	if level >= PersistThreshold() then
		PersistEntry(entry)
	end
end

---@param prefix string|nil
---@return string
function Agio.NewOp(prefix)
	opCounter = opCounter + 1
	return (prefix or "op") .. "-" .. tostring(opCounter)
end

---@param level string
---@param mod string
---@param evt string
---@param msg string
---@param data table|nil
---@param duration number|nil
---@param op string|nil
function Agio.Log(level, mod, evt, msg, data, duration, op)
	local lvl = LEVELS[level] and level or "info"
	local levelNumber = LEVELS[lvl]
	if ConfigReady() and levelNumber < math.min(RingThreshold(), PersistThreshold()) then
		return
	end

	lastSeq = lastSeq + 1
	---@type AgioLogEntry
	local entry = {
		seq = lastSeq,
		time = NowStamp(),
		level = lvl,
		module = tostring(mod or "core"),
		event = tostring(evt or "event"),
		message = tostring(msg or ""),
		data = data,
		duration = duration,
		op = op,
		version = Agio.VERSION,
	}

	if ConfigReady() then
		RouteEntry(entry)
	else
		Append(pending, entry, PENDING_MAX)
	end

	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("LOG_ADDED", entry)
	end
end

--- Opens the saved store and moves the entries that waited for the configuration to their stores. Does nothing until the
--- configuration is ready. The saved days are never cleared by the debug mode: warn and error are always kept.
function Agio.FlushLog()
	if not ConfigReady() then
		return
	end
	if type(_G.AgioLogDB) ~= "table" then
		_G.AgioLogDB = { schema = SCHEMA, days = {} }
	end
	local days = GetDays()
	if days then
		PruneDays(days)
		-- The sequence goes on from the newest saved entry.
		local found = false
		for d = #days, 1, -1 do
			local lines = days[d].entries
			for i = #lines, 1, -1 do
				local e = DecodeLine(lines[i])
				if e and type(e.seq) == "number" then
					if e.seq > lastSeq then
						lastSeq = e.seq
					end
					found = true
					break
				end
			end
			if found then
				break
			end
		end
	end
	local held = pending
	pending = {}
	for i = 1, #held do
		lastSeq = lastSeq + 1
		held[i].seq = lastSeq
		RouteEntry(held[i])
	end
end

--- The entries the log viewer shows, oldest first: this session's entries (the ring).
---@return AgioLogEntry[]
function Agio.GetLogs()
	if ConfigReady() then
		return ring
	end
	return pending
end

--- Every saved day the log can show, oldest first, with its entries decoded: { { day, dropped, entries }, ... }.
---@return table[]
function Agio.GetLogDays()
	local out = {}
	local days = GetDays()
	if not days then
		return out
	end
	PruneDays(days)
	for i = 1, #days do
		local list = {}
		local lines = days[i].entries
		for j = 1, #lines do
			local e = DecodeLine(lines[j])
			if e then
				list[#list + 1] = e
			end
		end
		out[#out + 1] = { day = days[i].day, dropped = tonumber(days[i].dropped) or 0, entries = list }
	end
	return out
end

Agio.LOG_DAYS_KEPT = DAYS_KEPT
Agio.LOG_DAY_MAX = DAY_MAX
Agio.LOG_RING_MAX = RING_MAX
-- The compact line codec: the saved store and the tests read and write saved lines through it.
Agio.LogCodec = { Encode = EncodeLine, Decode = DecodeLine, SummaryEvent = SUMMARY_EVENT }

--- Clears every log: the pending entries, the session ring and every saved day.
function Agio.ClearLog()
	pending = {}
	ring = {}
	local days = GetDays()
	if days then
		for i = #days, 1, -1 do
			days[i] = nil
		end
	end
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("LOG_CLEARED")
	end
end

-- Packs every value of a call, nils included, so the caller can return all of them.
local function PackResults(...)
	return { n = select("#", ...), ... }
end

-- Runs fn(...) under Lua 5.1 xpcall (closure-captured args).
-- Returns true followed by every value fn returned, or false and the error message.
-- Never swallows errors: always writes an 'error' log entry with stack context.
---@param mod string
---@param evt string
---@param fn function
---@return boolean, ...
function Agio.SafeCall(mod, evt, fn, ...)
	if type(fn) ~= "function" then
		Agio.Log("error", mod, evt, "SafeCall target is not a function", { got = type(fn) })
		return false, "not a function"
	end
	local args = { n = select("#", ...), ... }
	local results = { n = 0 }
	local ok, err = xpcall(function()
		results = PackResults(fn(unpackArgs(args, 1, args.n)))
	end, function(e)
		local stack = ""
		if type(_G.debugstack) == "function" then
			stack = _G.debugstack(2, 12, 0) or ""
		elseif debug and type(debug.traceback) == "function" then
			stack = debug.traceback("", 2) or ""
		end
		return { err = tostring(e), stack = stack }
	end)
	if ok then
		return true, unpackArgs(results, 1, results.n)
	end
	local errMsg = type(err) == "table" and err.err or tostring(err)
	local stackStr = type(err) == "table" and err.stack or ""
	Agio.Log("error", mod, evt, errMsg, { stack = stackStr })
	return false, errMsg
end

--- Wraps a handler the client calls without a protected call (a button click, a toast timer). The wrapper runs fn in the
--- same call, with its arguments and results unchanged, so a hardware event reaches fn as before. A failure is logged at
--- level error (with its stack and the context mod and evt) and raised again with error(msg, 0): the client's own error
--- handler, and any error addon, still see it exactly as without the wrapper. Nothing is swallowed; SafeCall stays for the
--- paths that return a value.
---@param mod string
---@param evt string
---@param fn function|nil
---@return function|nil
function Agio.Guard(mod, evt, fn)
	if type(fn) ~= "function" then
		return fn
	end
	return function(...)
		local args = { n = select("#", ...), ... }
		local packed = PackResults(xpcall(function()
			return fn(unpackArgs(args, 1, args.n))
		end, function(e)
			local stack = ""
			if type(_G.debugstack) == "function" then
				stack = _G.debugstack(2, 12, 0) or ""
			elseif debug and type(debug.traceback) == "function" then
				stack = debug.traceback("", 2) or ""
			end
			return { err = tostring(e), stack = stack }
		end))
		if packed[1] then
			return unpackArgs(packed, 2, packed.n)
		end
		local info = packed[2]
		local errMsg = type(info) == "table" and info.err or tostring(info)
		local stackStr = type(info) == "table" and info.stack or ""
		Agio.Log("error", mod, evt, errMsg, { stack = stackStr })
		error(errMsg, 0)
	end
end
