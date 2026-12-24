local Agio = _G.Agio or {}
_G.Agio = Agio

-- Packed price history (Agio_History). Pure Lua 5.1 with no client API, so the offline tests load it directly.
--
-- A record is one day (daily) or one hour (hourly) of one item in one series: "min;market;longTerm", or
-- "min;market;longTerm;totalQty;listings" when a full scan counted units and listings. The fields are base-36
-- whole numbers and an empty field is a value that was never read.
--
-- An item string holds every record of one item in one series and kind: "key:record|key:record|...", the keys sorted
-- ascending and base-36 (the day or the hour number). One string per item keeps the saved file free of a table entry
-- per day or hour, which is what keeps ~7,000 items inside the client's load limits.
--
-- Retention (owner decision 2026-12-01): an hourly record older than HOURLY_RETENTION_HOURS (7 days) is never deleted: it
-- is squashed (averaged) into the daily record of its day, merged with the day's existing daily record when it has one.
-- Daily records older than DAILY_RETENTION_DAYS (90 days) are dropped; there is one daily point per day.

local Codec = {}
Agio.HistoryCodec = Codec

Codec.SCHEMA = 4  -- the store layout: one packed string per item and series; hourly points hold the market price only (schema 3 kept min, market, longTerm)
Codec.DAILY_RETENTION_DAYS = 90
Codec.HOURLY_RETENTION_HOURS = 7 * 24

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

--- Base-36 text of a non-negative whole number ("0" for zero).
---@param n number
---@return string
function Codec.ToBase36(n)
	n = math.floor(n)
	if n <= 0 then
		return "0"
	end
	local out = {}
	while n > 0 do
		local d = n % 36
		out[#out + 1] = string.sub(DIGITS, d + 1, d + 1)
		n = math.floor(n / 36)
	end
	return string.reverse(table.concat(out))
end

--- The whole number of a base-36 text, or nil when it is not one.
---@param s any
---@return number|nil
function Codec.FromBase36(s)
	if type(s) ~= "string" or s == "" then
		return nil
	end
	return tonumber(s, 36)
end

-- A positive value, rounded down, or nil.
---@param v any
---@return number|nil
local function Positive(v)
	if type(v) == "number" and v > 0 then
		return math.floor(v)
	end
	return nil
end

-- Field text of one value: base-36, empty when the value is not positive.
---@param v any
---@return string
local function Field(v)
	local p = Positive(v)
	if p then
		return Codec.ToBase36(p)
	end
	return ""
end

-- Splits a record on ';' and keeps the empty fields.
---@param packed string
---@return string[]
local function Split(packed)
	local out, pos = {}, 1
	while true do
		local semi = string.find(packed, ";", pos, true)
		if not semi then
			out[#out + 1] = string.sub(packed, pos)
			return out
		end
		out[#out + 1] = string.sub(packed, pos, semi - 1)
		pos = semi + 1
	end
end

--- Packs one record. The scan facts are appended only when one of them is given.
---@param minB number|nil
---@param mkt number|nil
---@param hist number|nil
---@param qty number|nil  units the full scan counted
---@param auctions number|nil  listings the full scan counted
---@return string
function Codec.Pack(minB, mkt, hist, qty, auctions)
	local base = Field(minB) .. ";" .. Field(mkt) .. ";" .. Field(hist)
	local q, a = Field(qty), Field(auctions)
	if q == "" and a == "" then
		return base
	end
	return base .. ";" .. q .. ";" .. a
end

-- Reads a record with the given number parser. Returns nil for every field when the text is not a 3- or 5-field record.
---@param packed any
---@param parse fun(s: string): number|nil
---@return number|nil, number|nil, number|nil, number|nil, number|nil
local function UnpackWith(packed, parse)
	if type(packed) ~= "string" then
		return nil, nil, nil, nil, nil
	end
	local f = Split(packed)
	if #f ~= 3 and #f ~= 5 then
		return nil, nil, nil, nil, nil
	end
	return parse(f[1]), parse(f[2]), parse(f[3]), parse(f[4] or ""), parse(f[5] or "")
end

--- Reads a packed record of this store (base-36 fields).
---@param packed any
---@return number|nil lowest, number|nil market, number|nil longTerm, number|nil totalQty, number|nil listings
function Codec.Unpack(packed)
	return UnpackWith(packed, Codec.FromBase36)
end

--- Merges two records of the same day or hour. The stored record wins; a value it lacks is filled from the other one.
--- A record that does not decode is replaced by the other one.
---@param existing string
---@param incoming string
---@return string
function Codec.Merge(existing, incoming)
	local eMin, eMkt, eHist, eQty, eAuc = Codec.Unpack(existing)
	if not (eMin or eMkt or eHist or eQty or eAuc) then
		return incoming
	end
	local iMin, iMkt, iHist, iQty, iAuc = Codec.Unpack(incoming)
	if not (iMin or iMkt or iHist or iQty or iAuc) then
		return existing
	end
	return Codec.Pack(eMin or iMin, eMkt or iMkt, eHist or iHist, eQty or iQty, eAuc or iAuc)
end

--- Packs the hourly point of an item: its market price only (the hourly points keep nothing else; owner decision 2026-12-01).
---@param mkt number|nil
---@return string|nil  nil when the market price is not a positive number
function Codec.PackMarket(mkt)
	local p = Positive(mkt)
	if p then
		return Codec.ToBase36(p)
	end
	return nil
end

--- The market price of a packed hourly point (one field). nil when the text is not a point.
---@param packed any
---@return number|nil
function Codec.UnpackMarket(packed)
	if type(packed) ~= "string" then
		return nil
	end
	local f = Split(packed)
	if #f == 1 then
		return Codec.FromBase36(f[1])
	end
	return nil
end

--- Encodes the records of one item: a table of number key -> packed record. Empty records are not written. The keys are
--- stored relative to the first key ("<first key>#<offset>:<record>|<offset>:<record>..."), so a year of hourly points stays
--- short.
---@param records table
---@return string
function Codec.Encode(records)
	local keys = {}
	for k, v in pairs(records) do
		if type(k) == "number" and type(v) == "string" and v ~= "" then
			keys[#keys + 1] = k
		end
	end
	if #keys == 0 then
		return ""
	end
	table.sort(keys)
	local base = keys[1]
	local parts = {}
	for i = 1, #keys do
		parts[i] = Codec.ToBase36(keys[i] - base) .. ":" .. records[keys[i]]
	end
	return Codec.ToBase36(base) .. "#" .. table.concat(parts, "|")
end

--- Decodes the item string of Codec.Encode into a table of number key -> packed record. Malformed entries are skipped.
---@param text any
---@return table
function Codec.Decode(text)
	local out = {}
	if type(text) ~= "string" or text == "" then
		return out
	end
	local baseText, body = string.match(text, "^(%w+)#(.*)$")
	if not baseText then
		return out
	end
	local origin = Codec.FromBase36(baseText) or 0
	for entry in string.gmatch(body, "[^|]+") do
		local k, v = string.match(entry, "^(%w+):(.+)$")
		local n = Codec.FromBase36(k)
		if n and v then
			out[origin + n] = v
		end
	end
	return out
end

--- Average of the fields of several unpacked records, each field over the records that have it. Rounded to whole numbers.
---@param list table[]  array of { min, mkt, hist }
---@return number|nil min, number|nil mkt, number|nil hist
function Codec.AverageFields(list)
	local sums = { 0, 0, 0 }
	local counts = { 0, 0, 0 }
	for i = 1, #list do
		local r = list[i]
		local values = { r.min, r.mkt, r.hist }
		for j = 1, 3 do
			if Positive(values[j]) then
				sums[j] = sums[j] + values[j]
				counts[j] = counts[j] + 1
			end
		end
	end
	local out = {}
	for j = 1, 3 do
		out[j] = counts[j] > 0 and math.floor(sums[j] / counts[j] + 0.5) or nil
	end
	return out[1], out[2], out[3]
end

-- Averages a squashed day into the day's existing daily record: each field is the mean of both when both have it.
-- The scan facts (units, listings) of the existing record are kept.
---@param existing string|nil
---@param mn number|nil
---@param mk number|nil
---@param hi number|nil
---@return string
local function AverageIntoDay(existing, mn, mk, hi)
	local eMin, eMkt, eHist, eQty, eAuc = Codec.Unpack(existing)
	---Mean of two values when both are positive, else the one that is.
	---@param a number|nil
	---@param b number|nil
	---@return number|nil
	local function Mean(a, b)
		if Positive(a) and Positive(b) then
			return math.floor((a + b) / 2 + 0.5)
		end
		return Positive(a) or Positive(b)
	end
	return Codec.Pack(Mean(eMin, mn), Mean(eMkt, mk), Mean(eHist, hi), eQty, eAuc)
end

--- Applies the retention rules to the records of one item, in place. An hourly point older than the retention is squashed: its
--- market price is averaged into the market of its day (the daily record keeps the rest of the day). A daily record older than
--- the retention is dropped.
---@param daily table   day number -> packed record
---@param hourly table  hour number -> packed market point
---@param nowDay number
---@param nowHour number
---@return table stats  { squashedHours, squashedDays, purgedDays }
function Codec.Retain(daily, hourly, nowDay, nowHour)
	local hourCut = nowHour - Codec.HOURLY_RETENTION_HOURS
	local dayCut = nowDay - Codec.DAILY_RETENTION_DAYS
	local groups, squashedHours = {}, 0
	for hour, packed in pairs(hourly) do
		if type(hour) == "number" and hour < hourCut then
			local day = math.floor(hour / 24)
			groups[day] = groups[day] or {}
			table.insert(groups[day], { mkt = Codec.UnpackMarket(packed) })
			hourly[hour] = nil
			squashedHours = squashedHours + 1
		end
	end
	local squashedDays = 0
	for day, list in pairs(groups) do
		local _, mk = Codec.AverageFields(list)
		if mk then
			daily[day] = AverageIntoDay(daily[day], nil, mk, nil)
			squashedDays = squashedDays + 1
		end
	end
	local purgedDays = 0
	for day in pairs(daily) do
		if type(day) == "number" and day < dayCut then
			daily[day] = nil
			purgedDays = purgedDays + 1
		end
	end
	return { squashedHours = squashedHours, squashedDays = squashedDays, purgedDays = purgedDays }
end

--- The records of one item in one series of a store field ("prices" or "hourly"), decoded. Empty when none are stored.
---@param db table
---@param field string
---@param series string
---@param key string
---@return table
function Codec.ReadItem(db, field, series, key)
	local bySeries = db[field] and db[field][series]
	local text = type(bySeries) == "table" and bySeries[key] or nil
	return Codec.Decode(text)
end

--- Stores the records of one item in one series of a store field. An empty table removes the item, and a series left
--- with no item is removed too.
---@param db table
---@param field string
---@param series string
---@param key string
---@param records table
function Codec.WriteItem(db, field, series, key, records)
	local bySeries = db[field][series]
	if type(bySeries) ~= "table" then
		if next(records) == nil then
			return
		end
		bySeries = {}
		db[field][series] = bySeries
	end
	local text = Codec.Encode(records)
	if text == "" then
		bySeries[key] = nil
		if next(bySeries) == nil then
			db[field][series] = nil
		end
	else
		bySeries[key] = text
	end
end

--- Merges every record of source into target: a day target lacks is copied, a day both have is merged (Codec.Merge).
---@param target table
---@param source table
---@return number added, number merged
function Codec.MergeRecords(target, source)
	local added, merged = 0, 0
	for k, v in pairs(source) do
		if target[k] == nil then
			target[k] = v
			added = added + 1
		elseif target[k] ~= v then
			target[k] = Codec.Merge(target[k], v)
			merged = merged + 1
		end
	end
	return added, merged
end

return Codec
