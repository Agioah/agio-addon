local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.PackedRow: the reader of one row of an Agio Sync table. Agio Sync writes the item rows of the active pricebook
-- (Agio_Prices, `items`) and the rows of each house of the houses file (Agio_Houses) in one of two forms:
--   - a table, the values in the order of the table's `columns`: { 12345, 13000, nil, 0.5, 490123 };
--   - packed (the table carries `packed = true`): one string with the same values joined by ",", an empty field for a
--     missing value: "12345,13000,,0.5,490123".
-- The reader decides per row by its type, so an older Agio Sync (table rows) and a newer one (packed rows) read the same.
-- A field that is a number is read as a number; a field that is not a number stays a string.
--
-- Decode gives the table row of a row (the shape of a table row, nil for an empty field). Cached does the same for a packed
-- string through a bounded cache, so tooltips and refreshes that read one item decode it once. Field reads one field of a
-- row without building a table, for the scans over every row.

local PackedRow = {}
Agio.PackedRow = PackedRow

-- Decoded rows are kept per column count, in two generations of at most CACHE_LIMIT entries: the newer one is read first,
-- an older hit is promoted, and the older generation is dropped when the newer one is full. The memory is bounded.
local CACHE_LIMIT = 2000
local NO_COLUMN_COUNT = -1
local generations = {}

--- The table row of a row. A table is returned as it is. A packed string is decoded into a new table with its first ncols
--- fields (all of its fields when ncols is nil); a missing or empty field is nil. nil for any other value.
---@param row any
---@param ncols integer|nil
---@return table|nil
function PackedRow.Decode(row, ncols)
	if type(row) == "table" then
		return row
	end
	if type(row) ~= "string" then
		return nil
	end
	local out = {}
	local limit = ncols or math.huge
	local i = 0
	local start = 1
	while i < limit do
		i = i + 1
		local comma = string.find(row, ",", start, true)
		local stop = (comma or #row + 1) - 1
		if stop >= start then
			local text = string.sub(row, start, stop)
			out[i] = tonumber(text) or text
		end
		if not comma then
			break
		end
		start = comma + 1
	end
	return out
end

--- One field of a row, by its 1-based position: a number, a string for a text field, nil for an empty or missing field. A
--- table row gives its value at that position. A packed string is read up to that field, with no table built.
---@param row any
---@param pos integer
---@return number|string|nil
function PackedRow.Field(row, pos)
	if type(row) == "table" then
		return row[pos]
	end
	if type(row) ~= "string" or type(pos) ~= "number" or pos < 1 then
		return nil
	end
	local start = 1
	for _ = 1, pos - 1 do
		local comma = string.find(row, ",", start, true)
		if not comma then
			return nil
		end
		start = comma + 1
	end
	local stop = (string.find(row, ",", start, true) or #row + 1) - 1
	if stop < start then
		return nil
	end
	local text = string.sub(row, start, stop)
	return tonumber(text) or text
end

--- The table row of a row, through the bounded cache for a packed string: decoded once, then read from the cache until
--- PackedRow.Clear (each publish of an Agio Sync table). A table is returned as it is. The table of a packed string is
--- shared by every reader: callers must not write to it.
---@param row any
---@param ncols integer|nil
---@return table|nil
function PackedRow.Cached(row, ncols)
	if type(row) ~= "string" then
		return PackedRow.Decode(row, ncols)
	end
	local key = ncols or NO_COLUMN_COUNT
	local gen = generations[key]
	if not gen then
		gen = { cur = {}, old = {}, count = 0 }
		generations[key] = gen
	end
	local hit = gen.cur[row]
	if hit then
		return hit
	end
	hit = gen.old[row] or PackedRow.Decode(row, ncols)
	if gen.count >= CACHE_LIMIT then
		gen.old = gen.cur
		gen.cur = {}
		gen.count = 0
	end
	gen.cur[row] = hit
	gen.count = gen.count + 1
	return hit
end

--- Forgets every cached row (the published Agio Sync tables changed). The next read decodes again.
function PackedRow.Clear()
	generations = {}
end

--- The cache of decoded rows, for the memory report of the development QA tester (the report only reads it).
---@return table
function PackedRow.DebugTable()
	return generations
end

return PackedRow
