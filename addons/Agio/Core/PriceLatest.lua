local Agio = _G.Agio or {}
_G.Agio = Agio

-- The latest price of every item of the player's realm series, kept in the core saved data (AgioDB.latestPrices), so
-- tooltips, the Sell tab, accounting and the price engine read it at login with no history addon loaded:
--   latestPrices = { series = "us.normal.horde", items = { ["i:123"] = "<record>" } }
-- A record is seven fields separated by ';': day, lowest, market, longTerm, totalQty, listings, qtyDay. Whole numbers are
-- base-36 text, an empty field is a value that is unknown. Old six-field records decode with qtyDay = day when totalQty is set.
-- The record holds the last stored day of the item (the daily price) and the day of its last counted market stock (qtyDay).
-- The history addon writes it (Put, Reset); the core reads it (Get).

local PriceLatest = {}
Agio.PriceLatest = PriceLatest

local EMPTY_RECORD = ";;;;;;"
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"


---@return number
local function NowMs()
	if type(_G.GetTime) == "function" then
		return math.floor(_G.GetTime() * 1000)
	end
	return 0
end

--- Base-36 text of a non-negative whole number.
---@param n number
---@return string
local function ToBase36(n)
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

--- Field text of one whole number: base-36, or empty for a value that is not a positive number.
---@param v any
---@return string
local function Field(v)
	if type(v) == "number" and v > 0 then
		return ToBase36(v)
	end
	return ""
end

--- Encodes one latest record. Missing or non-positive fields are empty.
---@param rec table  { day, lowest, typical, longTerm, totalQty, listings, qtyDay }
---@return string
function PriceLatest.Encode(rec)
	return table.concat({
		Field(rec.day), Field(rec.lowest), Field(rec.typical), Field(rec.longTerm),
		Field(rec.totalQty), Field(rec.listings), Field(rec.qtyDay),
	}, ";")
end

--- Decodes one latest record; nil when the text is not a record.
--- Accepts old six-field records: when totalQty is present they decode with qtyDay = day.
---@param text string|nil
---@return table|nil  { day, lowest, typical, longTerm, totalQty, listings, qtyDay }
function PriceLatest.Decode(text)
	if type(text) ~= "string" then
		return nil
	end
	local f = {}
	for piece in string.gmatch(text .. ";", "([^;]*);") do
		f[#f + 1] = piece
	end
	if #f ~= 6 and #f ~= 7 then
		return nil
	end
	---Reads one base-36 field: nil for an empty field.
	---@param s string
	---@return number|nil
	local function Num(s)
		if s == "" then
			return nil
		end
		return tonumber(s, 36)
	end
	local day = Num(f[1])
	local totalQty = Num(f[5])
	local qtyDay = (#f == 7) and Num(f[7]) or (totalQty and day or nil)
	return {
		day = day,
		lowest = Num(f[2]),
		typical = Num(f[3]),
		longTerm = Num(f[4]),
		totalQty = totalQty,
		listings = Num(f[6]),
		qtyDay = qtyDay,
	}
end

-- The active price series as the market provider names it; nil while the realm or the region is unresolved.
---@return string|nil
local function ActiveSeries()
	local bridge = Agio.MarketProvider
	if bridge and type(bridge.GetActiveSeriesId) == "function" then
		return bridge.GetActiveSeriesId()
	end
	return nil
end

-- The saved map (AgioDB.latestPrices), created when missing. nil while the saved data is not loaded.
---@return table|nil
local function Map()
	local db = Agio.db
	if type(db) ~= "table" then
		return nil
	end
	if type(db.latestPrices) ~= "table" then
		db.latestPrices = { items = {} }
	end
	if type(db.latestPrices.items) ~= "table" then
		db.latestPrices.items = {}
	end
	return db.latestPrices
end

--- The series the map holds (nil when it was never written).
---@return string|nil
function PriceLatest.SeriesOf()
	local map = Map()
	return map and map.series or nil
end

--- The latest record of one item in the active series, or nil when none is known.
---@param key string  item key ("i:<id>")
---@return table|nil
function PriceLatest.Get(key)
	if type(key) ~= "string" then
		return nil
	end
	local series = ActiveSeries()
	if not series then
		return nil
	end
	local map = Map()
	if not map or map.series ~= series then
		return nil
	end
	return PriceLatest.Decode(map.items[key])
end

-- The sorted keys of the map, kept while the set of keys does not change: a new price of a known key keeps the same array. Put and
-- Publish drop it only when a key is added or removed, and Reset always drops it (the browse index reads the keys on every join).
local keysCache = nil ---@type { items: table, series: string, list: string[] }|nil

--- Drops the cached keys when the set of keys changed by a write: hadKey is whether the key held a record before the write.
---@param map table
---@param key string
---@param hadKey boolean
local function KeySetChanged(map, key, hadKey)
	if hadKey ~= (map.items[key] ~= nil) then
		keysCache = nil
	end
end

--- The item keys ("i:<id>") the map holds for the active series, sorted. Empty while the map belongs to another series or is
--- not loaded. Only the keys are read here: the records are read one by one with PriceLatest.Get. The array is shared until
--- a key is added or removed: callers read it and do not change it.
---@return string[]
function PriceLatest.Keys()
	local series = ActiveSeries()
	local map = Map()
	if not series or not map or map.series ~= series then
		return {}
	end
	if keysCache and keysCache.items == map.items and keysCache.series == series then
		return keysCache.list
	end
	local out = {}
	for key in pairs(map.items) do
		if type(key) == "string" then
			out[#out + 1] = key
		end
	end
	table.sort(out)
	keysCache = { items = map.items, series = series, list = out }
	return out
end

--- Writes the latest record of one item of a series, or removes it when rec is nil or empty. The map holds one series: a
--- write for another series is ignored, and an empty map adopts the first series that writes to it.
---@param series string
---@param key string
---@param rec table|nil  { day, lowest, typical, longTerm, totalQty, listings, qtyDay }
---@return boolean written
function PriceLatest.Put(series, key, rec)
	local map = Map()
	if not map or type(series) ~= "string" or type(key) ~= "string" then
		return false
	end
	if map.series == nil then
		map.series = series
	end
	if map.series ~= series then
		return false
	end
	local packed = rec and PriceLatest.Encode(rec) or EMPTY_RECORD
	local hadKey = map.items[key] ~= nil
	if packed == EMPTY_RECORD then
		map.items[key] = nil
	else
		map.items[key] = packed
	end
	KeySetChanged(map, key, hadKey)
	return true
end

--- Publishes what was seen of one item: prices and units are tracked by their own days (day and qtyDay).
--- For prices: the newest day wins, the same day merges, and an older day never replaces them.
--- For units (totalQty, listings, qtyDay): publishing prices only keeps them; publishing totalQty on a newer or equal day
--- replaces all three; an older day never replaces newer units. With day nil nothing is stored.
--- Works with no history addon loaded.
---@param series string
---@param key string
---@param day number|nil  UTC day key of the values
---@param fields table|nil  { lowest, typical, longTerm, totalQty, listings }
---@return boolean published
function PriceLatest.Publish(series, key, day, fields)
	local map = Map()
	if not map or type(series) ~= "string" or type(key) ~= "string" then
		return false
	end
	if map.series == nil then
		map.series = series
	end
	if map.series ~= series then
		return false
	end
	fields = type(fields) == "table" and fields or {}
	local cur = PriceLatest.Decode(map.items[key]) or {}
	local rec = {
		day = cur.day, lowest = cur.lowest, typical = cur.typical, longTerm = cur.longTerm,
		totalQty = cur.totalQty, listings = cur.listings, qtyDay = cur.qtyDay,
	}
	if type(day) == "number" then
		if rec.day == nil or day >= rec.day then
			if day > (rec.day or -1) then
				rec.lowest, rec.typical, rec.longTerm = fields.lowest, fields.typical, fields.longTerm
			else
				rec.lowest = fields.lowest or rec.lowest
				rec.typical = fields.typical or rec.typical
				rec.longTerm = fields.longTerm or rec.longTerm
			end
			rec.day = day
		end
		if type(fields.totalQty) == "number" and fields.totalQty > 0 and (rec.qtyDay == nil or day >= rec.qtyDay) then
			rec.totalQty = fields.totalQty
			rec.listings = fields.listings
			rec.qtyDay = day
		end
	end
	local packed = PriceLatest.Encode(rec)
	local hadKey = map.items[key] ~= nil
	if packed == EMPTY_RECORD then
		map.items[key] = nil
	else
		map.items[key] = packed
	end
	KeySetChanged(map, key, hadKey)
	return true
end

--- The day of the last passive snapshot of one series (the daily scan of every market item), or nil when none ran.
---@param series string
---@return number|nil
function PriceLatest.PassiveDay(series)
	local map = Map()
	if not map or type(map.passive) ~= "table" then
		return nil
	end
	return map.passive[series]
end

--- Stores the day of the last passive snapshot of one series.
---@param series string
---@param day number
function PriceLatest.SetPassiveDay(series, day)
	local map = Map()
	if not map or type(series) ~= "string" then
		return
	end
	if type(map.passive) ~= "table" then
		map.passive = {}
	end
	map.passive[series] = day
end

--- The UTC day of the last completed Full Scan of one series, or nil when none ran.
---@param series string
---@return number|nil
function PriceLatest.FullScanDay(series)
	local map = Map()
	if not map or type(map.fullScan) ~= "table" then
		return nil
	end
	return map.fullScan[series]
end

--- Stores the UTC day of the last completed Full Scan of one series.
---@param series string
---@param day number
function PriceLatest.SetFullScanDay(series, day)
	local map = Map()
	if not map or type(series) ~= "string" or type(day) ~= "number" then
		return
	end
	if type(map.fullScan) ~= "table" then
		map.fullScan = {}
	end
	map.fullScan[series] = day
end

--- The last external desktop-app downloadTime ingested for one series, or nil when none ran.
---@param series string
---@return number|nil
function PriceLatest.ExternalDownloadTime(series)
	local map = Map()
	if not map or type(map.externalDownloadTime) ~= "table" then
		return nil
	end
	return map.externalDownloadTime[series]
end

--- Stores the last external desktop-app downloadTime ingested for one series.
---@param series string
---@param downloadTime number
function PriceLatest.SetExternalDownloadTime(series, downloadTime)
	local map = Map()
	if not map or type(series) ~= "string" or type(downloadTime) ~= "number" then
		return
	end
	if type(map.externalDownloadTime) ~= "table" then
		map.externalDownloadTime = {}
	end
	map.externalDownloadTime[series] = math.floor(downloadTime)
end

--- Empties the map and sets its series: the history addon calls it when it rebuilds the map for a series.
---@param series string
function PriceLatest.Reset(series)
	local map = Map()
	if not map then
		return
	end
	keysCache = nil
	map.series = series
	map.items = {}
end

return PriceLatest
