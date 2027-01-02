-- Agio.AccountingLedger: the accounting movements (purchases, sales, postings, expirations, cancellations, money) in a
-- compact store. The store keeps one string per local day (`acc.ledgerDays[day]`) with one line per movement; the fields
-- of a line are separated by "|" in the order of FIELDS, and a text field escapes "\", "|" and newlines. Readers never see
-- the strings: they decode the days they ask for into the same entry tables the readers always used. The readers ask by
-- period (EntriesBetween, DayKeys, DayEntries), by kind (EntriesOfKind) or for every movement (Entries: exports only), so
-- the memory follows what is read, not the retention. The decoded days are cached per store until the
-- Accounting window closes (Release, called when the Dashboard hides) or until IDLE_RELEASE_SEC pass without a read (a
-- C_Timer check, logged at debug). Every write goes through Append/Push (new movements) or Changed (an entry edited in
-- place), and every removal through RemoveWhere or Purge; a write invalidates only the days it touches. The movements are
-- kept as long as the data retention preference says (Core/DataRetention.lua, read by Accounting.PurgeRetention at login);
-- Purge drops the older days.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Ledger = {}
Agio.AccountingLedger = Ledger

local SECONDS_PER_DAY = 86400
-- Seconds without a read after which the decoded days are released.
local IDLE_RELEASE_SEC = 300

-- Stored fields of a movement, in line order. "t" is text (empty means nil, except the required ones, which read as ""),
-- "n" is a number (empty means nil, except the required ones, which read as 0). The local day is the key of the string.
local FIELDS = {
	{ "ts", "n" },
	{ "char", "t" },
	{ "kind", "t" },
	{ "itemKey", "t" },
	{ "name", "t" },
	{ "qty", "n" },
	{ "unitPrice", "n" },
	{ "total", "n" },
	{ "deposit", "n" },
	{ "label", "t" },
	{ "labelArg", "t" },
	{ "source", "t" },
	{ "bid", "n" },
	{ "consignment", "n" },
	{ "buyer", "t" },
	{ "sender", "t" },
	{ "matched", "n" },
}
local REQUIRED = { ts = true, char = true, kind = true, itemKey = true, name = true, qty = true, unitPrice = true, total = true, deposit = true }

-- Optional fields of an entry that the canonical contract does not carry (copied by Push).
local OPTIONAL_FIELDS = { "source", "bid", "consignment", "buyer", "sender", "label", "labelArg" }

local ESCAPES = { ["\\"] = "\\\\", ["|"] = "\\p", ["\n"] = "\\n" }
local UNESCAPES = { ["\\"] = "\\", p = "|", n = "\n" }

local function Escape(text)
	return (text:gsub("[\\|\n]", ESCAPES))
end

local function Unescape(text)
	if not text:find("\\", 1, true) then
		return text
	end
	return (text:gsub("\\(.)", UNESCAPES))
end

-- A number as text that reads back to the same double.
local function NumberText(value)
	return string.format("%.17g", value)
end

-- The fields of one line, split on "|" (a "|" inside a text field is escaped, so every "|" is a separator).
local function SplitLine(line)
	local out, n, pos = {}, 0, 1
	while true do
		n = n + 1
		local bar = line:find("|", pos, true)
		if not bar then
			out[n] = line:sub(pos)
			return out
		end
		out[n] = line:sub(pos, bar - 1)
		pos = bar + 1
	end
end

local function EncodeEntry(e)
	local parts = {}
	for i = 1, #FIELDS do
		local field, kind = FIELDS[i][1], FIELDS[i][2]
		local value = e[field]
		if kind == "t" then
			parts[i] = (value ~= nil and value ~= "") and Escape(tostring(value)) or ""
		else
			parts[i] = (type(value) == "number") and NumberText(value) or ""
		end
	end
	return table.concat(parts, "|")
end

local function DecodeLine(line, day)
	local parts = SplitLine(line)
	local e = { day = day }
	for i = 1, #FIELDS do
		local field, kind = FIELDS[i][1], FIELDS[i][2]
		local raw = parts[i] or ""
		if kind == "t" then
			if raw ~= "" then
				e[field] = Unescape(raw)
			elseif REQUIRED[field] then
				e[field] = ""
			end
		else
			local number = tonumber(raw)
			if number then
				e[field] = number
			elseif REQUIRED[field] then
				e[field] = 0
			end
		end
	end
	return e
end

local function DecodeDay(text, day)
	local list = {}
	if type(text) ~= "string" or text == "" then
		return list
	end
	for line in text:gmatch("([^\n]*)\n") do
		list[#list + 1] = DecodeLine(line, day)
	end
	return list
end

local function EncodeDay(list)
	local buf = {}
	for i = 1, #list do
		buf[i] = EncodeEntry(list[i]) .. "\n"
	end
	return table.concat(buf)
end

-- The decoded days of the store in memory. They belong to one store table: another store (a new session, a test) starts
-- an empty cache. `lastRead` is the client time (GetTime) of the last read.
local cache = { acc = nil, days = {}, lastRead = 0 }
-- True while an idle check is scheduled (at most one at a time).
local idleTimerArmed = false
local IdleCheck

local function Now()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

local function CacheOf(acc)
	if cache.acc ~= acc then
		cache = { acc = acc, days = {}, lastRead = Now() }
	end
	return cache
end

local function DaysOf(acc)
	if type(acc.ledgerDays) ~= "table" then
		acc.ledgerDays = {}
	end
	return acc.ledgerDays
end

-- Schedules the idle check `delay` seconds ahead. The check re-arms itself while decoded days are held.
local function ArmIdleCheck(delay)
	local timer = _G.C_Timer
	if idleTimerArmed or not (timer and timer.After) then
		return
	end
	idleTimerArmed = true
	local inside, fired = true, false
	timer.After(delay, function()
		fired = true
		if inside then
			return
		end
		IdleCheck()
	end)
	inside = false
	if fired then
		idleTimerArmed = false
	end
end

-- Marks a read: the idle check runs from now on, while decoded days are held.
local function Touch(acc)
	local c = CacheOf(acc)
	c.lastRead = Now()
	ArmIdleCheck(IDLE_RELEASE_SEC)
	return c
end

local function CountDecoded(c)
	local n = 0
	for _ in pairs(c.days) do
		n = n + 1
	end
	return n
end

-- Releases every decoded day (the stored text is kept). Logs the count at debug and returns it.
---@param reason string
---@return number released  decoded days released
local function ReleaseCache(reason)
	local released = CountDecoded(cache)
	cache = { acc = nil, days = {}, lastRead = 0 }
	if released > 0 then
		Agio.Log("debug", "accounting", "ledger.cache.released", "Decoded accounting days released", {
			reason = reason,
			days = released,
		})
	end
	return released
end

IdleCheck = function()
	idleTimerArmed = false
	if next(cache.days) == nil then
		return
	end
	local idle = Now() - cache.lastRead
	if idle >= IDLE_RELEASE_SEC then
		ReleaseCache("idle")
	else
		ArmIdleCheck(IDLE_RELEASE_SEC - idle)
	end
end

-- The decoded movements of one day (cached; the list is the one the cache keeps, so an edit of its entries is kept).
local function DayList(acc, day)
	local c = CacheOf(acc)
	local list = c.days[day]
	if not list then
		list = DecodeDay(DaysOf(acc)[day], day)
		c.days[day] = list
	end
	return list
end

-- The decoded movements of one day, not cached: the cached list when there is one, else a fresh decode. Used by the
-- writes that read a day to test it, so a day they leave untouched stays out of the cache.
local function PeekDay(acc, day)
	local list = CacheOf(acc).days[day]
	if list then
		return list
	end
	return DecodeDay(DaysOf(acc)[day], day)
end

-- The stored day numbers of the store, oldest first.
local function SortedDays(acc)
	local keys = {}
	for day in pairs(DaysOf(acc)) do
		if type(day) == "number" then
			keys[#keys + 1] = day
		end
	end
	table.sort(keys)
	return keys
end

--- The stored local day numbers of the store, oldest first (the keys only: no day is decoded).
---@param acc table
---@return number[]
function Ledger.DayKeys(acc)
	Touch(acc)
	return SortedDays(acc)
end

--- The movements of one local day, decoded and cached. The list is the cached one: read it, do not add or remove its items
--- (an entry may be edited in place, then call Changed). A day with no movement gives an empty list and is not cached.
---@param acc table
---@param day number
---@return table[]
function Ledger.DayEntries(acc, day)
	Touch(acc)
	if DaysOf(acc)[day] == nil then
		return {}
	end
	return DayList(acc, day)
end

--- The movements from `fromDay` to `toDay` (both included, local day numbers; a nil bound is open), oldest day first and in
--- recording order within a day. Only the days of the range are decoded. The list is new on each call; its entries are the
--- cached ones, so callers must not add or remove them (an entry may be edited in place, then call Changed).
---@param acc table   the accounting store (Agio.db.accounting)
---@param fromDay number|nil
---@param toDay number|nil
---@return table[]    the entry tables
function Ledger.EntriesBetween(acc, fromDay, toDay)
	Touch(acc)
	local out, n = {}, 0
	local days = SortedDays(acc)
	for i = 1, #days do
		local day = days[i]
		if (fromDay == nil or day >= fromDay) and (toDay == nil or day <= toDay) then
			local list = DayList(acc, day)
			for j = 1, #list do
				n = n + 1
				out[n] = list[j]
			end
		end
	end
	return out
end

--- Every movement of the store, oldest day first. It decodes every day: for exports only; the readers ask for the period
--- they show (EntriesBetween).
---@param acc table  the accounting store (Agio.db.accounting)
---@return table[]   the entry tables
function Ledger.Entries(acc)
	return Ledger.EntriesBetween(acc, nil, nil)
end

--- The movements of one kind, oldest first. A day whose text holds no such kind is skipped without being decoded (the kind is
--- a field of every line, written between two "|"). Used by the readers that need every movement of one kind, such as the
--- postings that a sale is matched to.
---@param acc table
---@param kind string
---@return table[]
function Ledger.EntriesOfKind(acc, kind)
	Touch(acc)
	local out, n = {}, 0
	local needle = "|" .. kind .. "|"
	local store = DaysOf(acc)
	local days = SortedDays(acc)
	for i = 1, #days do
		local day = days[i]
		local text = store[day]
		if type(text) == "string" and text:find(needle, 1, true) then
			local list = DayList(acc, day)
			for j = 1, #list do
				if list[j].kind == kind then
					n = n + 1
					out[n] = list[j]
				end
			end
		end
	end
	return out
end

--- Releases the decoded days of the store (the stored text is kept). Agio_Accounting calls it when the Accounting window closes.
---@param reason string  why, for the log (for example "window.closed")
---@return number released  decoded days released
function Ledger.Release(reason)
	return ReleaseCache(reason or "released")
end

---@param acc table
---@return number decoded  days decoded and held for the store (0 for another store)
function Ledger.CachedDays(acc)
	if cache.acc ~= acc then
		return 0
	end
	return CountDecoded(cache)
end

--- Test helper: an empty cache and no idle check pending from this module.
function Ledger.ResetForTests()
	cache = { acc = nil, days = {}, lastRead = 0 }
	idleTimerArmed = false
end

--- Appends an entry as it is (already normalized) to its day. Used by Push.
---@param acc table
---@param entry table  its day is the local day number (set from ts when missing)
---@return table entry
function Ledger.Append(acc, entry)
	local day = math.floor(tonumber(entry.day) or math.floor((tonumber(entry.ts) or 0) / SECONDS_PER_DAY))
	entry.day = day
	local list = DayList(acc, day)
	list[#list + 1] = entry
	local days = DaysOf(acc)
	days[day] = (days[day] or "") .. EncodeEntry(entry) .. "\n"
	return entry
end

--- Appends a movement: the contract normalizes it, the optional fields are kept, and the day string is extended.
---@param acc table   the accounting store
---@param entry table the raw entry
---@return table normalized the stored entry
function Ledger.Push(acc, entry)
	local normalized = (Agio.Contracts and Agio.Contracts.MakeLedgerEntry)
		and Agio.Contracts.MakeLedgerEntry(entry)
		or entry
	if type(normalized) == "table" and type(entry) == "table" then
		for i = 1, #OPTIONAL_FIELDS do
			local field = OPTIONAL_FIELDS[i]
			if entry[field] ~= nil then
				normalized[field] = entry[field]
			end
		end
	end
	return Ledger.Append(acc, normalized)
end

--- Rewrites the stored text of one day from its decoded entries. Call it after entries of that day were edited in place.
---@param acc table
---@param day number  the local day of the edited entries
function Ledger.Changed(acc, day)
	DaysOf(acc)[day] = EncodeDay(DayList(acc, day))
end

-- Removes every entry for which `shouldRemove(entry)` is true. Returns how many were removed.
---@param acc table
---@param shouldRemove fun(entry: table): boolean
---@return number removed
function Ledger.RemoveWhere(acc, shouldRemove)
	local c = CacheOf(acc)
	local days = DaysOf(acc)
	local removed = 0
	local sorted = SortedDays(acc)
	for i = 1, #sorted do
		local day = sorted[i]
		local list = PeekDay(acc, day)
		local kept, n = {}, 0
		for j = 1, #list do
			if shouldRemove(list[j]) then
				removed = removed + 1
			else
				n = n + 1
				kept[n] = list[j]
			end
		end
		-- Only a day that loses movements is written and cached again; the others keep their state.
		if n == 0 then
			days[day] = nil
			c.days[day] = nil
		elseif n ~= #list then
			days[day] = EncodeDay(kept)
			c.days[day] = kept
		end
	end
	return removed
end

--- The item keys with at least one movement in the store (read from the text, without decoding every movement).
---@param acc table
---@return table<string, boolean> keys
function Ledger.ItemKeys(acc)
	local keys = {}
	for _, day in ipairs(SortedDays(acc)) do
		local text = DaysOf(acc)[day]
		if type(text) == "string" then
			for line in text:gmatch("([^\n]*)\n") do
				local itemKey = line:match("^[^|]*|[^|]*|[^|]*|([^|]*)")
				if itemKey and itemKey ~= "" then
					keys[Unescape(itemKey)] = true
				end
			end
		end
	end
	return keys
end

--- Drops the days older than the retention window: `days` back from `nowSec`, by local day. A day is dropped whole and is not
--- decoded: the count comes from its lines. `days` nil (kept forever) drops nothing.
---@param acc table
---@param nowSec number
---@param days integer|nil the retention window in days (Agio.DataRetention.Days)
---@return number removed  movements removed
---@return number dropped  days removed
function Ledger.Purge(acc, nowSec, days)
	if days == nil then
		return 0, 0
	end
	local cutoffDay = Agio.LocalTime.DayOf(nowSec - days * SECONDS_PER_DAY)
	local days = DaysOf(acc)
	local c = CacheOf(acc)
	local removed, dropped = 0, 0
	for _, day in ipairs(SortedDays(acc)) do
		if day < cutoffDay then
			local _, lines = (days[day] or ""):gsub("\n", "\n")
			removed = removed + lines
			dropped = dropped + 1
			days[day] = nil
			c.days[day] = nil
		end
	end
	return removed, dropped
end

--- Compacts every day strictly before `today` (`Agio.LocalTime.DayOf(nowSec)`): entries of the same
--- `(kind, itemKey, char, label, labelArg)` (and `name` when both `itemKey` and `label` are empty)
--- are merged into one row, summing quantities and amounts while keeping the current day untouched.
---@param acc table
---@param nowSec number
---@return number daysCompacted
---@return number rowsBefore
---@return number rowsAfter
function Ledger.Compact(acc, nowSec)
	local today = Agio.LocalTime.DayOf(nowSec)
	local days = DaysOf(acc)
	local c = CacheOf(acc)
	local daysCompacted, rowsBefore, rowsAfter = 0, 0, 0
	for _, day in ipairs(SortedDays(acc)) do
		if day < today then
			local list = PeekDay(acc, day)
			local n = #list
			if n > 1 then
				local groups = {}
				local order = {}
				for i = 1, n do
					local e = list[i]
					local itemKey = e.itemKey or ""
					local label = e.label or ""
					local labelArg = e.labelArg or ""
					local namePart = (itemKey == "" and label == "") and (e.name or "") or ""
					local gk = (e.kind or "") .. "\0" .. itemKey .. "\0" .. (e.char or "") .. "\0" .. label .. "\0" .. labelArg .. "\0" .. namePart
					local g = groups[gk]
					if not g then
						g = { e }
						groups[gk] = g
						order[#order + 1] = gk
					else
						g[#g + 1] = e
					end
				end
				if #order < n then
					local merged = {}
					for i = 1, #order do
						local g = groups[order[i]]
						if #g == 1 then
							merged[#merged + 1] = g[1]
						else
							local first = g[1]
							local maxTs = first.ts or 0
							local qty, total, deposit = 0, 0, 0
							local bid, consignment, matched = 0, 0, 0
							local buyer, sender, source = first.buyer, first.sender, first.source
							local sameBuyer, sameSender, sameSource = true, true, true
							for j = 1, #g do
								local e = g[j]
								if (e.ts or 0) > maxTs then maxTs = e.ts or 0 end
								qty = qty + (e.qty or 0)
								total = total + (e.total or 0)
								deposit = deposit + (e.deposit or 0)
								bid = bid + (e.bid or 0)
								consignment = consignment + (e.consignment or 0)
								matched = matched + (e.matched or 0)
								if e.buyer ~= buyer then sameBuyer = false end
								if e.sender ~= sender then sameSender = false end
								if e.source ~= source then sameSource = false end
							end
							merged[#merged + 1] = {
								day = day,
								ts = maxTs,
								char = first.char,
								kind = first.kind,
								itemKey = first.itemKey,
								name = first.name,
								qty = qty,
								unitPrice = qty > 0 and math.floor(total / qty + 0.5) or 0,
								total = total,
								deposit = deposit,
								label = first.label,
								labelArg = first.labelArg,
								source = sameSource and source or nil,
								bid = bid > 0 and bid or nil,
								consignment = consignment > 0 and consignment or nil,
								buyer = sameBuyer and buyer or nil,
								sender = sameSender and sender or nil,
								matched = matched > 0 and matched or nil,
							}
						end
					end
					table.sort(merged, function(a, b) return (a.ts or 0) < (b.ts or 0) end)
					days[day] = EncodeDay(merged)
					-- The rewritten day is decoded again when it is next read.
					c.days[day] = nil
					daysCompacted = daysCompacted + 1
					rowsBefore = rowsBefore + n
					rowsAfter = rowsAfter + #merged
				end
			end
		end
	end
	return daysCompacted, rowsBefore, rowsAfter
end
