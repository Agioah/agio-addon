local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.PriceRows: the rows of an Agio Sync table, in the form Agio Sync writes (one text or table per item, "raw") or in the
-- compact form of Agio. This file is the only one that knows the compact form: it packs, reads one row or one field, lists
-- the items and counts, and it answers the same for both forms (docs/spec/02, "Compact form of the prices").
--
-- Prices: { compact = 1, count, columns, base = { first, blocks }, variants = { first, blocks } }. `base` has the rows of the
-- items and `variants` those of an item with a suffix. A block is one text with up to BLOCK_ROWS rows sorted by key; `first`
-- has the key of the first row of each block. In a block every column has a base value and a fixed width, so a row is read
-- where it is, without reading the ones before it:
--   rows (2 digits) | length of the headers (2) | headers | keys, row by row | column 1 | column 2 | ...
--   header of a column: width (1) | digits of the base (1) | form (1: decimals, and a sign) | base
--   a value is its difference with the base plus one; 0 is no value. Width 0: every row has the base (or none has a value).
-- History: { compact = 1, count, points = { [item id] = text } }, each text the points of one item as differences.
-- The digits are 90 printable characters without the quote, the backslash, "|" and "`".

local PriceRows = {}
Agio.PriceRows = PriceRows

local PackedRow = Agio.PackedRow

local byte, char, find, floor, concat = string.byte, string.char, string.find, math.floor, table.concat

local VERSION = 1
local RADIX = 90
local BLOCK_ROWS = 64
local MAX_WIDTH = 8 -- 90^8 is under 2^53, so every step is exact
local MAX_COLUMNS = 40
local MAX_DECIMALS = 6
-- The key of a variant: id * SUFFIX_SPAN + suffix + SUFFIX_ZERO. With these limits it has at most 14 digits, the ones that
-- a saved file keeps for sure.
local SUFFIX_ZERO = 1048576
local SUFFIX_SPAN = 2 * SUFFIX_ZERO
local MAX_ID = 40000000
-- Items per group while sorting: a group is sorted in one go, so it has to be small.
local SORT_GROUP = 32

local ENCODE, DIGIT = {}, {}
do
	local n = 0
	for code = 33, 126 do
		if code ~= 34 and code ~= 92 and code ~= 96 and code ~= 124 then
			ENCODE[n] = char(code)
			DIGIT[code] = n
			n = n + 1
		end
	end
end

local POWER, SCALE = {}, {}
for i = 0, MAX_WIDTH do
	POWER[i] = RADIX ^ i
end
for i = 0, MAX_DECIMALS do
	SCALE[i] = 10 ^ i
end

-- ---------------------------------------------------------------------------
-- Digits
-- ---------------------------------------------------------------------------

-- The number of `w` digits at position `i`.
---@param s string
---@param i integer
---@param w integer
---@return number
local function Num(s, i, w)
	if w == 1 then
		return DIGIT[byte(s, i)]
	elseif w == 2 then
		local a, b = byte(s, i, i + 1)
		return DIGIT[a] * 90 + DIGIT[b]
	elseif w == 3 then
		local a, b, c = byte(s, i, i + 2)
		return (DIGIT[a] * 90 + DIGIT[b]) * 90 + DIGIT[c]
	elseif w == 4 then
		local a, b, c, d = byte(s, i, i + 3)
		return ((DIGIT[a] * 90 + DIGIT[b]) * 90 + DIGIT[c]) * 90 + DIGIT[d]
	end
	local v = 0
	for k = i, i + w - 1 do
		v = v * 90 + DIGIT[byte(s, k)]
	end
	return v
end

-- `v` in exactly `w` digits.
---@param v number
---@param w integer
---@return string
local function Digits(v, w)
	if w == 0 then
		return ""
	elseif w == 1 then
		return ENCODE[v]
	end
	local low = v % 90
	local high = (v - low) / 90
	if w == 2 then
		return ENCODE[high] .. ENCODE[low]
	end
	return Digits(high, w - 1) .. ENCODE[low]
end

-- The digits that a number from 0 needs, nil when it is over the limit.
---@param v number
---@return integer|nil
local function WidthOf(v)
	for w = 0, MAX_WIDTH do
		if v < POWER[w] then
			return w
		end
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Packing the prices
-- ---------------------------------------------------------------------------

-- The decimals a number needs, nil for a number that the compact form cannot hold exactly.
---@param v number
---@return integer|nil
local function DecimalsOf(v)
	if v ~= v or v >= POWER[MAX_WIDTH] or v <= -POWER[MAX_WIDTH] then
		return nil
	end
	for d = 0, MAX_DECIMALS do
		local scaled = floor(v * SCALE[d] + 0.5)
		if scaled / SCALE[d] == v then
			return d
		end
	end
	return nil
end

-- One column of a block: its header, its width and the values to write (0 for none). nil when a value does not fit.
---@param rows table[]  the decoded rows of the block
---@param c integer  the column
---@return string|nil header
---@return integer|nil width
---@return number[]|nil values
local function PackColumn(rows, c)
	local n, decimals = #rows, 0
	for r = 1, n do
		local v = rows[r][c]
		if v ~= nil then
			local d = type(v) == "number" and DecimalsOf(v) or nil
			if not d then
				return nil
			end
			decimals = d > decimals and d or decimals
		end
	end
	local scale, values, low, high, missing = SCALE[decimals], {}, nil, nil, false
	for r = 1, n do
		local v = rows[r][c]
		if v == nil then
			missing = true
		else
			local scaled = floor(v * scale + 0.5)
			if scaled / scale ~= v or scaled >= POWER[MAX_WIDTH] or scaled <= -POWER[MAX_WIDTH] then
				return nil
			end
			values[r] = scaled
			low = (not low or scaled < low) and scaled or low
			high = (not high or scaled > high) and scaled or high
		end
	end
	if not low then
		return ENCODE[0] .. ENCODE[0] .. ENCODE[0], 0, values
	end
	local magnitude = low < 0 and -low or low
	local baseWidth = WidthOf(magnitude)
	local width = (high == low and not missing) and 0 or WidthOf(high - low + 1)
	if not baseWidth or not width then
		return nil
	end
	baseWidth = baseWidth < 1 and 1 or baseWidth
	for r = 1, n do
		values[r] = values[r] and values[r] - low + 1 or 0
	end
	local form = decimals + (low < 0 and MAX_DECIMALS + 1 or 0)
	return ENCODE[width] .. ENCODE[baseWidth] .. ENCODE[form] .. Digits(magnitude, baseWidth), width, values
end

-- One block of rows. nil when a value does not fit.
---@param keys number[][]  the key columns of each row: { id } or { id, suffix }
---@param rows table[]
---@param keyColumns integer
---@param columns integer
---@param step fun()
---@return string|nil
local function PackBlock(keys, rows, keyColumns, columns, step)
	local n = #rows
	local headers, body, b = {}, {}, 0
	local keyWidths, keyValues = {}, {}
	for k = 1, keyColumns do
		headers[k], keyWidths[k], keyValues[k] = PackColumn(keys, k)
		if not headers[k] then
			return nil
		end
	end
	for r = 1, n do
		for k = 1, keyColumns do
			b = b + 1
			body[b] = Digits(keyValues[k][r], keyWidths[k])
		end
	end
	for c = 1, columns do
		step()
		local header, width, values = PackColumn(rows, c)
		if not header or not width or not values then
			return nil
		end
		headers[keyColumns + c] = header
		if width > 0 then
			for r = 1, n do
				b = b + 1
				body[b] = Digits(values[r], width)
			end
		end
	end
	local head = concat(headers)
	return Digits(n, 2) .. Digits(#head, 2) .. head .. concat(body)
end

-- The id and the suffix of a raw key: 765, "765" or "765:1204". nil for any other key.
---@param key any
---@return number|nil id
---@return number|nil suffix
local function SplitKey(key)
	local id, suffix = key, nil
	if type(key) == "string" then
		local a, b = key:match("^(%d+):(%-?%d+)$")
		id, suffix = tonumber(a or key), tonumber(b)
		if not id or (b and (a .. ":" .. b) ~= ("%d:%d"):format(id, suffix)) then
			return nil
		end
	end
	if type(id) ~= "number" or id < 1 or id % 1 ~= 0 or id > MAX_ID
		or (suffix and (suffix <= -SUFFIX_ZERO or suffix >= SUFFIX_ZERO)) then
		return nil
	end
	return id, suffix
end

-- The keys of one section in order. They are sorted in small groups of ids, with a step between two of them.
---@param groups table<integer, number[]>
---@param step fun()
---@return number[]
local function SortedKeys(groups, step)
	local order, out, n = {}, {}, 0
	for group in pairs(groups) do
		order[#order + 1] = group
	end
	table.sort(order)
	for i = 1, #order do
		step()
		local keys = groups[order[i]]
		table.sort(keys)
		for k = 1, #keys do
			n = n + 1
			out[n] = keys[k]
		end
	end
	return out
end

---@param data table  the raw rows
---@param keys number[]  sorted: ids, or keys of variants
---@param isVariant boolean
---@param columns integer
---@param step fun()
---@return table|nil section
local function PackSection(data, keys, isVariant, columns, step)
	local first, blocks = {}, {}
	for from = 1, #keys, BLOCK_ROWS do
		local blockKeys, rows = {}, {}
		for i = from, math.min(from + BLOCK_ROWS - 1, #keys) do
			local key, row = keys[i], nil
			if isVariant then
				local id = floor(key / SUFFIX_SPAN)
				local suffix = key - id * SUFFIX_SPAN - SUFFIX_ZERO
				blockKeys[#blockKeys + 1] = { id, suffix }
				row = data[("%d:%d"):format(id, suffix)]
			else
				blockKeys[#blockKeys + 1] = { key }
				row = data[key]
				if row == nil then
					row = data[("%d"):format(key)]
				end
			end
			row = PackedRow.Decode(row, columns)
			if not row then
				return nil
			end
			rows[#rows + 1] = row
			step()
		end
		local block = PackBlock(blockKeys, rows, isVariant and 2 or 1, columns, step)
		if not block then
			return nil
		end
		first[#first + 1] = keys[from]
		blocks[#blocks + 1] = block
	end
	return { first = first, blocks = blocks }
end

--- The compact form of raw price rows. `step` is called often, so the caller can stop there for a while (the raw rows must
--- not change meanwhile). nil and a reason when a key or a value does not fit exactly: the raw rows stay in use then.
---@param data table  raw rows by key
---@param columns integer  how many columns the table names
---@param step fun()
---@return table|nil rows
---@return string|nil reason  "columns" | "key" | "value"
function PriceRows.Pack(data, columns, step)
	if columns < 1 or columns > MAX_COLUMNS then
		return nil, "columns"
	end
	local base, variants, count = {}, {}, 0
	for raw in pairs(data) do
		local id, suffix = SplitKey(raw)
		if not id or (type(raw) == "string" and not suffix and data[id] ~= nil) then
			return nil, "key"
		end
		local groups, key = base, id
		if suffix then
			groups, key = variants, id * SUFFIX_SPAN + suffix + SUFFIX_ZERO
		end
		local index = floor(id / SORT_GROUP)
		local group = groups[index]
		if not group then
			group = {}
			groups[index] = group
		end
		group[#group + 1] = key
		count = count + 1
		step()
	end
	local packedBase = PackSection(data, SortedKeys(base, step), false, columns, step)
	local packedVariants = packedBase and PackSection(data, SortedKeys(variants, step), true, columns, step)
	if not packedVariants then
		return nil, "value"
	end
	return { compact = VERSION, count = count, columns = columns, base = packedBase, variants = packedVariants }, nil
end

-- ---------------------------------------------------------------------------
-- Reading the prices
-- ---------------------------------------------------------------------------

-- The section and the block found last: a scan over a house goes in the order of the ids and stays in the same block.
local lastSection, lastBlock = nil, 1

-- The block that may hold a key, nil when the key is before the first one.
---@param section table
---@param key number
---@return string|nil
local function BlockOf(section, key)
	local first = section.first
	if section == lastSection and key >= first[lastBlock] then
		local after = first[lastBlock + 1]
		if not after or key < after then
			return section.blocks[lastBlock]
		end
	end
	local lo, hi = 1, #first
	if hi == 0 or key < first[1] then
		return nil
	end
	while lo < hi do
		local sum = lo + hi + 1
		local mid = (sum - sum % 2) / 2
		if first[mid] <= key then
			lo = mid
		else
			hi = mid - 1
		end
	end
	lastSection, lastBlock = section, lo
	return section.blocks[lo]
end

-- The header of a column: its width, its base, its scale and where the next header starts. The base is nil when no row has
-- a value.
---@param s string
---@param h integer
---@return integer width
---@return number|nil base
---@return number scale
---@return integer next
local function Header(s, h)
	local w, bw, form = byte(s, h, h + 2)
	w, bw, form = DIGIT[w], DIGIT[bw], DIGIT[form]
	if bw == 0 then
		return w, nil, 1, h + 3
	end
	local base = Num(s, h + 3, bw)
	if form > MAX_DECIMALS then
		return w, -base, SCALE[form - MAX_DECIMALS - 1], h + 3 + bw
	end
	return w, base, SCALE[form], h + 3 + bw
end

-- The headers of the blocks read last, decoded: one array per block, in two generations of at most HEADS_LIMIT blocks (about
-- 1 KB each). A list or a scan reads many rows of the same blocks, and decoding the headers costs more than the row itself.
--   1 rows | 2 where the keys start | 3 width of a key | 4, 5 width and base of the id | 6 base of the suffix
--   then four per column, from HEAD_COLUMNS: where its values start | width | base minus one (false: no value) | scale
local HEADS_LIMIT = 256
local HEAD_COLUMNS = 7
local heads = { cur = {}, old = {}, count = 0 }

---@param s string  a block
---@param keyColumns integer  1 for the items, 2 for the variants
---@param columns integer
---@return table
local function DecodeHead(s, keyColumns, columns)
	local n, keys = Num(s, 1, 2), 5 + Num(s, 3, 2)
	local w, base, scale, h = Header(s, 5)
	local suffixWidth, suffixBase = 0, 0 ---@type integer, number|nil
	if keyColumns == 2 then
		local wide, from, _, after = Header(s, h)
		suffixWidth, suffixBase, h = wide, from, after
	end
	---@type (number|false|nil)[]
	local head = { n, keys, w + suffixWidth, w, base, suffixBase }
	local at, k = keys + n * (w + suffixWidth), HEAD_COLUMNS
	for _ = 1, columns do
		w, base, scale, h = Header(s, h)
		local before = false ---@type number|false
		if base then
			before = base - 1
		end
		head[k], head[k + 1], head[k + 2], head[k + 3] = at, w, before, scale
		at = at + n * w
		k = k + 4
	end
	return head
end

---@param s string
---@param keyColumns integer
---@param columns integer
---@return table
local function HeadOf(s, keyColumns, columns)
	local head = heads.cur[s]
	if head then
		return head
	end
	head = heads.old[s] or DecodeHead(s, keyColumns, columns)
	if heads.count >= HEADS_LIMIT then
		heads.old, heads.cur, heads.count = heads.cur, {}, 0
	end
	heads.cur[s] = head
	heads.count = heads.count + 1
	return head
end

-- The row after the one found last: what a scan in the order of the ids asks for next.
local nextBlock, nextIndex = nil, 0

-- Where a row is: its block, the decoded headers of the block and the index of the row from 0. nil without the row.
---@param rows table
---@param id number
---@param suffix number|nil
---@return string|nil block
---@return table|nil head
---@return integer index
local function Locate(rows, id, suffix)
	local s
	if suffix then
		s = BlockOf(rows.variants, id * SUFFIX_SPAN + suffix + SUFFIX_ZERO)
	else
		s = BlockOf(rows.base, id)
	end
	if not s then
		return nil, nil, 0
	end
	local head = HeadOf(s, suffix and 2 or 1, rows.columns)
	local width, w = head[3], head[4]
	local want = id - head[5] + 1
	if want >= POWER[w] and not (w == 0 and want == 1) then
		return nil, nil, 0
	end
	local keys = head[2]
	if not suffix and w > 0 and s == nextBlock and nextIndex < head[1] and Num(s, keys + nextIndex * w, w) == want then
		nextIndex = nextIndex + 1
		return s, head, nextIndex - 1
	end
	local text = w > 0 and Digits(want, w) or ""
	if suffix then
		w = width - w
		want = suffix - head[6] + 1
		if want < 1 or (want >= POWER[w] and not (w == 0 and want == 1)) then
			return nil, nil, 0
		end
		text = w > 0 and (text .. Digits(want, w)) or text
	end
	if width == 0 then
		return s, head, 0
	end
	local stop = keys + head[1] * width
	local at = find(s, text, keys, true)
	while at and at < stop do
		if (at - keys) % width == 0 then
			local index = (at - keys) / width
			nextBlock, nextIndex = s, index + 1
			return s, head, index
		end
		at = find(s, text, at + 1, true)
	end
	return nil, nil, 0
end

---@param rows table
---@param id number
---@param suffix number|nil
---@return table|nil
local function ReadCompact(rows, id, suffix)
	local s, head, index = Locate(rows, id, suffix)
	if not s or not head then
		return nil
	end
	local out, k = {}, HEAD_COLUMNS
	for c = 1, rows.columns do
		local base = head[k + 2]
		if base then
			local w = head[k + 1]
			local d = w == 0 and 1 or Num(s, head[k] + index * w, w)
			if d > 0 then
				out[c] = (base + d) / head[k + 3]
			end
		end
		k = k + 4
	end
	return out
end

-- The decoded rows, in two generations of at most CACHE_LIMIT rows (as PackedRow does): lists and tooltips read the same
-- row several times. rows table -> { key -> row }.
local CACHE_LIMIT = 2000
local cache = { cur = {}, old = {}, count = 0 }

---@param rows any
---@return boolean
local function IsCompact(rows)
	return rows.compact ~= nil
end

-- The raw row of an item: its variant's, or the one of its id as a number or a text.
---@param data table
---@param id number
---@param suffix number|nil
---@return any
local function RawRow(data, id, suffix)
	if suffix then
		return data[("%d:%d"):format(id, suffix)]
	end
	local row = data[id]
	if row == nil then
		row = data[("%d"):format(id)]
	end
	return row
end

--- The row of an item (or of its variant with a suffix): the values in the order of the columns, nil for a missing one.
--- The table is shared by every reader: callers must not write to it. nil when there is no such row.
---@param rows table
---@param id number
---@param suffix number|nil
---@param columns integer
---@return table|nil
function PriceRows.Get(rows, id, suffix, columns)
	if not IsCompact(rows) then
		return PackedRow.Cached(RawRow(rows, id, suffix), columns)
	end
	local key = suffix and (id * SUFFIX_SPAN + suffix + SUFFIX_ZERO) or id
	local cur = cache.cur[rows]
	local hit = cur and cur[key]
	if hit then
		return hit
	end
	local old = cache.old[rows]
	hit = old and old[key] or ReadCompact(rows, id, suffix)
	if not hit then
		return nil
	end
	if cache.count >= CACHE_LIMIT then
		cache.old, cache.cur, cache.count = cache.cur, {}, 0
		cur = nil
	end
	if not cur then
		cur = {}
		cache.cur[rows] = cur
	end
	cur[key] = hit
	cache.count = cache.count + 1
	return hit
end

--- One field of the row of an item, read alone: for the scans over a whole house. It leaves the cache as it is.
---@param rows table
---@param id number
---@param pos integer  the column
---@return number|string|nil
function PriceRows.Field(rows, id, pos)
	if not IsCompact(rows) then
		return PackedRow.Field(RawRow(rows, id, nil), pos)
	end
	local s, head, index = Locate(rows, id, nil)
	if not s or not head or pos > rows.columns then
		return nil
	end
	local k = HEAD_COLUMNS + (pos - 1) * 4
	local base, w = head[k + 2], head[k + 1]
	if not base then
		return nil
	end
	local d = w == 0 and 1 or Num(s, head[k] + index * w, w)
	return d > 0 and (base + d) / head[k + 3] or nil
end

--- The largest value of a column over every row, nil when none is a number above 0.
---@param rows table
---@param pos integer
---@return number|nil
function PriceRows.Largest(rows, pos)
	local largest = 0
	if not IsCompact(rows) then
		for _, row in pairs(rows) do
			local v = tonumber(PackedRow.Field(row, pos))
			if v and v > largest then
				largest = v
			end
		end
		return largest > 0 and largest or nil
	end
	if pos > rows.columns then
		return nil
	end
	for part = 1, 2 do
		local section = part == 1 and rows.base or rows.variants
		for i = 1, #section.blocks do
			local s = section.blocks[i]
			local n, h, at = Num(s, 1, 2), 5, 5 + Num(s, 3, 2)
			for _ = 1, part + pos - 1 do
				local w, bw = byte(s, h, h + 1)
				at = at + n * DIGIT[w]
				h = h + 3 + DIGIT[bw]
			end
			local w, base, scale = Header(s, h)
			if base then
				local d = w == 0 and 1 or 0
				-- A block whose widest value cannot pass the largest one so far needs no reading.
				if w > 0 and (base + POWER[w] - 2) / scale > largest then
					for r = 0, n - 1 do
						local v = Num(s, at + r * w, w)
						if v > d then
							d = v
						end
					end
				end
				if d > 0 and (base + d - 1) / scale > largest then
					largest = (base + d - 1) / scale
				end
			end
		end
	end
	return largest > 0 and largest or nil
end

--- The ids of the items with a row of their own (not only a variant), sorted and without duplicates, in a new table.
---@param rows table
---@return integer[]
function PriceRows.ItemIds(rows)
	local ids, n = {}, 0
	if not IsCompact(rows) then
		local seen = {}
		for key in pairs(rows) do
			local id = tonumber(key)
			if id and id > 0 and id % 1 == 0 and not seen[id] then
				seen[id] = true
				n = n + 1
				ids[n] = id
			end
		end
		table.sort(ids)
		return ids
	end
	local blocks = rows.base.blocks
	for i = 1, #blocks do
		local s = blocks[i]
		local at = 5 + Num(s, 3, 2)
		local w, base = Header(s, 5)
		for r = 0, Num(s, 1, 2) - 1 do
			n = n + 1
			ids[n] = w == 0 and base or base + Num(s, at + r * w, w) - 1
		end
	end
	return ids
end

--- How many rows (or items of the history) there are.
---@param rows any
---@return integer
function PriceRows.Count(rows)
	if type(rows) ~= "table" then
		return 0
	end
	if IsCompact(rows) then
		return rows.count
	end
	local n = 0
	for _ in pairs(rows) do
		n = n + 1
	end
	return n
end

--- Whether there is any row. Cheap for both forms.
---@param rows any
---@return boolean
function PriceRows.HasAny(rows)
	if type(rows) ~= "table" then
		return false
	end
	if IsCompact(rows) then
		return type(rows.count) == "number" and rows.count > 0
	end
	return next(rows) ~= nil
end

--- Forgets the decoded rows and headers (the published tables changed).
function PriceRows.Clear()
	heads = { cur = {}, old = {}, count = 0 }
	lastSection, lastBlock = nil, 1
	nextBlock, nextIndex = nil, 0
	cache = { cur = {}, old = {}, count = 0 }
end

--- The decoded rows and headers, for the memory report of the development QA tester (the report only reads it).
---@return table
function PriceRows.DebugTable()
	return { rows = cache, heads = heads }
end

-- ---------------------------------------------------------------------------
-- History
-- ---------------------------------------------------------------------------

-- One point of a raw text: "<key>,<lowest>,<typical>,<listings>". An empty field is no value; lowest and typical must
-- be above zero (0 is the no-value marker), listings is a count and 0 is a value. nil when the point has no value at all.
---@param text string
---@return table|nil  { key, lowest, typical, listings }
local function DecodePoint(text)
	local fields = {}
	for field in (text .. ","):gmatch("([^,]*),") do
		fields[#fields + 1] = field
	end
	if #fields ~= 4 then
		return nil
	end
	local key = tonumber(fields[1])
	if not key then
		return nil
	end
	local lowest = tonumber(fields[2])
	local typical = tonumber(fields[3])
	local listings = tonumber(fields[4])
	lowest = (lowest and lowest > 0) and lowest or nil
	typical = (typical and typical > 0) and typical or nil
	if not lowest and not typical and not listings then
		return nil
	end
	return { key = key, lowest = lowest, typical = typical, listings = listings }
end

---@param a table
---@param b table
---@return boolean
local function ByKey(a, b)
	return a.key < b.key
end

---@param text string
---@return table[]  the points, sorted by key
local function DecodePoints(text)
	local out = {}
	for part in text:gmatch("[^;]+") do
		out[#out + 1] = DecodePoint(part)
	end
	table.sort(out, ByKey)
	return out
end

--- The points of one raw history text, "<hourly>|<daily>": two lists sorted by key. nil when the text has no "|".
---@param text any
---@return table|nil  { hourly = {...}, daily = {...} }
function PriceRows.DecodeHistory(text)
	local hourly, daily
	if type(text) == "string" then
		hourly, daily = text:match("^([^|]*)|(.*)$")
	end
	if not hourly then
		return nil
	end
	return { hourly = DecodePoints(hourly), daily = DecodePoints(daily) }
end

-- Writes a whole number from 0 in as many digits as it needs: a digit from 45 up says that more follow.
---@param out string[]
---@param n integer
---@param v number
---@return integer
local function PutNumber(out, n, v)
	while v >= 45 do
		local high = floor(v / 45)
		n = n + 1
		out[n] = ENCODE[45 + v - high * 45]
		v = high
	end
	n = n + 1
	out[n] = ENCODE[v]
	return n
end

---@param s string
---@param i integer
---@return number value
---@return integer next
local function TakeNumber(s, i)
	local d = DIGIT[byte(s, i)]
	if d < 45 then
		return d, i + 1
	end
	local v, m = d - 45, 45
	i = i + 1
	d = DIGIT[byte(s, i)]
	while d >= 45 do
		v = v + (d - 45) * m
		m = m * 45
		i = i + 1
		d = DIGIT[byte(s, i)]
	end
	return v + d * m, i + 1
end

-- Whether a value of a point can be written: none, or a whole number of a size that stays exact in every difference.
---@param v number|nil
---@return boolean
local function FitsPoint(v)
	return v == nil or (v % 1 == 0 and v < 1e14 and v > -1e14)
end

---@param out string[]
---@param n integer
---@param v number
---@return integer
local function PutSigned(out, n, v)
	return PutNumber(out, n, v < 0 and -2 * v - 1 or 2 * v)
end

---@param v number
---@return number
local function Signed(v)
	return v % 2 == 1 and -(v + 1) / 2 or v / 2
end

-- A list of points: how many, then for each one the distance to the key before it with the flags of its missing values, and
-- the differences of its values. nil when a value does not fit.
---@param out string[]
---@param n integer
---@param points table[]
---@param step fun()
---@return integer|nil
local function PutPoints(out, n, points, step)
	n = PutNumber(out, n, #points)
	local key, lowest, typical, listings = 0, 0, 0, 0
	for i = 1, #points do
		local p = points[i]
		if p.key < 0 or not (FitsPoint(p.key) and FitsPoint(p.lowest) and FitsPoint(p.typical) and FitsPoint(p.listings)) then
			return nil
		end
		n = PutNumber(out, n, (p.key - key) * 8 + (p.lowest and 0 or 1) + (p.typical and 0 or 2) + (p.listings and 0 or 4))
		key = p.key
		if p.lowest then
			n = PutSigned(out, n, p.lowest - lowest)
			lowest = p.lowest
		end
		if p.typical then
			n = PutSigned(out, n, p.typical - typical)
			typical = p.typical
		end
		if p.listings then
			n = PutSigned(out, n, p.listings - listings)
			listings = p.listings
		end
		step()
	end
	return n
end

---@param s string
---@param i integer
---@return table[] points
---@return integer next
local function TakePoints(s, i)
	local count, out = nil, {}
	count, i = TakeNumber(s, i)
	local key, lowest, typical, listings, v = 0, 0, 0, 0, nil
	for k = 1, count do
		v, i = TakeNumber(s, i)
		local flags = v % 8
		key = key + (v - flags) / 8
		local p = { key = key }
		if flags % 2 == 0 then
			v, i = TakeNumber(s, i)
			lowest = lowest + Signed(v)
			p.lowest = lowest
		end
		if flags % 4 < 2 then
			v, i = TakeNumber(s, i)
			typical = typical + Signed(v)
			p.typical = typical
		end
		if flags < 4 then
			v, i = TakeNumber(s, i)
			listings = listings + Signed(v)
			p.listings = listings
		end
		out[k] = p
	end
	return out, i
end

--- The compact form of the raw history (item id -> text). See Pack. An item whose text cannot be read stays without points.
---@param items table
---@param step fun()
---@return table|nil rows
---@return string|nil reason
function PriceRows.PackHistory(items, step)
	local points, count = {}, 0
	for id, text in pairs(items) do
		local decoded = PriceRows.DecodeHistory(text)
		local packed = ""
		if decoded then
			local out = {}
			local n = PutPoints(out, 0, decoded.hourly, step)
			n = n and PutPoints(out, n, decoded.daily, step)
			if not n then
				return nil, "value"
			end
			packed = concat(out)
		end
		points[id] = packed
		count = count + 1
		step()
	end
	return { compact = VERSION, count = count, points = points }, nil
end

--- The points of one item of the history, in a new table. nil when it has none.
---@param items table
---@param id number|nil
---@return table|nil  { hourly = {...}, daily = {...} }
function PriceRows.Points(items, id)
	if not id then
		return nil
	end
	if not IsCompact(items) then
		return PriceRows.DecodeHistory(items[id])
	end
	local text = items.points[id]
	if not text or text == "" then
		return nil
	end
	local hourly, i = TakePoints(text, 1)
	return { hourly = hourly, daily = (TakePoints(text, i)) }
end

-- ---------------------------------------------------------------------------
-- Checks
-- ---------------------------------------------------------------------------

-- Whether every block of a section has the length that its headers say. Adds up its rows.
---@param section any
---@param columns integer  with the ones of the key
---@return integer|nil rows
local function CheckSection(section, columns)
	if type(section) ~= "table" or type(section.first) ~= "table" or type(section.blocks) ~= "table"
		or #section.first ~= #section.blocks then
		return nil
	end
	local rows = 0
	local prevFirst = nil
	for i = 1, #section.blocks do
		local s = section.blocks[i]
		local first = section.first[i]
		if type(s) ~= "string" or #s < 5 or type(first) ~= "number" or first ~= first or floor(first) ~= first then
			return nil
		end
		if prevFirst ~= nil and first <= prevFirst then
			return nil
		end
		prevFirst = first
		for k = 1, #s do
			if not DIGIT[byte(s, k)] then
				return nil
			end
		end
		local n, h, width = Num(s, 1, 2), 5, 0
		if n < 1 or n > BLOCK_ROWS then
			return nil
		end
		local stop = 5 + Num(s, 3, 2)
		for _ = 1, columns do
			if h + 3 > stop then
				return nil
			end
			local w, bw, form = byte(s, h, h + 2)
			w, bw, form = DIGIT[w], DIGIT[bw], DIGIT[form]
			if not w or not bw or not form or w > MAX_WIDTH or bw > MAX_WIDTH or form > 2 * MAX_DECIMALS + 1 or h + 3 + bw > stop then
				return nil
			end
			width = width + w
			h = h + 3 + bw
		end
		if h ~= stop or #s ~= stop - 1 + n * width then
			return nil
		end
		rows = rows + n
	end
	return rows
end

--- Whether rows can be read: raw rows always, compact ones when this version knows their form and their lengths add up.
---@param rows any
---@param columns integer|nil  how many columns the table names; nil for the history
---@return boolean ok
---@return string|nil reason  "form" | "broken"
function PriceRows.Check(rows, columns)
	if type(rows) ~= "table" then
		return false, "broken"
	end
	if not IsCompact(rows) then
		return true, nil
	end
	if rows.compact ~= VERSION then
		return false, "form"
	end
	if not columns then
		local n = 0
		if type(rows.points) ~= "table" then
			return false, "broken"
		end
		for _, text in pairs(rows.points) do
			if type(text) ~= "string" then
				return false, "broken"
			end
			n = n + 1
		end
		return n == rows.count, n ~= rows.count and "broken" or nil
	end
	if rows.columns ~= columns then
		return false, "broken"
	end
	local ok, base, variants = pcall(function()
		return CheckSection(rows.base, rows.columns + 1), CheckSection(rows.variants, rows.columns + 2)
	end)
	if ok and base and variants and base + variants == rows.count then
		return true, nil
	end
	return false, "broken"
end

--- Whether rows are in the compact form.
---@param rows any
---@return boolean
function PriceRows.IsPacked(rows)
	return type(rows) == "table" and IsCompact(rows)
end

---@param a table
---@param b table
---@return boolean
local function SamePoints(a, b)
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		local p, q = a[i], b[i]
		if p.key ~= q.key or p.lowest ~= q.lowest or p.typical ~= q.typical or p.listings ~= q.listings then
			return false
		end
	end
	return true
end

--- Whether compact rows hold exactly what raw rows hold. The date of a table is only a day, so this is how a copy of the
--- same day is known to be the same data. It stops at the first difference.
---@param raw table
---@param packed table
---@param columns integer|nil  nil for the history
---@param step fun()
---@return boolean
function PriceRows.Same(raw, packed, columns, step)
	local count = 0
	if columns and packed.columns ~= columns then
		return false
	end
	for key, value in pairs(raw) do
		count = count + 1
		if columns then
			local id, suffix = SplitKey(key)
			local a = id and PackedRow.Decode(value, columns) or nil
			local b = id and a and ReadCompact(packed, id, suffix) or nil
			if not a or not b then
				return false
			end
			for c = 1, columns do
				if a[c] ~= b[c] then
					return false
				end
			end
		else
			local a, b = PriceRows.DecodeHistory(value), PriceRows.Points(packed, key)
			if (a == nil) ~= (b == nil) or (a and b and not (SamePoints(a.hourly, b.hourly) and SamePoints(a.daily, b.daily))) then
				return false
			end
		end
		step()
	end
	return count == packed.count
end

return PriceRows
