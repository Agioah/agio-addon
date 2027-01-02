-- Safety utilities for Agio_LiveTests (development only).
-- Deep-copies Agio.db for write checks, restores the original table on every exit, and computes
-- deterministic fingerprints of global AgioDB without ever replacing or writing AgioDB.

local _, LT = ...
LT = LT or {}

local Safety = {}
LT.Safety = Safety

local MOD = 16777216 -- 2^24, exact in Lua 5.1 IEEE-754 doubles

--- Deep-copies a Lua value, preserving cycles via `seen`.
---@param value any
---@param seen table|nil
---@return any
function Safety.DeepCopy(value, seen)
	if type(value) ~= "table" then
		return value
	end
	seen = seen or {}
	if seen[value] ~= nil then
		return seen[value]
	end
	local copy = {}
	seen[value] = copy
	for k, v in pairs(value) do
		local ck = Safety.DeepCopy(k, seen)
		local cv = Safety.DeepCopy(v, seen)
		copy[ck] = cv
	end
	local mt = getmetatable(value)
	if mt then
		setmetatable(copy, mt)
	end
	return copy
end

--- Deep equality check for plain Lua data (tables, strings, numbers, booleans).
---@param a any
---@param b any
---@param seen table|nil
---@return boolean
function Safety.DeepEqual(a, b, seen)
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	seen = seen or {}
	if seen[a] == b then
		return true
	end
	seen[a] = b
	local countA = 0
	for k, v in pairs(a) do
		countA = countA + 1
		if not Safety.DeepEqual(v, b[k], seen) then
			return false
		end
	end
	local countB = 0
	for _ in pairs(b) do
		countB = countB + 1
	end
	return countA == countB
end

local function FeedHash(h, str)
	for i = 1, #str do
		h = (h * 33 + str:byte(i)) % MOD
	end
	return h
end

local function KeySortValue(k)
	local tk = type(k)
	if tk == "number" then
		return string.format("0:%020.6f", k)
	elseif tk == "string" then
		return "1:" .. k
	elseif tk == "boolean" then
		return k and "2:1" or "2:0"
	end
	return "3:" .. tostring(k)
end

local function HashValue(h, v, seen)
	local tv = type(v)
	h = FeedHash(h, tv .. ":")
	if tv == "string" then
		return FeedHash(h, v .. ";")
	elseif tv == "number" then
		return FeedHash(h, tostring(v) .. ";")
	elseif tv == "boolean" then
		return FeedHash(h, v and "1;" or "0;")
	elseif tv == "nil" then
		return FeedHash(h, "nil;")
	elseif tv == "table" then
		if seen[v] then
			return FeedHash(h, "cyc:" .. tostring(seen[v]) .. ";")
		end
		seen.n = seen.n + 1
		seen[v] = seen.n
		local keys = {}
		for k in pairs(v) do
			keys[#keys + 1] = k
		end
		table.sort(keys, function(a, b)
			return KeySortValue(a) < KeySortValue(b)
		end)
		h = FeedHash(h, "{")
		for i = 1, #keys do
			local k = keys[i]
			h = HashValue(h, k, seen)
			h = FeedHash(h, "=")
			h = HashValue(h, v[k], seen)
			h = FeedHash(h, ",")
		end
		return FeedHash(h, "}")
	end
	return FeedHash(h, tostring(v) .. ";")
end

--- Computes a deterministic fingerprint string for a table (e.g. global AgioDB).
---@param value any
---@return string
function Safety.Fingerprint(value)
	local h = HashValue(5381, value, { n = 0 })
	return string.format("%06x", h)
end

--- True when the player is currently in combat lockdown.
---@return boolean
function Safety.InCombat()
	local fn = _G.InCombatLockdown
	if type(fn) ~= "function" then
		return false
	end
	local ok, res = pcall(fn)
	return ok and res == true
end

local function Traceback(err)
	local dbg = _G.debug
	if dbg and type(dbg.traceback) == "function" then
		return dbg.traceback(tostring(err), 2)
	end
	return tostring(err)
end
Safety.Traceback = Traceback

--- Strips stack tracebacks and directory paths from an error value, keeping only the basename, line and message.
---@param err any
---@return string
function Safety.ShortError(err)
	local text = tostring(err or "")
	local first = text:match("^([^\r\n]+)") or text
	local short = first:match("^.-([^/\\:]+:%d+:.*)$")
	if short then
		return short
	end
	return first
end

-- Temporarily guards BuyListsTransfer's session undo stack so checks running on a copied Agio.db
-- (e.g. PrebuiltLists.Import calling PreserveInUndo) never alter the player's undo history.
local function GuardUndo(agio)
	local transfer = agio and agio.MODULES and agio.MODULES.BuyListsTransfer
	if type(transfer) ~= "table" then
		return function() end
	end
	local savedPreserve = transfer.PreserveInUndo
	local savedCommit = transfer.Commit
	local savedRecord = transfer.Record
	local savedClear = transfer.ClearUndo
	transfer.PreserveInUndo = function()
		return 0
	end
	transfer.Commit = function()
		return false
	end
	transfer.Record = function()
		return false
	end
	transfer.ClearUndo = function() end
	return function()
		transfer.PreserveInUndo = savedPreserve
		transfer.Commit = savedCommit
		transfer.Record = savedRecord
		transfer.ClearUndo = savedClear
	end
end

-- Before the real data returns: no question of the settings window may stay open over it, and the window is closed.
local function LeaveWindow(agio)
	local probe = LT.ConfigProbe
	if not probe then
		return false, false
	end
	local ok, asked, left = xpcall(probe.Leave, Traceback)
	if not ok then
		if agio.Log then
			agio.Log("error", "live_tests", "safety.leave.failed", "The settings window could not be left", { error = tostring(asked) })
		end
		return true, true
	end
	if asked and agio.Log then
		agio.Log(left and "error" or "warn", "live_tests", "safety.question", "A question was open before the real data returned", { stillOpen = left })
	end
	return asked, left
end

--- Runs `fn(dbCopy)` with `Agio.db` temporarily swapped to a deep copy of the real `Agio.db`.
--- Global `AgioDB` is never replaced or written. Always restores `Agio.db` on every exit, then announces the lists so that
--- everything derived from them reads the real ones again. `fn` must not wait.
---@param fn fun(copy: table): table
---@param beforeFp string|nil the fingerprint the caller already has
---@return boolean ok, table|string result, boolean fingerprintOk, string beforeFp, string afterFp, boolean asked, boolean left
function Safety.WithCopiedDB(fn, beforeFp)
	local agio = _G.Agio
	local realAgioDB = _G.AgioDB
	beforeFp = beforeFp or Safety.Fingerprint(realAgioDB)
	if not agio or type(agio.db) ~= "table" then
		local afterFp = Safety.Fingerprint(_G.AgioDB)
		return false, "Agio.db missing", beforeFp == afterFp, beforeFp, afterFp, false, false
	end
	local original = agio.db
	local copy = Safety.DeepCopy(original)
	agio.db = copy
	local restoreUndo = GuardUndo(agio)

	local ok, res = xpcall(function()
		return fn(copy)
	end, Traceback)

	local asked, left = LeaveWindow(agio)

	-- Always restore the original table reference and the session undo handlers.
	restoreUndo()
	agio.db = original
	if agio.Events and type(agio.Events.Emit) == "function" then
		agio.Events.Emit("AH_LISTS_CHANGED")
	end
	local afterFp = Safety.Fingerprint(_G.AgioDB)
	local fpOk = (realAgioDB == _G.AgioDB) and (beforeFp == afterFp)
	return ok, res, fpOk, beforeFp, afterFp, asked, left
end

--- Helper to compute the 6-hex-character code for a check or group.
---@param key string
---@param revision number
---@return string
function Safety.CodeFor(key, revision)
	local text = tostring(key) .. ":" .. tostring(revision or 1)
	local h = FeedHash(5381, text)
	return string.format("%06x", h)
end
