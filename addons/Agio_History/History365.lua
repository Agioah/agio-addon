local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio_History: the price history of the items that matter to the player (daily and hourly prices per item and
-- series), the
-- NPC prices and the full-scan bookkeeping. It is a load-on-demand addon: Agio.HistoryStore.Ensure loads it when the Auction
-- House or the Accounting window opens, so nothing of it is in memory before that.
--
-- Two tiers (owner decision 2026-12-01). The core keeps the latest price of EVERY item it has seen (Agio.PriceLatest, always
-- the most recent value); this module keeps the HISTORY only of the relevant items (Agio.HistoryStore.IsRelevant: owned
-- stock, the ledger of 90 days, favorites, shopping lists, sniper items, items viewed in the Auction House in 14 days).
-- Retention: hourly points for 7 days, then squashed (averaged) into their day; one daily point per day for 90 days.
--
-- Saved layout (AgioHistoryStore, schema 4 = Codec.SCHEMA):
--   prices[series][itemKey]  one packed string: every daily record of the item ("dayKey:min;mkt;hist[;qty;auc]|...")
--   hourly[series][itemKey]  one packed string: the market price of every hour of the item (hourly points keep no other field)
--   viewed[itemKey]         UTC day of the last browse or selection in the Auction House (relevance for 14 days)
--   meta                    bookkeeping (lastFullScanAt, passiveScanDays)
-- Item names are not stored: the item catalog and the client resolve them. The store holds only the current shape
--
-- Binding (see Bind): the client sets the saved global AFTER this file runs and BEFORE ADDON_LOADED of this addon. So the
-- store is bound at that ADDON_LOADED, and nothing reads, creates or keeps a reference to the global before it. Every read
-- goes to the global, never to a cached table: a table kept from before the bind would be replaced by the client's one.

local History = {}
Agio.History365 = History

local Codec = Agio.HistoryCodec
local Store = Agio.HistoryStore

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("core", {
		chart_today = { es = "Hoy", en = "Today" },
		chart_days_ago = { es = "-%dd", en = "-%dd" },
		chart_label_days_hours = { es = "d-%d %02dh", en = "d-%d %02dh" },
	})
end

local STORE_NAME = "AgioHistoryStore"
local MAX_DAYS = Codec.DAILY_RETENTION_DAYS
-- An item viewed in the Auction House keeps its history for this many days after the view.
local VIEWED_DAYS = 14
local DAILY_WINDOWS = { ["14D"] = 14, ["30D"] = 30, ["60D"] = 60, ["90D"] = 90 }
local LRU_CAPACITY = 128
local PURGE_CHUNK_SIZE = 300
local CHUNK_DELAY_SEC = 0.02
local AH_PAUSE_SEC = 0.25
local PURGE_LOAD_DELAY_SEC = 5

local lruMap = {}
local lruOrder = {}
local purgeRunning = false
local warnedNoSeries = false
-- Hourly readings of the current Auction House session, per series, item and hour (see BufferReading). They reach the
-- store in FlushHourly.
local pendingHourly = {}
-- Whether the saved global is bound (the client loaded this addon's saved data: ADDON_LOADED, see Bind).
local bound = false
local warnedUnbound = false

History.CHANGED_EVENT = Store.CHANGED_EVENT

-- The store is not bound yet (before ADDON_LOADED of this addon): nothing is read or kept. One warning per session.
---@param action string  what was attempted, for the log
local function Unbound(action)
	if not warnedUnbound then
		warnedUnbound = true
		Agio.Log("warn", "history", "store.unbound", "The saved price history is not loaded yet: reads are empty and writes are not kept until ADDON_LOADED", {
			action = action,
		})
	end
end

---@return number
local function NowMs()
	if type(_G.GetTime) == "function" then
		return math.floor(_G.GetTime() * 1000)
	end
	return 0
end

---@return boolean
local function IsAuctionHouseOpen()
	if _G.AuctionHouseFrame and _G.AuctionHouseFrame.IsShown and _G.AuctionHouseFrame:IsShown() then
		return true
	end
	if _G.AgioAHFrame and _G.AgioAHFrame.IsShown and _G.AgioAHFrame:IsShown() then
		return true
	end
	return false
end

--- UTC day key of the daily prices (see Agio.HistoryStore.TodayKey).
---@param nowSec number|nil
---@return number
local function TodayKey(nowSec)
	return Store.TodayKey(nowSec)
end
History.TodayKey = TodayKey

--- UTC hour key of the hourly samples (see Agio.HistoryStore.HourKey).
---@param nowSec number|nil
---@return number
local function HourKey(nowSec)
	return Store.HourKey(nowSec)
end
History.HourKey = HourKey

-- Key of one item in one series for the decoded-records cache.
---@param series string
---@param itemKey string
---@return string
local function CacheKey(series, itemKey)
	return series .. "|" .. itemKey
end

---@param v any
---@return number|nil  the value rounded down when it is a positive number
local function PositiveInt(v)
	if type(v) == "number" and v > 0 then
		return math.floor(v)
	end
	return nil
end

---@param k any
---@return string|nil  the item key, normalized through Agio.ItemKey
local function NormalizeKey(k)
	return Agio.ItemKey and Agio.ItemKey.Normalize(k) or nil
end

-- Series of the active scopes. nil while the realm or the region is unresolved: the caller then records and reads nothing.
-- Logs one warning per session when that happens.
---@param action string  what was attempted, for the log
---@return string|nil
local function ActiveSeries(action)
	local adapter = Agio.MarketProvider
	local series = nil
	if adapter and type(adapter.GetActiveSeriesId) == "function" then
		series = adapter.GetActiveSeriesId()
	end
	if not series and not warnedNoSeries then
		warnedNoSeries = true
		Agio.Log("warn", "history", "series.unresolved",
			"Active price series is unresolved: local prices are not recorded or read until it resolves", { action = action })
	end
	return series
end

-- Whether an item has a stored string in one series of a store field.
---@param db table
---@param field string
---@param series string
---@param key string
---@return boolean
local function HasItem(db, field, series, key)
	local bySeries = db[field][series]
	return type(bySeries) == "table" and bySeries[key] ~= nil
end

-- Publishes what was seen of one item to the core latest map (the newest day wins; see PriceLatest.Publish). It works with
-- or without this addon's store, so every browsed or scanned item keeps its latest price.
---@param series string
---@param key string
---@param dayKey number|nil
---@param mn number|nil
---@param mk number|nil
---@param hi number|nil
---@param qty number|nil
---@param auc number|nil
local function PublishLatest(series, key, dayKey, mn, mk, hi, qty, auc)
	local L = Agio.PriceLatest
	if not L or not series then
		return
	end
	L.Publish(series, key, dayKey, {
		lowest = PositiveInt(mn), typical = PositiveInt(mk), longTerm = PositiveInt(hi),
		totalQty = PositiveInt(qty), listings = PositiveInt(auc),
	})
end

-- Rebuilds the core latest record of one item from its last stored day. Never replaces a newer value.
---@param series string
---@param key string
local function RefreshLatest(series, key)
	local L = Agio.PriceLatest
	if not L then
		return
	end
	local db = History.EnsureDB()
	local recs = Codec.ReadItem(db, "prices", series, key)
	local lastDay = nil
	for d in pairs(recs) do
		if type(d) == "number" and (lastDay == nil or d > lastDay) then
			lastDay = d
		end
	end
	if lastDay then
		local mn, mk, hi, qty, auc = Codec.Unpack(recs[lastDay])
		L.Publish(series, key, lastDay, {
			lowest = mn, typical = mk, longTerm = hi, totalQty = qty, listings = auc,
		})
	end
end

-- Rebuilds the core latest map for one series from the store: the last day of every item. A reset empties
-- the map first (a new series); without it the map is merged with the stored items.
---@param series string
---@param reset boolean
---@return number items  how many item keys were read
local function RebuildLatest(series, reset)
	local db = History.EnsureDB()
	if reset and Agio.PriceLatest then
		Agio.PriceLatest.Reset(series)
	end
	local keys, seen = {}, {}
	---Adds one item key to the rebuild list, once.
	---@param k any
	local function Add(k)
		if type(k) == "string" and not seen[k] then
			seen[k] = true
			keys[#keys + 1] = k
		end
	end
	local bySeries = db.prices[series]
	if type(bySeries) == "table" then
		for k in pairs(bySeries) do
			Add(k)
		end
	end
	for i = 1, #keys do
		RefreshLatest(series, keys[i])
	end
	return #keys
end

--- The store (AgioHistoryStore) with its tables in the current shape, read from the saved global on every call (nothing is
--- cached). Creates the global only after the bind. Before the bind it answers an empty store that keeps nothing, and logs
--- one warning per session (Unbound): no client path asks for it before ADDON_LOADED.
---@return table
function History.EnsureDB()
	if not bound then
		Unbound("db")
		return { prices = {}, hourly = {}, viewed = {}, meta = { schema = Codec.SCHEMA } }
	end
	local db = _G[STORE_NAME]
	if type(db) ~= "table" then
		db = {}
		_G[STORE_NAME] = db
	end
	-- The tables are checked on every call: a store set by a test may lack one.
	if type(db.prices) ~= "table" then db.prices = {} end
	if type(db.hourly) ~= "table" then db.hourly = {} end
	if type(db.viewed) ~= "table" then db.viewed = {} end
	if type(db.meta) ~= "table" then db.meta = {} end
	if db.meta.schema == nil then db.meta.schema = Codec.SCHEMA end
	return db
end

--- Packs one record (see HistoryCodec.lua): base-36 fields, the scan facts appended when given.
History.Pack = Codec.Pack
--- Reads one packed record: lowest, market, longTerm, totalQty, listings (nil for a field it lacks).
History.Unpack = Codec.Unpack

---Buffers the market price of one item for this hour (the hourly point holds the market price only).
---@param series string
---@param key string
---@param marketCopper number|nil
---@param hourKey number|nil  defaults to the client clock hour
local function BufferReading(series, key, marketCopper, hourKey)
	if not bound then
		Unbound("buffer")
		return
	end
	if not Store.IsRelevant(key) then
		return
	end
	local mk = PositiveInt(marketCopper)
	if not mk then
		return
	end
	local hour = hourKey or HourKey()
	local bySeries = pendingHourly[series]
	if not bySeries then
		bySeries = {}
		pendingHourly[series] = bySeries
	end
	local byHour = bySeries[key]
	if not byHour then
		byHour = {}
		bySeries[key] = byHour
	end
	-- The last market price read in the hour is the hour's point.
	byHour[hour] = { mkt = mk }
end

-- Forgets the decoded records of one item (the next read decodes the stored string again).
---@param cacheKey string
local function InvalidateLRU(cacheKey)
	lruMap[cacheKey] = nil
end

-- Keeps a decoded item in the LRU cache (least recently used items go first).
---@param cacheKey string
---@param decoded table
local function TouchLRU(cacheKey, decoded)
	lruMap[cacheKey] = decoded
	for i = #lruOrder, 1, -1 do
		if lruOrder[i] == cacheKey then
			table.remove(lruOrder, i)
			break
		end
	end
	table.insert(lruOrder, 1, cacheKey)
	while #lruOrder > LRU_CAPACITY do
		local evicted = table.remove(lruOrder)
		if evicted then
			lruMap[evicted] = nil
		end
	end
end

--- Records one day of one item. Every item publishes its latest value; only a relevant item stores the day. The day's
--- stored values are kept where the new call gives nil (a scan never erases a stored quantity with nil).
---@param series string
---@param key string
---@param d number  UTC day key
---@param mn number|nil
---@param mk number|nil
---@param hi number|nil
---@param qty number|nil
---@param auc number|nil
local function RecordDay(series, key, d, mn, mk, hi, qty, auc)
	if not Store.IsRelevant(key) then
		PublishLatest(series, key, d, mn, mk, hi, qty, auc)
		return
	end
	local db = History.EnsureDB()
	local recs = Codec.ReadItem(db, "prices", series, key)
	local oMin, oMkt, oHist, oQty, oAuc = Codec.Unpack(recs[d])
	local nMin, nMkt, nHist = PositiveInt(mn) or oMin, PositiveInt(mk) or oMkt, PositiveInt(hi) or oHist
	local nQty, nAuc = PositiveInt(qty) or oQty, PositiveInt(auc) or oAuc
	recs[d] = Codec.Pack(nMin, nMkt, nHist, nQty, nAuc)
	Codec.WriteItem(db, "prices", series, key, recs)
	InvalidateLRU(CacheKey(series, key))
	PublishLatest(series, key, d, nMin, nMkt, nHist, nQty, nAuc)
	-- The reading is also the hour's sample: the hourly buffer keeps the last reading of each hour (see FlushHourly).
	BufferReading(series, key, mk)
end

-- The provider's market price and long-term price to store with a reading of today. A desktop-app row of another day gives
-- none: its price is not today's.
---@param key string
---@return number|nil typical, number|nil longTerm
local function MarketOfToday(key)
	local adapter = Agio.MarketProvider
	local row = adapter and adapter.GetItemPrices and adapter.GetItemPrices(key) or nil
	if not row or (row.fromApp and row.asOfDay ~= TodayKey()) then
		return nil, nil
	end
	return row.typical, row.longTerm
end

--- Records the price of one item from a provider snapshot (the passive daily scan). Nil values keep what the day had.
---@param itemKey string|number|table
---@param minCopper number|nil
---@param marketCopper number|nil
---@param histCopper number|nil
---@param dayKey number|nil
function History.RecordSnapshot(itemKey, minCopper, marketCopper, histCopper, dayKey)
	local key = NormalizeKey(itemKey)
	if not key then
		return
	end
	local series = ActiveSeries("record")
	if not series then
		return
	end
	RecordDay(series, key, dayKey or TodayKey(), minCopper, marketCopper, histCopper, nil, nil)
end

--- Full-scan facts of one item for one day: the lowest unit price of the scan, the units and the listings it counted.
--- A scan never writes market or longTerm to the daily record: those come only from the provider snapshot (RecordSnapshot).
--- For relevant items, when the provider has a market price (or marketCopper is passed), it also buffers the hourly market
--- sample (market-only, schema 4).
---@param itemKey string|number|table
---@param minCopper number|nil
---@param totalQty number|nil
---@param listings number|nil
---@param dayKey number|nil
---@param marketCopper number|nil
---@param hourKey number|nil
---@param houseKey string|nil  the house the scan was taken in, fixed by the caller (a Full Scan fixes it at its start).
---   When given, the caller has already stored the reading in HouseLatest, nothing is routed by the open window, and the
---   scan is written only when this is the player's own house. When nil, the open house decides (RouteReading).
function History.RecordScan(itemKey, minCopper, totalQty, listings, dayKey, marketCopper, hourKey, houseKey)
	local key = NormalizeKey(itemKey)
	if not key then
		return
	end
	if houseKey ~= nil then
		local AH = Agio.AH
		local own = AH and type(AH.PlayerHouseKey) == "function" and AH.PlayerHouseKey() or nil
		if houseKey ~= own then
			return
		end
	elseif Agio.HouseLatest and Agio.HouseLatest.RouteReading(key, minCopper) then
		-- A scan of another house (the neutral one) is not the player's price history: its lowest is its last known price.
		return
	end
	local series = ActiveSeries("record")
	if not series then
		return
	end
	RecordDay(series, key, dayKey or TodayKey(), minCopper, nil, nil, totalQty, listings)
	if Store.IsRelevant(key) then
		local mk = PositiveInt(marketCopper)
		if not mk then
			mk = PositiveInt((MarketOfToday(key)))
		end
		if mk then
			BufferReading(series, key, mk, hourKey)
		end
	end
end

--- Records a live reading of the Auction House browse. Deferred to the next frame so the list keeps rendering at once.
---@param itemKey string|number|table
---@param minCopper number
function History.RecordLiveMin(itemKey, minCopper)
	local key = NormalizeKey(itemKey)
	if not key or type(minCopper) ~= "number" or minCopper <= 0 then
		return
	end
	if Agio.HouseLatest and Agio.HouseLatest.RouteReading(key, minCopper) then
		return
	end
	-- The series is the one active when the reading is taken; the deferred commit keeps it.
	local series = ActiveSeries("record.live")
	if not series then
		return
	end
	---Stores the live reading in the day and the hour it was taken.
	local function Commit()
		local marketCopper, histCopper = MarketOfToday(key)
		RecordDay(series, key, TodayKey(), minCopper, marketCopper, histCopper, nil, nil)
	end
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(0, function()
			Agio.SafeCall("history", "record.live", Commit)
		end)
	else
		Commit()
	end
end

--- Marks an item as viewed in the Auction House today (browsed or selected): it stays relevant for 14 days, so its history
--- is kept and written.
---@param itemKey string|number|table
---@param dayKey number|nil  defaults to today
---@return boolean
function History.MarkViewed(itemKey, dayKey)
	local key = NormalizeKey(itemKey)
	if not key then
		return false
	end
	local db = History.EnsureDB()
	local d = dayKey or TodayKey()
	if db.viewed[key] ~= d then
		db.viewed[key] = d
	end
	Store.MarkRelevant(key)
	return true
end

--- Buffers the market price of one item for the current hour until FlushHourly stores it (the hourly point holds the market
--- price only, owner decision 2026-12-01).
---@param itemKey string|number|table
---@param marketCopper number|nil
---@param hourKey number|nil  defaults to the client clock hour
function History.BufferHourly(itemKey, marketCopper, hourKey)
	local key = NormalizeKey(itemKey)
	if not key then
		return
	end
	local series = ActiveSeries("buffer")
	if not series then
		return
	end
	BufferReading(series, key, marketCopper, hourKey)
end

-- Applies the retention to one item of one series: hourly records older than 7 days are squashed (averaged) into their
-- day, daily records older than 90 days are dropped. Returns the number of records changed.
---@param db table
---@param series string
---@param itemKey string
---@param today number
---@param hour number
---@return number
local function RetainItem(db, series, itemKey, today, hour)
	local daily = Codec.ReadItem(db, "prices", series, itemKey)
	local hourly = Codec.ReadItem(db, "hourly", series, itemKey)
	local stats = Codec.Retain(daily, hourly, today, hour)
	local changed = stats.squashedHours + stats.purgedDays
	if changed == 0 then
		return 0
	end
	Codec.WriteItem(db, "prices", series, itemKey, daily)
	Codec.WriteItem(db, "hourly", series, itemKey, hourly)
	InvalidateLRU(CacheKey(series, itemKey))
	RefreshLatest(series, itemKey)
	return changed
end

--- Stores the buffered hourly samples, one packed string per item and series. A stored hour is updated only by a reading of
--- that same hour. Every touched item is then retained: its hours older than 7 days are squashed into their day (nothing is
--- deleted). Runs at the end of every Full Scan, on AUCTION_HOUSE_CLOSED and on PLAYER_LOGOUT, and emits CHANGED_EVENT so
--- open charts reload.
---@param nowDay number|nil
---@param nowHour number|nil
---@return table  { items, hours, squashed }
function History.FlushHourly(nowDay, nowHour)
	if next(pendingHourly) == nil then
		Agio.Log("debug", "history", "hourly.flush", "No hourly point to store", { items = 0 })
		return { items = 0, hours = 0, squashed = 0 }
	end
	local t0 = NowMs()
	local db = History.EnsureDB()
	local today, hour = nowDay or TodayKey(), nowHour or HourKey()
	local items, hours, squashed, seriesCount = 0, 0, 0, 0
	for series, bySeries in pairs(pendingHourly) do
		seriesCount = seriesCount + 1
		for itemKey, byHour in pairs(bySeries) do
			local recs = Codec.ReadItem(db, "hourly", series, itemKey)
			for hourKey, reading in pairs(byHour) do
				local mk = reading.mkt or Codec.UnpackMarket(recs[hourKey])
				local text = Codec.PackMarket(mk)
				if text then
					recs[hourKey] = text
					hours = hours + 1
				end
			end
			Codec.WriteItem(db, "hourly", series, itemKey, recs)
			InvalidateLRU(CacheKey(series, itemKey))
			squashed = squashed + RetainItem(db, series, itemKey, today, hour)
			items = items + 1
		end
	end
	pendingHourly = {}
	Agio.Log("info", "history", "hourly.flush", "Hourly price samples stored", {
		series = seriesCount,
		items = items,
		hours = hours,
		squashed = squashed,
	}, math.max(0, NowMs() - t0))
	if items > 0 and Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit(History.CHANGED_EVENT, items)
	end
	return { items = items, hours = hours, squashed = squashed }
end

-- The daily records of one item as sorted rows, decoded through the LRU cache.
---@param series string
---@param itemKey string
---@return table[]
local function DecodeItemDays(series, itemKey)
	local cacheKey = CacheKey(series, itemKey)
	if lruMap[cacheKey] then
		return lruMap[cacheKey]
	end
	local db = History.EnsureDB()
	local recs = Codec.ReadItem(db, "prices", series, itemKey)
	local decoded = {}
	for dayKey, packed in pairs(recs) do
		local minB, mkt, hist, qty, auctions = Codec.Unpack(packed)
		decoded[#decoded + 1] = {
			day = dayKey,
			lowest = minB,
			typical = mkt,
			longTerm = hist,
			totalQty = qty,
			listings = auctions,
		}
	end
	table.sort(decoded, function(a, b) return a.day < b.day end)
	TouchLRU(cacheKey, decoded)
	return decoded
end

-- The hourly points of one item as sorted rows: { hour, market }.
---@param series string
---@param itemKey string
---@return table[]
local function DecodeItemHours(series, itemKey)
	local db = History.EnsureDB()
	local recs = Codec.ReadItem(db, "hourly", series, itemKey)
	local out = {}
	for hour, packed in pairs(recs) do
		local mk = Codec.UnpackMarket(packed)
		if mk then
			out[#out + 1] = { hour = hour, typical = mk }
		end
	end
	table.sort(out, function(a, b) return a.hour < b.hour end)
	return out
end

--- Chart points of one item. "1D" (24 hourly slots) and "7D" (28 six-hour buckets) are built by PriceEngine.BuildHourlySeries,
--- the same code the pricebook fallback uses, so both paths give the same shape: an hour with a stored sample keeps its market
--- price as the typical value, and the pricebook fills its lowest. "14D" to "90D" are one point per stored day: each field as
--- stored, nil when the record has none. Only real readings: an hour or a day with no sample takes the point of `fill` (the
--- pricebook history, see PriceEngine.GetSeries), and a stored sample always wins over a fill point. Any other range gives {}.
--- Each point carries `at` (its hour or day key); a slot with no reading is a gap (no lowest or typical).
---@param itemKey string|number|table
---@param range string  "1D" | "7D" | "14D" | "30D" | "60D" | "90D"
---@param nowDay number|nil   UTC day key for the daily ranges
---@param nowHour number|nil  UTC hour key for the hourly ranges (defaults to the client clock)
---@param fill table[]|nil        pricebook history points { at, lowest, typical } in the unit of the range
---@param importFill table[]|nil  optional imported points filling only empty fields (lowestFrom / typicalFrom)
---@param importFrom string|nil   name of the import addon filling empty fields
---@return table[]
function History.GetSeries(itemKey, range, nowDay, nowHour, fill, importFill, importFrom)
	local db = History.EnsureDB()
	local key = NormalizeKey(itemKey)
	if not key then
		return {}
	end
	local series = ActiveSeries("series")
	if not series then
		return {}
	end
	if range == "1D" or range == "7D" then
		local own = {}
		for _, pt in ipairs(DecodeItemHours(series, key)) do
			own[pt.hour] = pt.typical
		end
		return Agio.PriceEngine.BuildHourlySeries(own, fill, range, nowHour, importFill, importFrom)
	end
	local window = DAILY_WINDOWS[range]
	if not window then
		return {}
	end
	local today = nowDay or TodayKey()
	local cutoff = today - window
	local byDay = {}
	for _, pt in ipairs(DecodeItemDays(series, key)) do
		if pt.day >= cutoff and (pt.lowest or pt.typical or pt.longTerm) then
			byDay[pt.day] = { lowest = pt.lowest, typical = pt.typical, longTerm = pt.longTerm }
		end
	end
	-- The pricebook history fills each empty field of a day; a value of the player's own samples is never replaced.
	for _, pt in ipairs(fill or {}) do
		if pt.at >= cutoff and pt.at <= today then
			local cell = byDay[pt.at]
			if cell == nil then
				byDay[pt.at] = { lowest = pt.lowest, typical = pt.typical }
			else
				cell.lowest = cell.lowest or pt.lowest
				cell.typical = cell.typical or pt.typical
			end
		end
	end
	-- Imported points fill only fields that remain empty after own samples and pricebook history.
	if importFill and #importFill > 0 then
		for _, pt in ipairs(importFill) do
			if pt.at >= cutoff and pt.at <= today then
				local cell = byDay[pt.at]
				if cell == nil then
					cell = {}
					byDay[pt.at] = cell
				end
				if cell.lowest == nil and pt.lowest ~= nil then
					cell.lowest = pt.lowest
					cell.lowestFrom = importFrom
				end
				if cell.typical == nil and pt.typical ~= nil then
					cell.typical = pt.typical
					cell.typicalFrom = importFrom
				end
			end
		end
	end
	local days = {}
	for day in pairs(byDay) do
		days[#days + 1] = day
	end
	table.sort(days)
	local out = {}
	for _, day in ipairs(days) do
		local delta = today - day
		local label = (delta == 0) and Agio.Strings.T("core", "chart_today")
			or string.format(Agio.Strings.T("core", "chart_days_ago"), delta)
		local value = byDay[day]
		out[#out + 1] = {
			at = day,
			label = label,
			lowest = value.lowest,
			typical = value.typical,
			lowestFrom = value.lowestFrom,
			typicalFrom = value.typicalFrom,
			longTerm = value.longTerm,
		}
	end
	return out
end

-- Drops the history of one item of one series (it is no longer relevant). The latest price stays in the core.
---@param db table
---@param series string
---@param itemKey string
local function DropItem(db, series, itemKey)
	Codec.WriteItem(db, "prices", series, itemKey, {})
	Codec.WriteItem(db, "hourly", series, itemKey, {})
	InvalidateLRU(CacheKey(series, itemKey))
end

-- Forgets the viewed marks older than VIEWED_DAYS. Returns how many were removed.
---@param db table
---@param today number
---@return number
local function PruneViewed(db, today)
	local removed = 0
	for key, day in pairs(db.viewed) do
		if type(day) ~= "number" or today - day >= VIEWED_DAYS then
			db.viewed[key] = nil
			removed = removed + 1
		end
	end
	return removed
end

--- Applies the retention to every item: the hourly records older than 7 days are squashed into their day, the daily records
--- older than 90 days are dropped (Codec.Retain), and the history of an item that is no longer relevant (not owned, no
--- ledger movement, not a favorite or a list item, not viewed in 14 days) is dropped. The relevance is read from fresh
--- sources. Runs chunked (300 items per frame) when the client timer exists, and pauses while the Auction House is open.
--- Logs the counts and the duration.
---@param nowDay number|nil
---@param forceSync boolean|nil  runs every item now
---@param nowHour number|nil
---@return number  the records changed when run synchronously, 0 when chunked
function History.PurgeOld(nowDay, forceSync, nowHour)
	local db = History.EnsureDB()
	local today = nowDay or TodayKey()
	local hour = nowHour or HourKey()
	Store.InvalidateRelevance()

	-- One item of one series: returns the records changed (squashed hours and purged days) and 1 when it was dropped.
	---@param entry table  { series, itemKey }
	---@return number, number
	local function PurgeOneItem(entry)
		local series, itemKey = entry[1], entry[2]
		if not Store.IsRelevant(itemKey) then
			if HasItem(db, "prices", series, itemKey) or HasItem(db, "hourly", series, itemKey) then
				DropItem(db, series, itemKey)
				return 0, 1
			end
			return 0, 0
		end
		return RetainItem(db, series, itemKey, today, hour), 0
	end

	-- Every item of every series with a daily or an hourly string.
	local keys, seen = {}, {}
	for _, field in ipairs({ "prices", "hourly" }) do
		for series, bySeries in pairs(db[field]) do
			if type(bySeries) == "table" then
				for itemKey in pairs(bySeries) do
					local id = CacheKey(series, itemKey)
					if not seen[id] then
						seen[id] = true
						keys[#keys + 1] = { series, itemKey }
					end
				end
			end
		end
	end

	if not (_G.C_Timer and _G.C_Timer.After) or forceSync == true then
		local t0 = NowMs()
		local removed, dropped = 0, 0
		for i = 1, #keys do
			local changed, gone = PurgeOneItem(keys[i])
			removed, dropped = removed + changed, dropped + gone
		end
		local viewed = PruneViewed(db, today)
		if removed > 0 or dropped > 0 then
			lruMap = {}
			lruOrder = {}
		end
		Agio.Log("info", "history", "purge.done", "Expired history squashed or dropped", {
			removed = removed, dropped = dropped, viewedPruned = viewed, items = #keys, chunks = 1,
		}, math.max(0, NowMs() - t0))
		return removed
	end

	if purgeRunning or #keys == 0 then
		return 0
	end
	purgeRunning = true
	local idx, removed, dropped, chunks = 1, 0, 0, 0
	local t0 = NowMs()

	---Runs one frame of the chunked purge (pauses while the Auction House is open) and schedules the next one.
	local function Step()
		if IsAuctionHouseOpen() then
			_G.C_Timer.After(AH_PAUSE_SEC, function()
				Agio.SafeCall("history", "purge.chunk", Step)
			end)
			return
		end
		chunks = chunks + 1
		local limit = math.min(#keys, idx + PURGE_CHUNK_SIZE - 1)
		for i = idx, limit do
			local changed, gone = PurgeOneItem(keys[i])
			removed, dropped = removed + changed, dropped + gone
		end
		idx = limit + 1
		if idx <= #keys then
			_G.C_Timer.After(CHUNK_DELAY_SEC, function()
				Agio.SafeCall("history", "purge.chunk", Step)
			end)
			return
		end
		purgeRunning = false
		local viewed = PruneViewed(db, today)
		if removed > 0 or dropped > 0 then
			lruMap = {}
			lruOrder = {}
		end
		Agio.Log("info", "history", "purge.done", "Expired history squashed or dropped", {
			removed = removed, dropped = dropped, viewedPruned = viewed, items = #keys, chunks = chunks,
		}, math.max(0, NowMs() - t0))
	end

	_G.C_Timer.After(CHUNK_DELAY_SEC, function()
		Agio.SafeCall("history", "purge.chunk", Step)
	end)
	return 0
end

--- The packed records of one item of one series and kind, decoded to a table of key -> packed record (for tests and
--- diagnostics). field is "prices" (daily) or "hourly".
---@param field string
---@param series string
---@param itemKey string
---@return table
function History.ReadRecords(field, series, itemKey)
	return Codec.ReadItem(History.EnsureDB(), field, series, itemKey)
end

--- Clears the in-memory state (decoded caches, buffered readings, the once-per-session warnings). The offline
--- tests use it; the game never does.
function History.ResetLRU()
	lruMap = {}
	lruOrder = {}
	pendingHourly = {}
	purgeRunning = false
	warnedNoSeries = false
end

-- Relevance source of the history addon: the items viewed in the Auction House in the last 14 days.
Store.RegisterRelevance("viewed", function(add)
	local db = History.EnsureDB()
	local today = TodayKey()
	for key, day in pairs(db.viewed) do
		if type(day) == "number" and today - day < VIEWED_DAYS then
			add(key)
		end
	end
end)

--- Whether the saved store is bound: the client has loaded this addon's saved data (ADDON_LOADED ran, see Bind).
---@return boolean
function History.IsBound()
	return bound
end

--- Binds the store to the saved global the client has set: the saved table of the account, or a new one when it has none.
--- Only the ADDON_LOADED listener below calls it, once. What was cached before the bind is dropped (the decoded records,
--- the buffered readings) and the relevance set is rebuilt from the bound store.
local function Bind()
	if bound then
		return
	end
	if type(_G[STORE_NAME]) ~= "table" then
		_G[STORE_NAME] = {}
	end
	bound = true
	lruMap = {}
	lruOrder = {}
	pendingHourly = {}
	Store.InvalidateRelevance()
end

--- Loads the store for this session: rebuilds the core latest map when it does not hold the active series, and schedules
--- the retention purge after the login work. Runs once, right after Bind, at ADDON_LOADED of this addon.
local function Load()
	local db = History.EnsureDB()
	local L = Agio.PriceLatest
	local series = ActiveSeries("load")
	if series and L and L.SeriesOf() ~= series then
		local items = RebuildLatest(series, true)
		Agio.Log("info", "history", "latest.rebuilt", "Latest prices rebuilt from the store", { series = series, items = items })
	end
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(PURGE_LOAD_DELAY_SEC, function()
			Agio.SafeCall("history", "purge.load", History.PurgeOld)
		end)
	end
	Agio.Log("info", "history", "store.ready", "Price history store ready", {
		series = series,
	})
end

-- Hourly samples reach the store at the end of a Full Scan, when the player leaves the Auction House, or at logout. Leaving
-- the Auction House also applies the retention (chunked), so the history never grows past its window.
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
		History.FlushHourly()
		History.PurgeOld()
	end)
	Agio.Events.RegisterWoWEvent("PLAYER_LOGOUT", function()
		History.FlushHourly()
	end)
	-- The client sets this addon's saved globals after its files run and before this event: the store is bound here, then
	-- loaded. Once per session; another addon's ADDON_LOADED is not this one's.
	Agio.Events.RegisterWoWEvent("ADDON_LOADED", function(_, addonName)
		if addonName ~= Store.ADDON_NAME or bound then
			return
		end
		Bind()
		Load()
	end)
end
