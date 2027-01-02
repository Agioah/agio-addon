local Agio = _G.Agio or {}
_G.Agio = Agio

-- The single price entry point (see docs/spec/02-HISTORY365-*.md). Every value it returns is real data:
-- a local scan or a stored record, the Agio Sync pricebook, or the Agio Sync pricebook history on request. Nothing is estimated.

local PriceEngine = {}
Agio.PriceEngine = PriceEngine

-- A stored day older than this feeds neither lowest nor market.
local LOCAL_MAX_AGE_DAYS = 14

-- The Agio Sync pricebook is reached only through ProviderAdapter, ReadProvider and ReadProviderStats.
-- The adapter is the single place that names the concrete adapter module.
---@return table|nil
local function ProviderAdapter()
	return Agio.MarketProvider
end

-- The Agio Sync presence (IsPresent, State) is read only through Agio.Sync (Core/Sync.lua).
---@return table|nil
local function SyncCore()
	return Agio.Sync
end

---@param itemKey string
---@param exact boolean|nil  when true, a variant returns only its own row
---@return table|nil { lowest, typical, longTerm, salesPerDay, source }
local function ReadProvider(itemKey, exact)
	local adapter = ProviderAdapter()
	if not adapter or type(adapter.GetItemPrices) ~= "function" then
		return nil
	end
	return adapter.GetItemPrices(itemKey, exact)
end

local function HasSuffix(key)
	return type(key) == "string" and key:match("^i:%d+:%-?%d+$") ~= nil
end

-- The decoded pricebook history of an item ({ hourly, daily }, ascending by key), or nil. Read through the adapter only.
---@param itemKey string
---@param once boolean|nil  the points are not kept in memory
---@return table|nil
local function ReadHistory(itemKey, once)
	local adapter = ProviderAdapter()
	if not adapter or type(adapter.GetHistoryPoints) ~= "function" then
		return nil
	end
	return adapter.GetHistoryPoints(itemKey, once)
end

---@return table|nil { rows, downloadTime }
local function ReadProviderStats()
	local adapter = ProviderAdapter()
	if not adapter or type(adapter.GetStats) ~= "function" then
		return nil
	end
	return adapter.GetStats()
end

-- Visible texts of the engine (es and en, see Agio/Core/Strings.lua). Falls back to English when the registry
-- is not loaded yet.
local function Text(key, fallback)
	if Agio.Strings and Agio.Strings.T then
		return Agio.Strings.T("core", key)
	end
	return fallback
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("core", {
		chart_today = { es = "Hoy", en = "Today" },
		chart_days_ago = { es = "-%dd", en = "-%dd" },
		chart_label_days_hours = { es = "d-%d %02dh", en = "d-%d %02dh" },
	})
end

local function NormalizeKey(k)
	return Agio.ItemKey and Agio.ItemKey.Normalize(k) or nil
end

local function ExtractItemId(itemKey)
	return Agio.ItemKey and Agio.ItemKey.ToID(itemKey) or nil
end

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	if type(_G.GetServerTime) == "function" then
		return _G.GetServerTime()
	end
	return 0
end

local function ImportsActive()
	local imp = Agio.Imports
	return imp ~= nil and type(imp.IsActive) == "function" and imp.IsActive() == true
end

-- The imported price of an item in a house (Agio.Imports.Get) without the fields older than LOCAL_MAX_AGE_DAYS, or nil.
---@param houseKey string|nil
---@param itemKey string
---@return table|nil
local function ReadImport(houseKey, itemKey)
	if not houseKey or not ImportsActive() then
		return nil
	end
	local row = Agio.Imports.Get(houseKey, itemKey)
	if not row then
		return nil
	end
	local oldest = NowSec() - (LOCAL_MAX_AGE_DAYS + 1) * 86400
	if row.lowestAt and row.lowestAt <= oldest then
		row.lowest, row.lowestAt, row.lowestFrom, row.quantity, row.houseUncertain = nil, nil, nil, nil, nil
	end
	if row.medianAt and row.medianAt <= oldest then
		row.median, row.medianAt, row.medianFrom = nil, nil, nil
	end
	return (row.lowest or row.median) and row or nil
end

-- The age of an imported lowest: exact, or only its days when the addon keeps no time (houseUncertain: Auctionator).
---@param row table  ReadImport
---@param today number
---@return number|nil ageSec
---@return number|nil ageDays
local function ImportedLowestAge(row, today)
	if row.houseUncertain then
		return nil, math.max(0, today - math.floor(row.lowestAt / 86400))
	end
	local ageSec = math.max(0, NowSec() - row.lowestAt)
	return ageSec, math.floor(ageSec / 86400)
end

-- Whole days between now and a Unix time (nil when the time is unknown).
local function AgeDaysSince(unixSec)
	local t = tonumber(unixSec)
	if not t or t <= 0 then
		return nil
	end
	return math.max(0, math.floor((NowSec() - t) / 86400))
end

-- Seconds between now and a Unix time (nil when the time is unknown): the exact age of a scan, to the second.
local function AgeSecSince(unixSec)
	local t = tonumber(unixSec)
	if not t or t <= 0 then
		return nil
	end
	return math.max(0, NowSec() - t)
end

-- Seconds of a whole-day age (day precision): nil under one day, where a day key says nothing about the hours.
local function SecOfDays(days)
	local d = tonumber(days)
	if d and d >= 1 then
		return d * 86400
	end
	return nil
end

local function Positive(v)
	local n = tonumber(v)
	if n and n > 0 then
		return n
	end
	return nil
end

local function ReadVendorSell(itemId)
	if not itemId then
		return nil
	end
	-- The item catalog holds the sell price of every item it stores (0 means the NPC does not buy it).
	local catalog = Agio.ItemCatalog
	local stored = catalog and catalog.Get and catalog.Get(itemId)
	if stored then
		return (stored.sellPrice or 0) > 0 and stored.sellPrice or nil
	end
	if not Agio.Client.Has("GetItemInfo") then
		return nil
	end
	local ok, sellPrice = Agio.SafeCall("price", "vendor.lookup", function()
		return select(11, Agio.Client.GetItemInfo(itemId))
	end)
	if ok and type(sellPrice) == "number" and sellPrice > 0 then
		return sellPrice
	end
	return nil
end

-- NPC sell and buy prices (copper) of an item; nil when unknown. The sell price is the client's item data (ReadVendorSell).
---@param itemId number|nil
---@return number|nil sell, number|nil buy
local function VendorPrices(itemId)
	local sell = ReadVendorSell(itemId)
	-- Only an item an NPC really sells has a buy price (the vendor list is the only source of it).
	local buy = (Agio.VendorItems and itemId) and Agio.VendorItems.GetBuyPrice(itemId) or nil
	return sell, buy
end

-- The newest point of one field in the pricebook history: the hourly points first, then the daily ones, within
-- LOCAL_MAX_AGE_DAYS of today.
---@class AgioPriceHistoryPoint
---@field value number the value of the field
---@field at number unix seconds of the point's hour or day start
---@field exact boolean true for an hourly point
---@field ageDays number age of the point in days (0 at least)

---@param history table|nil  { hourly, daily } (see ReadHistory)
---@param field string  "lowest" | "typical"
---@param today number
---@return AgioPriceHistoryPoint|nil point
local function HistoryNewest(history, field, today)
	if not history then
		return nil
	end
	---@param list table[]
	---@param isHourly boolean
	---@return AgioPriceHistoryPoint|nil
	local function Newest(list, isHourly)
		for i = #list, 1, -1 do
			local p = list[i]
			local day = isHourly and math.floor(p.key / 24) or p.key
			local age = today - day
			if p[field] and age <= LOCAL_MAX_AGE_DAYS then
				return {
					value = p[field],
					at = isHourly and p.key * 3600 or p.key * 86400,
					exact = isHourly,
					ageDays = math.max(0, age),
				}
			end
		end
		return nil
	end
	return Newest(history.hourly, true) or Newest(history.daily, false)
end

-- The value and age in days of the newest point of one field (see HistoryNewest), or nil.
---@param history table|nil
---@param field string
---@param today number
---@return number|nil value
---@return number|nil ageDays
local function HistoryValue(history, field, today)
	local point = HistoryNewest(history, field, today)
	if point then
		return point.value, point.ageDays
	end
	return nil, nil
end

-- The pricebook row as a lowest candidate: exact at its asOfHour, else at the start of its day (asOfDay, or the
-- pricebook's as_of_date), else at the time the pricebook was synced (downloadAt, a day-precision age).
---@param provider table  the row (ReadProvider)
---@param downloadAt number|nil  unix seconds of the pricebook sync
---@param providerAge number|nil  whole days since that sync
---@param today number
---@return table { copper, at, ageSec, ageDays, source }
local function ProviderLowest(provider, downloadAt, providerAge, today)
	if provider.asOfHour then
		local at = provider.asOfHour * 3600
		return { copper = provider.lowest, at = at, ageSec = AgeSecSince(at), ageDays = AgeDaysSince(at), source = "provider" }
	end
	if provider.asOfDay then
		local ageDays = math.max(0, today - provider.asOfDay)
		return {
			copper = provider.lowest,
			at = provider.asOfDay * 86400,
			ageSec = SecOfDays(ageDays),
			ageDays = ageDays,
			source = "provider",
		}
	end
	return { copper = provider.lowest, at = downloadAt, ageSec = nil, ageDays = providerAge, source = "provider" }
end

-- The newest candidate: a later `at` wins; on a tie the earlier candidate wins (the order of the list is the priority).
---@param cands table[]
---@return table|nil
local function NewestOf(cands)
	local best = nil
	for i = 1, #cands do
		local c = cands[i]
		if best == nil or (c.at or 0) > (best.at or 0) then
			best = c
		end
	end
	return best
end

-- Today's UTC day key (the history clock when the core is loaded, else the server clock).
---@return number
local function TodayKey()
	if Agio.HistoryStore and Agio.HistoryStore.TodayKey then
		return Agio.HistoryStore.TodayKey()
	end
	return math.floor(NowSec() / 86400)
end

-- Current UTC hour key (the history clock when the core is loaded, else the server clock).
---@return number
local function HourKey()
	if Agio.HistoryStore and Agio.HistoryStore.HourKey then
		return Agio.HistoryStore.HourKey()
	end
	return math.floor(NowSec() / 3600)
end

-- Units sold per day of an item: the provider's salesPerDay. nil when the provider has no value. The source is "provider".
---@param key string
---@param row table|nil the provider's row of the item, when the caller has read it
---@return table|nil { salesPerDay, soldPerHour, source }
local function DemandRecord(key, row)
	local provider = row or ReadProvider(key)
	local sold = provider and Positive(provider.salesPerDay)
	if sold then
		return { salesPerDay = sold, soldPerHour = sold / 24, source = "provider" }
	end
	return nil
end

-- Every demand text of the addon is written here: units per day ("/d") and per hour ("/h"). Consumers call the formatters
-- below and never build the suffix themselves.
local DEMAND_DAY_UNIT = "/d"
local DEMAND_HOUR_UNIT = "/h"
local DEMAND_SEPARATOR = " · "
local DEMAND_EMPTY = "—"

-- A rate with the precision its size needs: whole numbers from 10, one decimal from 1, two below.
---@param val number
---@return string
local function FormatRate(val)
	if val >= 10 then
		return tostring(math.floor(val + 0.5))
	end
	if val >= 1 then
		return string.format("%.1f", val)
	end
	return string.format("%.2f", val)
end

---@param perDay number|nil
---@return string
local function DailyText(perDay)
	if type(perDay) ~= "number" or perDay <= 0 then
		return DEMAND_EMPTY
	end
	return FormatRate(perDay) .. DEMAND_DAY_UNIT
end

---@param perHour number|nil
---@return string
local function HourlyText(perHour)
	if type(perHour) ~= "number" or perHour <= 0 then
		return DEMAND_EMPTY
	end
	return FormatRate(perHour) .. DEMAND_HOUR_UNIT
end

--- Age in days of the provider's data (nil when the provider has no download time).
---@return number|nil
function PriceEngine.ProviderAgeDays()
	local stats = ReadProviderStats()
	return AgeDaysSince(stats and stats.downloadTime)
end

-- Age in whole days of the provider row of an item (nil when unknown). A desktop-app row (fromApp) with a date is aged by
-- that date: asOfHour, else asOfDay. Any other row is aged by the Agio Sync sync (ProviderAgeDays).
---@param provider table|nil
---@param today number
---@return number|nil
local function ProviderRowAgeDays(provider, today)
	if provider and (provider.fromApp or provider.fromWeb) then
		if provider.asOfHour then
			return AgeDaysSince(provider.asOfHour * 3600)
		end
		if provider.asOfDay then
			return math.max(0, today - provider.asOfDay)
		end
	end
	return PriceEngine.ProviderAgeDays()
end

--- Localized source label for a price provenance tag (currently "web_prices" -> "Descarga web" / "Web download").
---@param source string|nil
---@return string|nil
function PriceEngine.SourceLabel(source)
	if source == "web_prices" and Agio.WebPrices and type(Agio.WebPrices.SourceLabel) == "function" then
		return Agio.WebPrices.SourceLabel()
	end
	return nil
end

--- Whether each real data source can be used right now. `typical` is true when the provider or the pricebook history
--- is present; `demand` and `longTerm` come from the provider only (the history holds neither).
--- `pricebookHistory` is true when the history on request holds at least one item of the active series.
---@return table { provider, providerAgeDays, pricebookHistory, typical, demand, longTerm }
function PriceEngine.GetAvailability()
	local stats = ReadProviderStats()
	local provider = stats ~= nil and (tonumber(stats.rows) or 0) > 0
	local adapter = ProviderAdapter()
	local history = adapter ~= nil and type(adapter.HasHistory) == "function" and adapter.HasHistory() or false
	local webHistory = adapter ~= nil and type(adapter.HasWebHistory) == "function" and adapter.HasWebHistory() or false
	return {
		provider = provider,
		providerSource = provider and (stats and stats.source or "provider") or nil,
		providerAgeDays = provider and PriceEngine.ProviderAgeDays() or nil,
		pricebookHistory = history,
		historySource = webHistory and "web_prices" or (history and "provider" or nil),
		typical = provider or history,
		demand = provider,
		longTerm = provider,
	}
end

--- Reads a named dataset from Agio Sync's pricebook_extras.lua, whether or not the app runs now.
---@param key string
---@return table|nil
function PriceEngine.GetExtraDataset(key)
	local adapter = ProviderAdapter()
	if not adapter or type(adapter.GetExtraDataset) ~= "function" then
		return nil
	end
	return adapter.GetExtraDataset(key)
end

--- Every item ID of the BiS list: the shipped level 55-60 list (Data/BisShort.lua) joined with the Agio Sync `bis_leveling`
--- dataset when Agio Sync wrote one, each ID once, sorted. nil when both are empty. Read-only.
---@return integer[]|nil
function PriceEngine.GetBisLevelingItemIds()
	local adapter = ProviderAdapter()
	if not adapter or type(adapter.GetBisLevelingItemIds) ~= "function" then
		return nil
	end
	return adapter.GetBisLevelingItemIds()
end

--- Classes of the BiS list with their item IDs (the shipped classes joined with the Agio Sync ones), or nil when neither
--- has class metadata. Read-only.
---@return table[]|nil
function PriceEngine.GetBisLevelingClasses()
	local adapter = ProviderAdapter()
	if not adapter or type(adapter.GetBisLevelingClasses) ~= "function" then
		return nil
	end
	return adapter.GetBisLevelingClasses()
end

--- Item IDs of the BiS classes not explicitly disabled in `denyMap` (token -> false), sorted; nil when there are no classes.
---@param denyMap table|nil
---@return integer[]|nil
function PriceEngine.GetBisLevelingItemIdsForClasses(denyMap)
	local adapter = ProviderAdapter()
	if not adapter or type(adapter.GetBisLevelingItemIdsForClasses) ~= "function" then
		return nil
	end
	return adapter.GetBisLevelingItemIdsForClasses(denyMap)
end

--- True when Agio Sync published the BiS list. The BiS category is named "BiS Leveling" then, and "BiS nivel 55-60" otherwise.
---@return boolean
function PriceEngine.HasBisSyncList()
	local adapter = ProviderAdapter()
	if not adapter or type(adapter.HasBisSyncList) ~= "function" then
		return false
	end
	return adapter.HasBisSyncList() == true
end

--- Whether selling `qty` units to an NPC pays more than listing them on the auction house at `unitPrice`, once the
--- auction cut (Money.PostingNet) and the deposit of the posting are taken off. netAuction is negative when the deposit is
--- more than the sale leaves. nil when either price is unknown.
---@param itemKey string|number
---@param unitPrice number  the auction price per unit
---@param qty number|nil
---@param deposit number|nil  the deposit of that posting in copper; nil when the client does not tell it
---@return table|nil { vendorTotal, netAuction, gain, vendorWins }
function PriceEngine.VendorVsAuction(itemKey, unitPrice, qty, deposit)
	local pe = PriceEngine.GetPrice(itemKey)
	local vendorUnit = pe and tonumber(pe.vendorSell) or 0
	local unit = math.floor(tonumber(unitPrice) or 0)
	if vendorUnit <= 0 or unit <= 0 then
		return nil
	end
	local n = math.max(1, math.floor(tonumber(qty) or 1))
	local vendorTotal = vendorUnit * n
	local netAuction = Agio.Money.PostingNet(unit, n) - math.max(0, math.floor(tonumber(deposit) or 0))
	return {
		vendorTotal = vendorTotal,
		netAuction = netAuction,
		gain = vendorTotal - netAuction,
		vendorWins = vendorTotal > netAuction,
	}
end

local GetHouseQuoteInternal -- defined below, with the house quotes

--- Every price field with its provenance. Only the player's own house is read here: a reading of another house (the
--- neutral one, or the other faction) never feeds a field.
--- lowest is the newest of its candidates, each with the unix time of its value (a tie goes to the earlier one):
---   the own house quote (GetHouseQuote): the player's last reading, the own daily record, the
---     houses file row; a reading or a record older than LOCAL_MAX_AGE_DAYS feeds nothing (a file row does not expire);
---   the active pricebook row: exact at its asOfHour, else at its day (see ProviderLowest);
---   the local record of the last 14 days, only when the own house is unknown;
---   the pricebook history (<= 14 days).
---   When none of those exist, the own house quote may supply an imported lowest (source "import", <= 14 days).
---   market:     provider, local today, local record (<= 14 days), pricebook history (<= 14 days), imported median (<= 14 days)
---   longTerm: provider, local today, local record (<= 14 days)
--- "stored" marks a market or longTerm value the history store kept from a provider snapshot (RecordSnapshot).
--- source is "import" only where it would otherwise be "vendor" or "none".
--- lowestFrom and typicalFrom are the name of the auction addon a field was imported from (source "import", Agio.Imports).
--- ageDays is the age of the reference value: lowest, else market. Fields are nil when no real source has them.
--- noHistory leaves the pricebook history out (no point is decoded): only for a pass over many items (GetListPrices).
---@param itemKey string|number|table
---@param nowDay number|nil
---@param noHistory boolean|nil
---@param exact boolean|nil  when true, a variant reads only its own exact price (no blended row, history, or import fallback)
---@return table
function PriceEngine.GetPrice(itemKey, nowDay, noHistory, exact)
	local key = NormalizeKey(itemKey)
	if not key then
		return { source = "none" }
	end
	local exactVariant = exact == true and HasSuffix(key)
	local itemId = ExtractItemId(key)

	-- The latest stored day of the item (the core keeps it, so no history addon is needed): today's entry when it is today's
	-- day, the recent entry when it is within LOCAL_MAX_AGE_DAYS.
	local today = nowDay or TodayKey()
	local latest = Agio.PriceLatest and Agio.PriceLatest.Get(key) or nil
	local todayEntry, recentEntry = nil, nil
	if latest and latest.day then
		local age = today - latest.day
		if age <= 0 then
			todayEntry = latest
		end
		if age <= LOCAL_MAX_AGE_DAYS then
			recentEntry = latest
		end
	end
	local provider = ReadProvider(key, exact)
	local providerAge = ProviderRowAgeDays(provider, today)
	local recentAge = nil
	if recentEntry then
		recentAge = math.max(0, today - recentEntry.day)
	end
	local vendorSell, vendorBuy = VendorPrices(itemId)
	local history = nil
	if not noHistory and not exactVariant then
		history = ReadHistory(key)
	end
	local histLowest = HistoryNewest(history, "lowest", today)
	local histTypical, histTypicalAge = HistoryValue(history, "typical", today)

	-- The lowest: the newest of its candidates (see the header). The own house is the player's faction house only.
	local ownHouse = Agio.AH.PlayerHouseKey()
	local importCache = {}
	local quote = ownHouse and GetHouseQuoteInternal(key, ownHouse, importCache, exact) or nil
	local cands = {}
	if quote and quote.lowest ~= nil and quote.lowestSource ~= "import"
		and (quote.lowestSource == "provider" or (quote.lowestAgeDays or 0) <= LOCAL_MAX_AGE_DAYS) then
		cands[#cands + 1] = {
			copper = quote.lowest,
			at = quote.lowestAt,
			ageSec = quote.lowestAgeSec,
			ageDays = quote.lowestAgeDays,
			source = quote.lowestSource,
		}
	end
	if provider and provider.lowest then
		local stats = ReadProviderStats()
		local downloadAt = stats and tonumber(stats.downloadTime) or nil
		cands[#cands + 1] = ProviderLowest(provider, downloadAt, providerAge, today)
	end
	if not ownHouse and recentEntry and recentEntry.lowest then
		cands[#cands + 1] = { copper = recentEntry.lowest, at = recentEntry.day * 86400, ageDays = recentAge, source = "history" }
	end
	if histLowest then
		cands[#cands + 1] = {
			copper = histLowest.value,
			at = histLowest.at,
			ageSec = histLowest.exact and AgeSecSince(histLowest.at) or SecOfDays(histLowest.ageDays),
			ageDays = histLowest.ageDays,
			source = "history",
		}
	end
	local best = NewestOf(cands)
	local lowestFrom = nil
	if not best and not exactVariant then
		-- Reuse the import read made inside GetHouseQuote when it already ran, so GetPrice reads imports at most once.
		local imported = importCache.read and importCache.row or (not importCache.read and ReadImport(ownHouse, key) or nil)
		local absentAt = quote and quote.absentAt or nil
		if imported and imported.lowest and (absentAt == nil or imported.lowestAt >= absentAt) then
			local ageSec, importedDays = ImportedLowestAge(imported, today)
			best = { copper = imported.lowest, at = imported.lowestAt, ageSec = ageSec, ageDays = importedDays, source = "import" }
			lowestFrom = imported.lowestFrom
		end
	end
	local lowest, lowestAt, lowestAgeSec, lowestAgeDays, lowestSource = nil, nil, nil, nil, nil
	if best then
		lowest, lowestAt, lowestAgeSec = best.copper, best.at, best.ageSec
		lowestAgeDays, lowestSource = best.ageDays, best.source
	end

	local providerFresh = provider and (not providerAge or providerAge <= 3)
	local market, typicalAgeDays, typicalSource = nil, nil, nil
	if providerFresh and provider and provider.typical then
		market, typicalAgeDays, typicalSource = provider.typical, providerAge, "provider"
	elseif todayEntry and todayEntry.typical then
		market, typicalAgeDays, typicalSource = todayEntry.typical, 0, "stored"
	elseif recentEntry and recentEntry.typical then
		market, typicalAgeDays, typicalSource = recentEntry.typical, recentAge, "stored"
	elseif provider and provider.typical then
		market, typicalAgeDays, typicalSource = provider.typical, providerAge, "provider"
	elseif histTypical then
		market, typicalAgeDays, typicalSource = histTypical, histTypicalAge, "pricebook_history"
	elseif quote and quote.typicalSource == "import" and quote.typical ~= nil
		and (quote.typicalAgeDays or 0) <= LOCAL_MAX_AGE_DAYS then
		market, typicalAgeDays, typicalSource = quote.typical, quote.typicalAgeDays, "import"
	end

	local longTerm, longTermSource = nil, nil
	if providerFresh and provider and provider.longTerm then
		longTerm, longTermSource = provider.longTerm, "provider"
	elseif todayEntry and todayEntry.longTerm then
		longTerm, longTermSource = todayEntry.longTerm, "stored"
	elseif recentEntry and recentEntry.longTerm then
		longTerm, longTermSource = recentEntry.longTerm, "stored"
	elseif provider and provider.longTerm then
		longTerm, longTermSource = provider.longTerm, "provider"
	end

	local demand = provider and DemandRecord(key, provider) or nil
	local salesPerDay = (demand and demand.salesPerDay) or (provider and provider.salesPerDay) or nil

	-- Full-scan facts of the latest stored day: units and listings seen, real counts (no market is derived from them).
	-- Only exposed when the units belong to the record's own day (qtyDay == day).
	local scanned = (recentEntry and recentEntry.totalQty and recentEntry.qtyDay == recentEntry.day) and recentEntry or nil

	local source = "none"
	if todayEntry and todayEntry.lowest then
		source = "history_today"
	elseif provider and (provider.typical or provider.lowest or provider.longTerm) then
		source = provider.source or "provider"
	elseif recentEntry and (recentEntry.lowest or recentEntry.typical) then
		source = "history_14d"
	elseif histLowest or histTypical then
		source = "pricebook_history"
	elseif lowestSource == "import" or typicalSource == "import" then
		source = "import"
	elseif vendorSell then
		source = "vendor"
	end

	-- The reference is the lowest when there is one, else the market (see PickReference).
	local ageDays = nil
	if lowest then
		ageDays = lowestAgeDays
	elseif market then
		ageDays = typicalAgeDays
	end

	return {
		lowest = lowest,
		typical = market,
		longTerm = longTerm,
		salesPerDay = salesPerDay,
		demand = demand,
		vendor = vendorSell,
		vendorSell = vendorSell,
		vendorBuy = vendorBuy,
		source = source,
		ageDays = ageDays,
		lowestAgeDays = lowestAgeDays,
		lowestAgeSec = lowestAgeSec,
		lowestAt = lowestAt,
		lowestSource = lowestSource,
		typicalAgeDays = typicalAgeDays,
		typicalSource = typicalSource,
		longTermSource = longTermSource,
		demandSource = demand and demand.source or nil,
		quantity = scanned and scanned.totalQty or nil,
		listings = scanned and scanned.listings or nil,
		lowestFrom = lowestFrom,
		typicalFrom = typicalSource == "import" and quote and quote.typicalFrom or nil,
	}
end

--- Lightweight reader of the latest scanned market stock (total units listed) for tooltips.
--- Reads PriceLatest directly using qtyDay against LOCAL_MAX_AGE_DAYS, avoiding the full price table.
--- Returns nil when a newer full scan of the active series did not see the item.
--- When the player has no quantity and FullScanDay(series) is nil, falls back to an imported quantity (<= 14 days).
---@param itemKey string|number|table
---@param nowDay number|nil
---@return number|nil units, number|nil ageDays
function PriceEngine.GetMarketStock(itemKey, nowDay)
	local key = NormalizeKey(itemKey)
	if not key then
		return nil, nil
	end
	local today = nowDay or TodayKey()
	local adapter = ProviderAdapter()
	local series = adapter and type(adapter.GetActiveSeriesId) == "function" and adapter.GetActiveSeriesId() or nil
	local pl = Agio.PriceLatest
	local lastFullScanDay = (series and pl and pl.FullScanDay) and pl.FullScanDay(series) or nil
	local latest = pl and pl.Get(key) or nil
	if latest and latest.qtyDay then
		local qty = tonumber(latest.totalQty)
		if qty and qty > 0 then
			local age = today - latest.qtyDay
			if age <= LOCAL_MAX_AGE_DAYS then
				if lastFullScanDay and lastFullScanDay > latest.qtyDay then
					return nil, nil
				end
				return qty, math.max(0, age)
			end
		end
	end
	if not lastFullScanDay and ImportsActive() then
		local own = Agio.AH and type(Agio.AH.PlayerHouseKey) == "function" and Agio.AH.PlayerHouseKey() or nil
		local imp = own and ReadImport(own, key) or nil
		if imp and imp.quantity then
			local age = math.max(0, today - math.floor(imp.lowestAt / 86400))
			if age <= LOCAL_MAX_AGE_DAYS then
				return imp.quantity, age
			end
		end
	end
	return nil, nil
end

-- The reference of a GetPrice result (copper, age, tag). Without market: the latest lowest, else the market. With market:
-- the server market value (typical), else the latest lowest, so the tag says which one it is.
---@param pe table|nil
---@param market boolean|nil
local function PickReference(pe, market)
	if type(pe) ~= "table" then
		return nil, nil, nil
	end
	if not market and Positive(pe.lowest) then
		return pe.lowest, pe.lowestAgeDays, "lowest"
	end
	if Positive(pe.typical) then
		return pe.typical, pe.typicalAgeDays, "typical"
	end
	if market and Positive(pe.lowest) then
		return pe.lowest, pe.lowestAgeDays, "lowest"
	end
	return nil, nil, nil
end

-- The reference inputs of another house (opts.house): its latest lowest, from GetHouseQuote (the newer of the player's
-- reading of that house and the houses file at its asOfHour), and its typical, the houses file's market value with its
-- age in days. nil when the house has neither.
---@param itemKey string|number|table
---@param houseKey string
---@param exact boolean|nil
---@return table|nil
local function HousePriceEntry(itemKey, houseKey, exact)
	local quote
	if exact then
		quote = GetHouseQuoteInternal(itemKey, houseKey, nil, true)
	else
		quote = PriceEngine.GetHouseQuote(itemKey, houseKey)
	end
	local stats = PriceEngine.GetHouseStats(itemKey, houseKey, exact)
	local typical = stats and stats.typical or nil
	local typicalSource = typical ~= nil and "provider" or nil
	local typicalAgeDays = nil
	if typical ~= nil and stats and stats.asOfDay ~= nil then
		typicalAgeDays = math.max(0, TodayKey() - stats.asOfDay)
	elseif typical == nil and quote and quote.typicalSource == "import" and quote.typical ~= nil then
		typical = quote.typical
		typicalSource = "import"
		typicalAgeDays = quote.typicalAgeDays
	end
	if quote == nil and typical == nil then
		return nil
	end
	return {
		lowest = quote and quote.lowest or nil,
		lowestAgeDays = quote and quote.lowestAgeDays or nil,
		typical = typical,
		typicalAgeDays = typicalAgeDays,
		typicalSource = typicalSource,
	}
end

--- The reference price: the latest `lowest` (the newest price of the player's own house, see GetPrice), otherwise `market`.
--- opts.nowDay: day key. opts.maxAgeDays: a value older than this is ignored (nil is returned).
--- opts.market: the server market value (typical) first, else the latest lowest; the tag says which one it is.
--- Without it: the latest lowest, else the market. Every widget reads the minimum and the market through this function.
--- opts.house: the house whose prices are read ("horde" | "alliance" | "neutral"). Another house than the player's own is read
--- from its quote and its houses-file row (the same rules and tags); the own house, or no house, is the faction's GetPrice.
--- opts.noHistory: the price history is not read (the rows of a list of the open house, read by the hundred).
--- opts.exact: for a random-suffix variant, return only that variant's own price or nil (never a blended row, history, or import fallback).
---@param itemKey string|number|table
---@param opts table|nil
---@return number|nil copper
---@return number|nil ageDays  age of the value returned
---@return string|nil tag  "typical" or "lowest"
function PriceEngine.GetReference(itemKey, opts)
	local o = opts or {}
	local exact = o.exact == true
	local pe = nil
	if o.house ~= nil and o.house ~= Agio.AH.PlayerHouseKey() then
		pe = HousePriceEntry(itemKey, o.house, exact)
	else
		pe = PriceEngine.GetPrice(itemKey, o.nowDay, o.noHistory == true, exact)
	end
	local copper, age, tag = PickReference(pe, o.market == true)
	if copper and o.maxAgeDays ~= nil and age ~= nil and age > o.maxAgeDays then
		return nil, nil, nil
	end
	return copper, age, tag
end

--- The two prices a list orders by, from one reading of the item: the latest lowest and the market value (typical), each nil
--- when there is none (never one for the other). opts.house is read as GetReference does. It is made for thousands of items: the
--- pricebook history is read only for an item with a price missing, and its points are never kept in memory.
---@param itemKey string|number|table
---@param opts table|nil  house, nowDay
---@return number|nil lowest
---@return number|nil market
function PriceEngine.GetListPrices(itemKey, opts)
	local o = opts or {}
	local pe = nil
	if o.house ~= nil and o.house ~= Agio.AH.PlayerHouseKey() then
		pe = HousePriceEntry(itemKey, o.house)
	else
		pe = PriceEngine.GetPrice(itemKey, o.nowDay, true)
		local key = NormalizeKey(itemKey)
		if key and type(pe) == "table" and not (Positive(pe.lowest) and Positive(pe.typical)) then
			local history = ReadHistory(key, true)
			if history then
				local today = o.nowDay or TodayKey()
				local newest = HistoryNewest(history, "lowest", today)
				local typical = HistoryValue(history, "typical", today)
				return Positive(pe.lowest) and pe.lowest or (newest and newest.value) or nil, Positive(pe.typical) and pe.typical or typical
			end
		end
	end
	if type(pe) ~= "table" then
		return nil, nil
	end
	return Positive(pe.lowest) and pe.lowest or nil, Positive(pe.typical) and pe.typical or nil
end

--- The market value of an item in a house: the typical (market) price only, never the lowest. opts.house is read as GetReference
--- does (another house from its houses file, else the faction's GetPrice). nil when there is no market value.
--- An imported median is returned only when GetUsualPrice has no value of the player's own scans for that house.
---@param itemKey string|number|table
---@param opts table|nil  house, nowDay
---@return number|nil copper
---@return number|nil ageDays  age of the typical value
function PriceEngine.GetMarketValue(itemKey, opts)
	local o = opts or {}
	local pe = nil
	if o.house ~= nil and o.house ~= Agio.AH.PlayerHouseKey() then
		pe = HousePriceEntry(itemKey, o.house)
	else
		pe = PriceEngine.GetPrice(itemKey, o.nowDay)
	end
	if type(pe) == "table" and Positive(pe.typical) then
		if pe.typicalSource == "import" then
			local targetHouse = o.house or (Agio.AH and type(Agio.AH.PlayerHouseKey) == "function" and Agio.AH.PlayerHouseKey() or nil)
			if targetHouse and PriceEngine.GetUsualPrice(itemKey, { house = targetHouse }) ~= nil then
				return nil, nil
			end
		end
		return pe.typical, pe.typicalAgeDays
	end
	return nil, nil
end

--- The usual price of an item in a house (Agio_History/UsualPrice.lua): the median of its lowest unit buyout over the days of the last
--- 14 with a complete Full Scan of that house. opts.house is required. Returns copper and the number of days it is the median of;
--- nil and 0 without a day.
---@param itemKey string|number|table
---@param opts table|nil  { house = "horde" | "alliance" | "neutral" }
---@return number|nil copper
---@return integer days
function PriceEngine.GetUsualPrice(itemKey, opts)
	local house = opts and opts.house
	if not house or not Agio.UsualPrice then
		return nil, 0
	end
	return Agio.UsualPrice.Get(house, itemKey)
end

--- How many of the last 14 days had a complete Full Scan of a house (0 to 14). Reads one short string.
---@param house string
---@return integer days
function PriceEngine.GetScanDays(house)
	if not Agio.UsualPrice then
		return 0
	end
	return Agio.UsualPrice.ScanDays(house)
end

--- Whether a real market source covers a house now: the desktop-app data of the house, the Agio Sync houses file (another house),
--- or the Agio Sync pricebook (the player's own house). The player's own scans never count.
---@param house string|nil
---@return boolean
function PriceEngine.HasMarketData(house)
	local adapter = ProviderAdapter()
	if not house or not adapter then
		return false
	end
	if type(adapter.HasExternalHouse) == "function" and adapter.HasExternalHouse(house) then
		return true
	end
	if type(adapter.HasWebHouse) == "function" and adapter.HasWebHouse(house) then
		return true
	end
	if house == Agio.AH.PlayerHouseKey() then
		return PriceEngine.GetAvailability().provider == true
	end
	local ids = type(adapter.GetHouseItemIds) == "function" and adapter.GetHouseItemIds(house) or nil
	return type(ids) == "table" and #ids > 0
end

-- The player's own house: its reference price (GetPrice: the latest lowest, else the market), with the source the value
-- came from: "scan" (the player's reading), "provider" (the Agio Sync pricebook or houses file) or "history" (the own daily
-- record or the pricebook history). nil without a reference.
---@param key string
---@return table|nil { copper, ageDays, ageSec, source }
local function OwnHousePrice(key)
	local pe = PriceEngine.GetPrice(key)
	local copper, age, tag = PickReference(pe)
	if not copper then
		return nil
	end
	if tag == "lowest" then
		local source = "history"
		if pe.lowestSource == "scan" or pe.lowestSource == "provider" or pe.lowestSource == "import" then
			source = pe.lowestSource
		end
		return { copper = copper, ageDays = age, ageSec = pe.lowestAgeSec or SecOfDays(age), source = source }
	end
	local source = pe.typicalSource == "provider" and "provider" or (pe.typicalSource == "import" and "import" or "history")
	return { copper = copper, ageDays = age, ageSec = SecOfDays(age), source = source }
end

-- Another house (the neutral one or the other faction): the more recent of its last known price (the player's scans,
-- Core/HouseLatest.lua) and of the Agio Sync houses file (typical, else lowest), dated by its asOfHour when the file has
-- that column (exact) and by its day otherwise. Nothing is estimated: nil when neither has one.
---@param key string
---@param houseKey string
---@return table|nil { copper, ageDays, ageSec, source }
local function OtherHousePrice(key, houseKey)
	local scanCopper, scanAt = nil, nil
	if Agio.HouseLatest then
		scanCopper, scanAt = Agio.HouseLatest.Get(houseKey, key)
	end
	local adapter = ProviderAdapter()
	local row = nil
	if adapter and type(adapter.GetHouseItemPrices) == "function" then
		row = adapter.GetHouseItemPrices(houseKey, key)
	end
	local provCopper = row and (row.typical or row.lowest) or nil
	local provDay = row and row.asOfDay or nil
	local provHour = row and row.asOfHour or nil
	local provAt = provHour and (provHour * 3600) or (provDay and provDay * 86400) or nil
	if scanCopper and (not provCopper or (scanAt or 0) >= (provAt or 0)) then
		return { copper = scanCopper, ageDays = AgeDaysSince(scanAt), ageSec = AgeSecSince(scanAt), source = "scan" }
	end
	if provCopper then
		if provHour then
			local ageSec = AgeSecSince(provAt)
			return {
				copper = provCopper,
				ageDays = ageSec and math.floor(ageSec / 86400) or nil,
				ageSec = ageSec,
				source = "provider",
			}
		end
		local ageDays = provDay and math.max(0, TodayKey() - provDay) or nil
		return { copper = provCopper, ageDays = ageDays, ageSec = SecOfDays(ageDays), source = "provider" }
	end
	if ImportsActive() then
		local quote = PriceEngine.GetHouseQuote(key, houseKey)
		if quote then
			if quote.lowestSource == "import" and quote.lowest then
				return { copper = quote.lowest, ageDays = quote.lowestAgeDays, ageSec = quote.lowestAgeSec or SecOfDays(quote.lowestAgeDays), source = "import" }
			end
			if quote.typicalSource == "import" and quote.typical then
				return { copper = quote.typical, ageDays = quote.typicalAgeDays, ageSec = quote.typicalAgeSec or SecOfDays(quote.typicalAgeDays), source = "import" }
			end
		end
	end
	return nil
end

local HOUSE_KEYS = { "horde", "alliance", "neutral" }

--- The price of an item in each auction house: { own, open, horde, alliance, neutral }. own is the player's faction house
--- ("horde" | "alliance"); open is the house that is open now ("horde" | "alliance" | "neutral", nil while the Auction House
--- is closed). Each house is { copper, ageDays, ageSec, source = "history" | "scan" | "provider" } or nil when no real price exists.
--- ageSec is the age in seconds: exact for a scan; for a whole-day age (the own house's reference, a houses-file date) it is
--- the day count times 86400, and nil under one day, where the day precision says nothing about the hours.
--- The own house is the newer of the player's last reading and its reference price (as GetReference); the other houses are
--- the most recent of their scans and of the Agio Sync houses file.
---@param itemKey string|number|table
---@return table
function PriceEngine.GetHousePrices(itemKey)
	local AH = Agio.AH
	local own = nil
	local open = nil
	if AH and type(AH.PlayerHouseKey) == "function" then
		own = AH.PlayerHouseKey()
	end
	if AH and type(AH.GetOpenHouseKey) == "function" then
		open = AH.GetOpenHouseKey()
	end
	local out = { own = own, open = open }
	local key = NormalizeKey(itemKey)
	if not key then
		return out
	end
	for i = 1, #HOUSE_KEYS do
		local house = HOUSE_KEYS[i]
		if house == own then
			out[house] = OwnHousePrice(key)
		else
			out[house] = OtherHousePrice(key, house)
		end
	end
	return out
end

--- The market figures of one house from the Agio Sync houses file: { lowest, typical, longTerm, recent, salesPerDay,
--- listings, asOfDay, asOfHour }. A field without a value (0 in the file) is nil. nil when the file has no figure of that item
--- in that house, or when every figure is 0.
---@param itemKey string|number|table
---@param houseKey string  "horde" | "alliance" | "neutral"
---@param exact boolean|nil
---@return table|nil
function PriceEngine.GetHouseStats(itemKey, houseKey, exact)
	local key = NormalizeKey(itemKey)
	local adapter = ProviderAdapter()
	if not key or not adapter or type(adapter.GetHouseItemPrices) ~= "function" then
		return nil
	end
	local stats = adapter.GetHouseItemPrices(houseKey, key, exact)
	if not stats then
		return nil
	end
	if stats.lowest == nil and stats.typical == nil and stats.longTerm == nil and stats.recent == nil
		and stats.salesPerDay == nil and stats.listings == nil then
		return nil
	end
	return stats
end

--- The reference price of an item in one house of the region: the houses file's typical, else its lowest (copper). nil when
--- the file has neither (or no figure of that item). The window reads the neutral house's price through this, never the
--- stats fields.
---@param itemKey string|number|table
---@param houseKey string  "horde" | "alliance" | "neutral"
---@return number|nil copper
function PriceEngine.GetHouseReference(itemKey, houseKey)
	local stats = PriceEngine.GetHouseStats(itemKey, houseKey)
	if not stats then
		return nil
	end
	return Positive(stats.typical) or Positive(stats.lowest)
end

-- True when a house has a price that is not from the Agio Sync file: the desktop-app data or the player's own readings.
---@param adapter table|nil
---@param house string
---@return boolean
local function HasOwnPrices(adapter, house)
	if adapter and type(adapter.HasExternalHouse) == "function" and adapter.HasExternalHouse(house) then
		return true
	end
	return Agio.HouseLatest ~= nil and #Agio.HouseLatest.Keys(house, true) > 0
end

-- A reading of another house younger than this is live: its listings count as active (see GetHouseQuote).
PriceEngine.HOUSE_FRESH_SEC = 43200

-- The houses a quote can be asked for.
local QUOTE_HOUSES = { horde = true, alliance = true, neutral = true }

--- Which houses the Agio Sync houses file holds, whether the Agio Sync is connected, how old the file is, and the state
--- of the sync: { connected, houses = { horde, alliance, neutral } (booleans), fileDay, fileAgeDays, fileAt, fileAgeSec, stale,
--- syncRunning, lastSyncAt }.
---   A house is present when the file has items for it. connected is true only when the sync is fresh and at least one house
---   is present.
---   fileDay is the newest as_of_date of the present houses (nil when none); fileAgeDays is today minus fileDay.
---   fileAt is the unix time of the newest snapshot of the present houses: the newest asOfHour of their rows when the file has
---   that column, else the start of fileDay (nil without a file). fileAgeSec is the exact age of fileAt, nil when fileAt is
---   only a day.
---   stale: a file of 24 hours or more when fileAgeSec is known, else more than one day old (fileAgeDays).
---   syncRunning is true while the client reports state "running"; lastSyncAt is the unix seconds of its last sync, nil when
---   unknown.
---@return table
function PriceEngine.GetHousesAvailability()
	local adapter = ProviderAdapter()
	local houses = {}
	local anyPresent = false
	local fileDay = nil
	local fileHour = nil
	for i = 1, #HOUSE_KEYS do
		local house = HOUSE_KEYS[i]
		local ids = nil
		if adapter and type(adapter.GetHouseItemIds) == "function" then
			ids = adapter.GetHouseItemIds(house)
		end
		local present = type(ids) == "table" and #ids > 0
		houses[house] = present or HasOwnPrices(adapter, house)
		if present and adapter then
			anyPresent = true
			local day = nil
			if type(adapter.GetHouseAsOfDay) == "function" then
				day = adapter.GetHouseAsOfDay(house)
			end
			if type(day) == "number" and (fileDay == nil or day > fileDay) then
				fileDay = day
			end
			local hour = adapter.GetHouseAsOfHour(house)
			if type(hour) == "number" and (fileHour == nil or hour > fileHour) then
				fileHour = hour
			end
		end
	end
	-- The presence of Agio Sync is decided only by Agio.Sync (Core/Sync.lua); its status details come from there too.
	local syncCore = SyncCore()
	local synced = syncCore ~= nil and syncCore.IsPresent() == true
	local sync = syncCore and syncCore.State() or { running = false, lastSyncAt = nil }

	local fileAt = nil
	if fileHour ~= nil then
		fileAt = fileHour * 3600
	elseif fileDay ~= nil then
		fileAt = fileDay * 86400
	end
	local fileAgeSec = nil
	if fileHour ~= nil then
		fileAgeSec = math.max(0, NowSec() - fileAt)
	end
	local fileAgeDays = nil
	if fileDay ~= nil then
		fileAgeDays = math.max(0, TodayKey() - fileDay)
	end
	local stale = fileAgeDays ~= nil and fileAgeDays > 1
	if fileAgeSec ~= nil then
		stale = fileAgeSec >= 86400
	end
	return {
		connected = synced and anyPresent,
		houses = houses,
		fileDay = fileDay,
		fileAgeDays = fileAgeDays,
		fileAt = fileAt,
		fileAgeSec = fileAgeSec,
		stale = stale,
		syncRunning = sync.running == true,
		lastSyncAt = sync.lastSyncAt,
	}
end

--- The unix time of the newest Agio Sync price of a house (the hour of its newest row, else the start of its day), nil when Agio
--- Sync has no prices of it. The second value is true when only the day is known.
---@param houseKey string  "horde" | "alliance" | "neutral"
---@return number|nil at
---@return boolean|nil dayOnly
function PriceEngine.GetHousePricesAt(houseKey)
	local adapter = ProviderAdapter()
	if not adapter or type(houseKey) ~= "string" then
		return nil
	end
	local hour = type(adapter.GetHouseAsOfHour) == "function" and adapter.GetHouseAsOfHour(houseKey) or nil
	if type(hour) == "number" then
		return hour * 3600, false
	end
	local day = type(adapter.GetHouseAsOfDay) == "function" and adapter.GetHouseAsOfDay(houseKey) or nil
	if type(day) == "number" then
		return day * 86400, true
	end
	return nil
end

-- The "i:<id>" keys of each ids table of the houses file, cached per ids table (weak keys).
local houseItemKeysCache = setmetatable({}, { __mode = "k" })

--- The item keys ("i:<id>") that have a price in a house: the ones of the Agio Sync file, ascending, then the ones only the
--- desktop-app data or the player's own readings know. Empty when there are none. Callers must not modify the table.
---@param houseKey string  "horde" | "alliance" | "neutral"
---@return string[]
function PriceEngine.GetHouseItemKeys(houseKey)
	local adapter = ProviderAdapter()
	local ids = adapter and type(adapter.GetHouseItemIds) == "function" and adapter.GetHouseItemIds(houseKey) or nil
	local keys = {}
	if type(ids) == "table" then
		keys = houseItemKeysCache[ids] or {}
		if #keys == 0 then
			for i = 1, #ids do
				keys[i] = "i:" .. tostring(ids[i])
			end
			houseItemKeysCache[ids] = keys
		end
	end
	-- The items only the desktop-app data or the player's own readings know, after the ones of the file.
	local extra = {
		adapter and type(adapter.GetExternalHouseKeys) == "function" and adapter.GetExternalHouseKeys(houseKey) or {},
		Agio.HouseLatest and Agio.HouseLatest.Keys(houseKey) or {},
	}
	if #extra[1] == 0 and #extra[2] == 0 then
		return keys
	end
	local out, seen = {}, {}
	for i = 1, #keys do
		out[i] = keys[i]
		seen[keys[i]] = true
	end
	for _, list in ipairs(extra) do
		for i = 1, #list do
			if not seen[list[i]] then
				seen[list[i]] = true
				out[#out + 1] = list[i]
			end
		end
	end
	return out
end

--- The quote of one item in one house, for that house's view. Nothing is written and nothing is estimated. The lowest is the
--- most recent of three candidates, each with the unix time of its value:
---   the player's last reading of that house (HouseLatest, every house): source "scan", the exact time read;
---   the own house's latest daily record (PriceLatest), with or without a reading: source "history", the start of its day;
---   the houses file row: source "provider", exact at its asOfHour when the file has that column, else the start of its
---     asOfDay (or nil when the file gives no date).
--- The newest wins; on a tie the reading wins over the record and the record over the file. lowestAt is that time (nil when
--- unknown). lowestAgeSec is the exact age in seconds, set only when the chosen time is exact (a reading or an asOfHour);
--- lowestAgeDays is the whole-day age (floored from lowestAgeSec when that is known). lowestStale: 12 h or more old when the
--- age in seconds is known, else a day or more by lowestAgeDays. activeListings: a reading or a chosen value younger than
--- 12 h, a record of today, or a file row of the file's own day; never when noListings is true.
--- A file lowest that is not a positive number is no candidate (a row of 0 or less is not a listing).
--- The absence of the house: absentAt is the newer of fullScanAt (the time the house's last completed Full Scan stored its
--- readings with, HouseLatest.GetFullScanAt, nil when none) and the time of the item's empty search answer (HouseLatest
--- GetAbsentAt, nil when none). noListings is true when absentAt is known and the lowest is older than it, or there is no
--- lowest at all: the house has been seen without the item after its lowest was read. A reading of the item after the
--- absence clears it.
--- The typical (the file's market value) has the row's time too: typicalAt is its asOfHour when the file has that column
--- (exact: typicalAgeSec set, typicalAgeDays its whole-day floor), else the start of its asOfDay (typicalAgeDays only, no
--- exact age). typicalAt, typicalAgeSec and typicalAgeDays are nil when there is no typical.
--- nil for a house that is not one of the three, a key that names no item, or an item with neither a lowest nor a typical
--- price in any source.
---@param itemKey string|number|table
---@param houseKey string  "horde" | "alliance" | "neutral"
---@param importOut table|nil optional { read = true, row = table|nil } cache filled when ReadImport runs
---@param exact boolean|nil  when true, a variant reads only its own exact price (no blended or import fallback)
---@return table|nil  { house, lowest, lowestSource, lowestAt, lowestAgeSec, lowestAgeDays, lowestStale, typical, typicalAt, typicalAgeSec, typicalAgeDays, salesPerDay, listings, asOfDay, fileDay, activeListings, fullScanAt, absentAt, noListings }
function GetHouseQuoteInternal(itemKey, houseKey, importOut, exact)
	if not QUOTE_HOUSES[houseKey] then
		return nil
	end
	local key = NormalizeKey(itemKey)
	if not key then
		return nil
	end
	local exactVariant = exact == true and HasSuffix(key)
	local today = TodayKey()
	local AH = Agio.AH
	local own = nil
	if AH and type(AH.PlayerHouseKey) == "function" then
		own = AH.PlayerHouseKey()
	end
	local adapter = ProviderAdapter()
	local fileDay = nil
	if adapter and type(adapter.GetHouseAsOfDay) == "function" then
		fileDay = adapter.GetHouseAsOfDay(houseKey)
	end
	local stats = PriceEngine.GetHouseStats(key, houseKey, exact)
	-- A file lowest that is not a positive price is no lowest (a row of 0 or less is not a listing).
	local fileLowest = stats and Positive(stats.lowest) or nil
	local asOfDay = stats and stats.asOfDay or nil
	local asOfHour = stats and stats.asOfHour or nil

	-- The player's last reading of this house (HouseLatest, every house). The own house's daily record (PriceLatest) is a
	-- candidate too, whether or not there is a reading: the newest of them wins, so an older reading never beats the record of a later day.
	local scanCopper, scanAt = nil, nil
	if Agio.HouseLatest then
		scanCopper, scanAt = Agio.HouseLatest.Get(houseKey, key)
	end
	local hasScan = scanCopper ~= nil
	local record = nil
	if houseKey == own and Agio.PriceLatest then
		local rec = Agio.PriceLatest.Get(key)
		if type(rec) == "table" and rec.lowest ~= nil and rec.day ~= nil then
			record = rec
		end
	end
	local scanAgeSec = AgeSecSince(scanAt)

	-- The house's absence: the newer of its last completed Full Scan and the item's empty search answer (HouseLatest). Known
	-- when either is stored. A lowest older than it has been seen gone by that scan or search.
	local fullScanAt, absenceAt = nil, nil
	if Agio.HouseLatest then
		if type(Agio.HouseLatest.GetFullScanAt) == "function" then
			fullScanAt = Agio.HouseLatest.GetFullScanAt(houseKey)
		end
		if type(Agio.HouseLatest.GetAbsentAt) == "function" then
			absenceAt = Agio.HouseLatest.GetAbsentAt(houseKey, key)
		end
	end
	local absentAt = fullScanAt
	if absenceAt ~= nil and (absentAt == nil or absenceAt > absentAt) then
		absentAt = absenceAt
	end

	-- The candidates of the lowest, each with the unix time of its value (at; nil when the file gives no date): the
	-- player's reading (exact), the own house's daily record (its day, from the start of the day) and the file row
	-- (exact at asOfHour when the file has that column, else from the start of its day). The newest wins; on a tie the
	-- earlier candidate wins, so the reading beats the record and the record beats the file.
	local candidates = {}
	if hasScan then
		candidates[#candidates + 1] = { copper = scanCopper, at = scanAt, exact = true, source = "scan" }
	end
	if record then
		candidates[#candidates + 1] = { copper = record.lowest, at = record.day * 86400, day = record.day, source = "history" }
	end
	if fileLowest ~= nil then
		if asOfHour ~= nil then
			candidates[#candidates + 1] = { copper = fileLowest, at = asOfHour * 3600, exact = true, source = "provider" }
		else
			candidates[#candidates + 1] = {
				copper = fileLowest,
				at = asOfDay ~= nil and asOfDay * 86400 or nil,
				day = asOfDay,
				source = "provider",
			}
		end
	end
	local best = nil
	for i = 1, #candidates do
		local c = candidates[i]
		if best == nil or (c.at or 0) > (best.at or 0) then
			best = c
		end
	end

	local lowest, lowestSource, lowestAt, lowestAgeSec, lowestAgeDays = nil, nil, nil, nil, nil
	if best then
		lowest, lowestSource, lowestAt = best.copper, best.source, best.at
		if best.exact then
			lowestAgeSec = AgeSecSince(best.at)
			lowestAgeDays = lowestAgeSec and math.floor(lowestAgeSec / 86400) or nil
		elseif best.day ~= nil then
			lowestAgeDays = math.max(0, today - best.day)
		end
	end

	local imported = nil
	local lowestFrom, typicalFrom = nil, nil
	if not exactVariant and (lowest == nil or not (stats and stats.typical)) then
		imported = ReadImport(houseKey, key)
		if importOut then
			importOut.read = true
			importOut.row = imported
		end
	end
	if lowest == nil and imported and imported.lowest and (absentAt == nil or imported.lowestAt >= absentAt) then
		lowest, lowestSource, lowestAt = imported.lowest, "import", imported.lowestAt
		lowestAgeSec, lowestAgeDays = ImportedLowestAge(imported, today)
		lowestFrom = imported.lowestFrom
	end

	local lowestStale = false
	if lowest ~= nil then
		if lowestAgeSec ~= nil then
			lowestStale = lowestAgeSec >= PriceEngine.HOUSE_FRESH_SEC
		elseif lowestAgeDays ~= nil then
			lowestStale = lowestAgeDays >= 1
		else
			lowestStale = true
		end
	end

	local activeListings = false
	if hasScan and scanAgeSec ~= nil and scanAgeSec < PriceEngine.HOUSE_FRESH_SEC then
		activeListings = true
	end
	if lowestAgeSec ~= nil and lowestAgeSec < PriceEngine.HOUSE_FRESH_SEC then
		activeListings = true
	end
	if record and record.day == today then
		activeListings = true
	end
	if asOfDay ~= nil and fileDay ~= nil and asOfDay == fileDay then
		activeListings = true
	end

	-- noListings: the house has been seen without this item after its lowest was read (the lowest is older than the
	-- absence, or there is no lowest at all). Such a house has no active listings.
	local noListings = absentAt ~= nil and (lowest == nil or lowestAt == nil or lowestAt < absentAt)
	if noListings then
		activeListings = false
	end

	local typical = stats and stats.typical or nil
	local typicalSource = typical ~= nil and "provider" or nil
	local typicalAt, typicalAgeSec, typicalAgeDays = nil, nil, nil
	if typical ~= nil then
		if asOfHour ~= nil then
			typicalAt = asOfHour * 3600
			typicalAgeSec = AgeSecSince(typicalAt)
			typicalAgeDays = typicalAgeSec and math.floor(typicalAgeSec / 86400) or nil
		elseif asOfDay ~= nil then
			typicalAt = asOfDay * 86400
			typicalAgeDays = math.max(0, today - asOfDay)
		end
	elseif imported and imported.median then
		typical, typicalSource, typicalAt = imported.median, "import", imported.medianAt
		typicalAgeSec = math.max(0, NowSec() - imported.medianAt)
		typicalAgeDays = math.floor(typicalAgeSec / 86400)
		typicalFrom = imported.medianFrom
	end
	if lowest == nil and typical == nil then
		return nil
	end
	return {
		house = houseKey,
		lowest = lowest,
		lowestSource = lowestSource,
		lowestAt = lowestAt,
		lowestAgeSec = lowestAgeSec,
		lowestAgeDays = lowestAgeDays,
		lowestStale = lowestStale,
		typical = typical,
		typicalSource = typicalSource,
		typicalAt = typicalAt,
		typicalAgeSec = typicalAgeSec,
		typicalAgeDays = typicalAgeDays,
		salesPerDay = stats and stats.salesPerDay or nil,
		listings = stats and stats.listings or nil,
		asOfDay = asOfDay,
		fileDay = fileDay,
		activeListings = activeListings,
		fullScanAt = fullScanAt,
		absentAt = absentAt,
		noListings = noListings,
		lowestFrom = lowestFrom,
		typicalFrom = typicalFrom,
	}
end

function PriceEngine.GetHouseQuote(itemKey, houseKey)
	return GetHouseQuoteInternal(itemKey, houseKey, nil)
end

-- Units sold per day of an item in the region, from the sources GetPrice uses: the History365 demand when it holds a
-- value (zero included), otherwise the provider's salesPerDay. nil when there are no sales.
local function RegionSoldPerDay(key)
	local demand = DemandRecord(key)
	local sold = nil
	if demand and demand.salesPerDay ~= nil then
		sold = demand.salesPerDay
	else
		local provider = ReadProvider(key)
		sold = provider and provider.salesPerDay
	end
	return Positive(sold)
end

-- The "Más vendidos" ranking cached for one provider data version: { version = n, list = entries }.
local topSellers = nil
-- The warm-up building the ranking of one provider data version in chunks (see WarmTopSellers), or nil.
local warmUp = nil

-- For another house (such as neutral, which can hold ~45,000 items), keep only the best entries so we do not create
-- metatables for tens of thousands of items; the player can hide rows from the top 50.
local OTHER_HOUSE_TOP_LIMIT = 1000
local OTHER_HOUSE_TRIM_AT = 4 * OTHER_HOUSE_TOP_LIMIT
-- Separate caches and warm-up jobs per non-own house key so own and neutral rankings never cancel each other.
local houseTopSellers = {}
local houseWarmUps = {}

-- Total order for ranking entries: units sold per day descending, ties by item key ascending.
local function CompareRankingEntries(a, b)
	if a.salesPerDay ~= b.salesPerDay then
		return a.salesPerDay > b.salesPerDay
	end
	return a.key < b.key
end

-- Sorts and trims a non-own house's buffer to OTHER_HOUSE_TOP_LIMIT entries. Safe to run incrementally because
-- CompareRankingEntries is a strict total order, so the final result equals sorting every item once.
local function TrimOtherHouseEntries(out)
	table.sort(out, CompareRankingEntries)
	for i = #out, OTHER_HOUSE_TOP_LIMIT + 1, -1 do
		out[i] = nil
	end
end

-- Resolves a requested houseKey to nil (player's own house / default path) or the other house's key string.
---@param houseKey string|nil
---@return string|nil
local function OtherHouseKey(houseKey)
	if not houseKey then
		return nil
	end
	local AH = Agio.AH
	local own = AH and type(AH.PlayerHouseKey) == "function" and AH.PlayerHouseKey() or nil
	if own and houseKey == own then
		return nil
	end
	return houseKey
end

local function RankingCache(house)
	if house then
		return houseTopSellers[house]
	end
	return topSellers
end

local function RankingWarmUp(house)
	if house then
		return houseWarmUps[house]
	end
	return warmUp
end

local function SetRankingWarmUp(house, job)
	if house then
		houseWarmUps[house] = job
	else
		warmUp = job
	end
end

local function CanRank(adapter, house)
	if not adapter or type(adapter.GetDataVersion) ~= "function" then
		return false
	end
	if house then
		return type(adapter.GetHouseItemIds) == "function"
	end
	return type(adapter.GetAllItemKeys) == "function"
end

local function ResolveRankingKeys(adapter, house)
	if house then
		return adapter.GetHouseItemIds(house) or {}
	end
	return adapter.GetAllItemKeys()
end

-- Units sold per day of one item id in a non-own house. Prefers Bridge.GetHouseSalesPerDay so scanning ~45,000 rows
-- reads only the single field via PackedRow.Field instead of thrashing PackedRow.Cached. Never falls back to regional sales.
---@param adapter table
---@param house string
---@param id integer
---@return number|nil
local function HouseSoldPerDay(adapter, house, id)
	if type(adapter.GetHouseSalesPerDay) == "function" then
		return Positive(adapter.GetHouseSalesPerDay(house, id))
	end
	local stats = PriceEngine.GetHouseStats("i:" .. tostring(id), house)
	return stats and Positive(stats.salesPerDay) or nil
end

-- A warm-up step processes at most this many keys and runs for at most this many seconds (a quarter of a frame).
local WARM_STEP_KEYS = 300
local WARM_STEP_SEC = 0.004

local function Clock()
	return _G.GetTime and _G.GetTime() or 0
end

-- The clock of a time budget, in seconds. GetTime does not move inside a frame, so a budget read from it never ends a step.
local function BudgetClock()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop() / 1000
	end
	return Clock()
end

-- The prices of a ranking entry are never stored: a field read on the entry is the current value of its item (GetPrice),
-- so a Full Scan or a live reading shows in the lists at once, without a new ranking. The ranking is cached per provider
-- data load (in memory only: it is rebuilt when the Auction House opens), so a stored price would go stale.
--   lowest: the row's price, the latest cheapest reading of the item in the open house (GetReference, tag "lowest"; nil when
--   unknown). The open house is the neutral one at the neutral Auction House, else the player's faction.
--   market: the market value the % MKT figure compares the row price with (GetReference market, tag "typical"; nil when
--   the item has none: the lowest that stands in for it is never a market).
local RANKING_PRICE_FIELDS = { lowest = true, typical = true }
local RankingEntryMeta = {
	__index = function(entry, field)
		if not RANKING_PRICE_FIELDS[field] then
			return nil
		end
		local house = Agio.AH.GetOpenHouseKey()
		if field == "lowest" then
			local copper, _, tag = PriceEngine.GetReference(entry.key, { house = house })
			return tag == "lowest" and copper or nil
		end
		local copper, _, tag = PriceEngine.GetReference(entry.key, { market = true, house = house })
		return tag == "typical" and copper or nil
	end,
}

---@param key string
---@param salesPerDay number
---@return table
local function RankingEntry(key, salesPerDay)
	return setmetatable({ key = key, salesPerDay = salesPerDay }, RankingEntryMeta)
end

-- The ranking entry of one item key, or nil when the item has no units sold per day in the region.
local function TopSellerEntry(key)
	local sold = RegionSoldPerDay(key)
	if not sold then
		return nil
	end
	return RankingEntry(key, sold)
end

-- A ranking under construction for one provider data version. The caller has resolved the version already.
-- callbacks: the onDone functions waiting for this ranking (they are carried over when a warm-up restarts).
local function NewRankingJob(adapter, version, callbacks, house)
	return {
		adapter = adapter,
		house = house,
		version = version,
		keys = ResolveRankingKeys(adapter, house),
		callbacks = callbacks or {},
		index = 1,
		out = {},
		chunks = 0,
		started = Clock(),
	}
end

-- Processes the job's keys from where it stopped: at most maxKeys keys and maxSec seconds (nil means no limit).
-- Returns true when every key has been processed.
local function AdvanceRanking(job, maxKeys, maxSec)
	local keys = job.keys
	local chunkStarted = BudgetClock()
	local processed = 0
	job.chunks = job.chunks + 1
	if job.house then
		local adapter = job.adapter
		local house = job.house
		while job.index <= #keys do
			local id = keys[job.index]
			local sold = HouseSoldPerDay(adapter, house, id)
			if sold then
				-- Keep plain entries without metatables until the final top cut is sorted and trimmed.
				local out = job.out
				out[#out + 1] = { key = "i:" .. tostring(id), salesPerDay = sold }
				if #out >= OTHER_HOUSE_TRIM_AT then
					TrimOtherHouseEntries(out)
				end
			end
			job.index = job.index + 1
			processed = processed + 1
			if (maxKeys and processed >= maxKeys) or (maxSec and BudgetClock() - chunkStarted >= maxSec) then
				break
			end
		end
		return job.index > #keys
	end
	while job.index <= #keys do
		local entry = TopSellerEntry(keys[job.index])
		if entry then
			job.out[#job.out + 1] = entry
		end
		job.index = job.index + 1
		processed = processed + 1
		if (maxKeys and processed >= maxKeys) or (maxSec and BudgetClock() - chunkStarted >= maxSec) then
			break
		end
	end
	return job.index > #keys
end

-- Sorts the finished job's entries (units sold per day, descending; ties by item key), keeps them in memory as the ranking
-- of the job's version and logs the build. Returns the list.
local function FinishRanking(job, event)
	local out = job.out
	table.sort(out, CompareRankingEntries)
	if job.house then
		-- For another house keep only the best OTHER_HOUSE_TOP_LIMIT entries (the player can hide rows from the top 50),
		-- and attach the live-price metatable only to the entries that survive the cut.
		if #out > OTHER_HOUSE_TOP_LIMIT then
			for i = #out, OTHER_HOUSE_TOP_LIMIT + 1, -1 do
				out[i] = nil
			end
		end
		for i = 1, #out do
			setmetatable(out[i], RankingEntryMeta)
		end
		houseTopSellers[job.house] = { version = job.version, list = out }
		if houseWarmUps[job.house] == job then
			houseWarmUps[job.house] = nil
		end
	else
		topSellers = { version = job.version, list = out }
		if warmUp == job then
			warmUp = nil
		end
	end
	Agio.Log("debug", "price", event, "Top sellers ranking built from the provider data", {
		house = job.house,
		count = #out,
		chunks = job.chunks,
		durationSec = Clock() - job.started,
	})
	for i = 1, #job.callbacks do
		Agio.SafeCall("price", "topsellers.ondone", job.callbacks[i], out)
	end
	return out
end

-- Synchronous build of the ranking of one version (the fallback of GetTopSellers).
local function BuildTopSellers(adapter, version, callbacks, house)
	local job = NewRankingJob(adapter, version, callbacks, house)
	AdvanceRanking(job)
	return FinishRanking(job, "topsellers.build")
end

local StartWarmUp, WarmStep

local function ScheduleWarmStep(job)
	local timer = _G.C_Timer
	if timer and type(timer.After) == "function" then
		timer.After(0, function()
			WarmStep(job)
		end)
		return true
	end
	return false
end

-- One step of a warm-up. A changed data version restarts the warm-up for the new version; otherwise one chunk runs and
-- the next step is scheduled for the next frame. A step of an abandoned warm-up does nothing.
WarmStep = function(job)
	if RankingWarmUp(job.house) ~= job then
		return
	end
	local adapter = job.adapter
	ResolveRankingKeys(adapter, job.house)
	local version = adapter.GetDataVersion()
	if version ~= job.version then
		Agio.Log("debug", "price", "topsellers.warm.restart", "Top sellers warm-up restarted: the provider data changed", {
			house = job.house,
			from = job.version,
			to = version,
			chunks = job.chunks,
			durationSec = Clock() - job.started,
		})
		StartWarmUp(adapter, version, job.callbacks, job.house)
		return
	end
	if AdvanceRanking(job, WARM_STEP_KEYS, WARM_STEP_SEC) then
		FinishRanking(job, "topsellers.warm.end")
	else
		ScheduleWarmStep(job)
	end
end

StartWarmUp = function(adapter, version, callbacks, house)
	local job = NewRankingJob(adapter, version, callbacks, house)
	SetRankingWarmUp(house, job)
	Agio.Log("debug", "price", "topsellers.warm.start", "Top sellers warm-up started", {
		house = house,
		keys = #job.keys,
		version = version,
	})
	-- Without the client's timer (offline tests and tools) the warm-up runs to its end right away.
	if not ScheduleWarmStep(job) then
		while RankingWarmUp(house) == job do
			WarmStep(job)
		end
	end
end

--- Builds the "Más vendidos" ranking in the background, a chunk per frame, so the first open of the Buy tab's mode does
--- not freeze the game. Starts nothing when the ranking of the current provider data version is already cached.
--- onDone(list) runs once the ranking of the current version is cached: at once when it already is, otherwise when the
--- warm-up ends (a data version change during the warm-up restarts it and keeps the waiting callbacks).
--- When houseKey is nil or the player's own house, the own-house ranking is built; another house (e.g. "neutral") builds
--- its own cached ranking from that house's item ids and salesPerDay in a separate warm-up job.
---@param onDone fun(list: table[])|nil
---@param houseKey string|nil
function PriceEngine.WarmTopSellers(onDone, houseKey)
	local house = OtherHouseKey(houseKey)
	local adapter = ProviderAdapter()
	if not adapter or not CanRank(adapter, house) then
		return
	end
	ResolveRankingKeys(adapter, house)
	local version = adapter.GetDataVersion()
	local cached = RankingCache(house)
	if cached and cached.version == version then
		if onDone then
			Agio.SafeCall("price", "topsellers.ondone", onDone, cached.list)
		end
		return
	end
	local currentWarm = RankingWarmUp(house)
	local callbacks = currentWarm and currentWarm.callbacks or {}
	if currentWarm and currentWarm.version == version then
		if onDone then
			callbacks[#callbacks + 1] = onDone
		end
		return
	end
	if onDone then
		callbacks[#callbacks + 1] = onDone
	end
	StartWarmUp(adapter, version, callbacks, house)
end

-- The normalized keys of a list, sorted and without a repeat: the keys are normalized once, the list is sorted in full only when
-- it is not already in order, and the repeats (next to each other once sorted) are dropped in place. No table of its own.
local function SortedUniqueKeys(list)
	local out, inOrder = {}, true
	for i = 1, #list do
		local key = NormalizeKey(list[i])
		if key then
			local last = out[#out]
			if last ~= nil and key < last then
				inOrder = false
			end
			out[#out + 1] = key
		end
	end
	if not inOrder then
		table.sort(out)
	end
	local n, prev = 0, nil
	for i = 1, #out do
		local key = out[i]
		if key ~= prev then
			n = n + 1
			out[n] = key
			prev = key
		end
	end
	for i = #out, n + 1, -1 do
		out[i] = nil
	end
	return out
end

-- The union of two sorted lists without a repeat, as one sorted list (no sort of the whole).
local function MergeSortedUnique(a, b)
	local out, i, j = {}, 1, 1
	while i <= #a and j <= #b do
		local x, y = a[i], b[j]
		if x < y then
			out[#out + 1] = x
			i = i + 1
		elseif y < x then
			out[#out + 1] = y
			j = j + 1
		else
			out[#out + 1] = x
			i = i + 1
			j = j + 1
		end
	end
	for k = i, #a do out[#out + 1] = a[k] end
	for k = j, #b do out[#out + 1] = b[k] end
	return out
end

-- The last union, with the two lists it was made of: the same lists give the same array (BrowseIndex reads it on each join).
local knownKeysCache = nil ---@type { provider: string[], latest: string[], out: string[] }|nil

--- The item keys ("i:<id>") the player's data knows: the Agio Sync pricebook and the latest prices of the realm series, each
--- once, sorted. It lists the items only (the browse mode's offline index); every price is still read through this engine.
--- The array is shared while the two lists it is made of do not change: callers read it and do not change it.
---@return string[]
function PriceEngine.GetKnownItemKeys()
	local provider = {}
	local adapter = ProviderAdapter()
	if adapter and type(adapter.GetAllItemKeys) == "function" then
		provider = adapter.GetAllItemKeys() or {}
	end
	local latest = {}
	if Agio.PriceLatest and type(Agio.PriceLatest.Keys) == "function" then
		latest = Agio.PriceLatest.Keys() or {}
	end
	if knownKeysCache and knownKeysCache.provider == provider and knownKeysCache.latest == latest then
		return knownKeysCache.out
	end
	local out = MergeSortedUnique(SortedUniqueKeys(provider), SortedUniqueKeys(latest))
	knownKeysCache = { provider = provider, latest = latest, out = out }
	return out
end

--- Every item the provider reports as sold in the region (or in `houseKey` when it is not the player's own house), most
--- units sold per day first. No price filter: the list is the most traded items, and the UI decides what to show. Each
--- entry: key ("i:<id>"), salesPerDay, lowest (the row's price: the latest cheapest reading of the item, nil when unknown)
--- and market (nil when the market value is unknown).
--- The ranking is cached per provider data load (the adapter's data version), but lowest and market are read at use
--- time, so a Full Scan shows in the entries at once. Callers must not change the entries.
--- It is normally ready from WarmTopSellers; when it is not, the ranking is built here and any running warm-up dropped.
---@param houseKey string|nil
---@return table[]
function PriceEngine.GetTopSellers(houseKey)
	local house = OtherHouseKey(houseKey)
	local adapter = ProviderAdapter()
	if not adapter or not CanRank(adapter, house) then
		return {}
	end
	-- Resolve pending scope or lazy houses loads first, so the version read after it is the current one.
	ResolveRankingKeys(adapter, house)
	local version = adapter.GetDataVersion()
	local cached = RankingCache(house)
	if cached and cached.version == version then
		return cached.list
	end
	-- The dropped warm-up's waiting callbacks get the ranking built here.
	local currentWarm = RankingWarmUp(house)
	local callbacks = currentWarm and currentWarm.callbacks or {}
	SetRankingWarmUp(house, nil)
	return BuildTopSellers(adapter, version, callbacks, house)
end

--- Whether the provider has units sold per day for at least one item (Agio Sync or the desktop app; or the house's own
--- sales data when `houseKey` is not the player's own house): the question the "Más vendidos" view asks before it is
--- offered. It is answered from the ranking cached for the current provider data version, whose entries are exactly those
--- items, so the answer is a yes or a no at once. While that ranking is not built yet, the chunked warm-up builds it
--- (WarmTopSellers), and the answer is nil until then: onReady runs when the ranking is ready, and the question is asked
--- again. Without a provider the answer is false.
---@param onReady fun()|nil
---@param houseKey string|nil
---@return boolean|nil
function PriceEngine.HasSalesData(onReady, houseKey)
	local house = OtherHouseKey(houseKey)
	local adapter = ProviderAdapter()
	if not adapter or not CanRank(adapter, house) then
		return false
	end
	ResolveRankingKeys(adapter, house)
	local version = adapter.GetDataVersion()
	local cached = RankingCache(house)
	if not (cached and cached.version == version) then
		PriceEngine.WarmTopSellers(onReady, house)
	end
	-- A synchronous warm-up (the offline tests, a client without the timer) has built the ranking by now.
	cached = RankingCache(house)
	if cached and cached.version == version then
		return #cached.list > 0
	end
	return nil
end


--- Test seam: forgets the in-session ranking and any warm-up, as a new session starts.
function PriceEngine.ResetForTests()
	topSellers = nil
	warmUp = nil
	houseTopSellers = {}
	houseWarmUps = {}
end

--- What one unit is worth when sold: the reference on the "auction" channel (the AH cut applies), otherwise the
--- NPC sell price on the "npc" channel. copper is 0 and channel nil when neither exists.
---@param itemKey string|number|table
---@param opts table|nil  nowDay, maxAgeDays (see GetReference)
---@return number copper
---@return string|nil channel  "auction" | "npc"
---@return number|nil ageDays
function PriceEngine.GetSellValue(itemKey, opts)
	local ref, age = PriceEngine.GetReference(itemKey, opts)
	if ref then
		return ref, "auction", age
	end
	local info = PriceEngine.GetVendorInfo(itemKey)
	if info.sell > 0 then
		return info.sell, "npc", nil
	end
	return 0, nil, nil
end

--- What one unit costs to acquire: the cheaper of the NPC buy price (when an NPC sells the item) and the reference;
--- whichever exists when only one does. copper is 0 and channel nil when neither exists.
--- opts.vendorBuyFallback: an extra NPC buy price (for example a static DB price); the lower positive price wins.
---@param itemKey string|number|table
---@param opts table|nil  nowDay, maxAgeDays, vendorBuyFallback
---@return number copper
---@return string|nil channel  "npc" | "auction"
---@return number|nil ageDays
function PriceEngine.GetCostValue(itemKey, opts)
	local o = opts or {}
	local npc = PriceEngine.GetVendorInfo(itemKey).buy
	local fallback = Positive(o.vendorBuyFallback)
	if fallback and (npc <= 0 or fallback < npc) then
		npc = fallback
	end
	local ref, age = PriceEngine.GetReference(itemKey, o)
	if npc > 0 and (not ref or npc <= ref) then
		return npc, "npc", nil
	end
	if ref then
		return ref, "auction", age
	end
	return 0, nil, nil
end

--- Values owned units (Agio.Inventory.GetTotals) at the reference price. This is the only place where a count becomes
--- money; it reads prices only through GetReference. An item with no reference price counts 0.
---@param totals table<string, number>  itemKey -> units
---@param opts table|nil  nowDay, maxAgeDays (see GetReference)
---@return number copper
function PriceEngine.ValueUnits(totals, opts)
	local copper = 0
	for key, n in pairs(totals or {}) do
		local units = math.max(0, math.floor(tonumber(n) or 0))
		if units > 0 then
			local ref = PriceEngine.GetReference(key, opts)
			if ref then
				copper = copper + ref * units
			end
		end
	end
	return copper
end

--- NPC prices of an item: `sell` (what an NPC pays) and `buy` (what an NPC charges). 0 means unknown.
---@param itemKey string|number|table
---@return table { sell, buy }
function PriceEngine.GetVendorInfo(itemKey)
	local key = NormalizeKey(itemKey)
	if not key then
		return { sell = 0, buy = 0 }
	end
	local sell, buy = VendorPrices(ExtractItemId(key))
	return { sell = sell or 0, buy = buy or 0 }
end

--- Units sold per day and where the figure comes from ("provider"); nil, nil when none is known.
---@param itemKey string|number|table
---@return number|nil salesPerDay
---@return string|nil source
function PriceEngine.GetDemand(itemKey)
	local key = NormalizeKey(itemKey)
	local demand = key and DemandRecord(key) or nil
	if demand and demand.salesPerDay then
		return demand.salesPerDay, demand.source
	end
	return nil, nil
end

--- Threshold under which a known sales rate is marked slow (#216).
PriceEngine.SLOW_SALES_PER_DAY = 1

--- True only when `salesPerDay` is known (positive number) and strictly below SLOW_SALES_PER_DAY (1).
--- Unknown (`nil` or `<= 0`) is never slow (#216).
---@param salesPerDay number|nil
---@return boolean
function PriceEngine.IsSlowSeller(salesPerDay)
	local n = tonumber(salesPerDay)
	return n ~= nil and n > 0 and n < PriceEngine.SLOW_SALES_PER_DAY
end

--- Minimum distinct days, dates per weekday, and spread (% of average) for best-time recommendations (#217).
PriceEngine.BEST_TIME_MIN_DAYS = 14
PriceEngine.BEST_TIME_MIN_HOUR_DAYS = 3
PriceEngine.BEST_TIME_MIN_WEEKDAY_DATES = 2
PriceEngine.BEST_TIME_MIN_SPREAD_PCT = 3

local function BestTimePointPrice(pt)
	if type(pt) ~= "table" then
		return nil
	end
	if type(pt.typical) == "number" and pt.typical > 0 then
		return pt.typical
	end
	if type(pt.lowest) == "number" and pt.lowest > 0 then
		return pt.lowest
	end
	return nil
end

-- Exact weekday of a stored UTC day key (1970-01-01 was Thursday = 5 in Lua wday where Sunday = 1).
-- Keeps the stored UTC day's weekday so daily points never shift across time zones (#217).
local function StoredWeekdayOfDayKey(dayKey)
	return ((math.floor(dayKey) + 4) % 7) + 1
end

local function PctDelta(value, avg)
	if type(avg) ~= "number" or avg <= 0 then
		return 0
	end
	return math.floor(((value - avg) / avg) * 100 + 0.5)
end

local function LocalHourKeyOf(hourKey)
	local sec = math.floor(hourKey) * 3600
	local off = 0
	if Agio.LocalTime and type(Agio.LocalTime.OffsetSec) == "function" then
		off = Agio.LocalTime.OffsetSec(sec)
	end
	return math.floor((sec + off) / 3600)
end

--- Best weekday and 6-hour window to buy and sell from real stored prices only (#217).
--- Daily points keep the weekday of their stored UTC day key (1..7, Sunday = 1) and require at least 2 distinct dates per
--- weekday to compete. 6-hour buckets (0..3 for 00-06..18-24) use the local clock. When best and worst differ by less than
--- BEST_TIME_MIN_SPREAD_PCT (3%) of the average, the corresponding *Flat flag is set instead of recommending a time.
--- Handles both History365 schema 4 and pricebook_history through GetSeries.
---@param itemKey string|number|table
---@param nowDay number|nil
---@param nowHour number|nil
---@return table
function PriceEngine.GetBestTime(itemKey, nowDay, nowHour)
	local result = {
		hasDays = false,
		daysFlat = false,
		dayCount = 0,
		minDays = PriceEngine.BEST_TIME_MIN_DAYS,
		buyDay = nil,
		buyDayPct = nil,
		sellDay = nil,
		sellDayPct = nil,
		hasHours = false,
		hoursFlat = false,
		hourDayCount = 0,
		minHourDays = PriceEngine.BEST_TIME_MIN_HOUR_DAYS,
		buyBucket = nil,
		buyBucketPct = nil,
		sellBucket = nil,
		sellBucketPct = nil,
	}
	local key = NormalizeKey(itemKey)
	if not key then
		return result
	end

	-- Weekdays from real daily points (90D).
	local daily = PriceEngine.GetSeries(key, "90D", nowDay, nowHour)
	local seenDays = {}
	local daySum, dayCnt = {}, {}
	local totalSum, totalCnt = 0, 0
	for i = 1, #daily do
		local pt = daily[i]
		local price = BestTimePointPrice(pt)
		local at = tonumber(pt and pt.at)
		if price and at then
			local dayKey = math.floor(at)
			if not seenDays[dayKey] then
				seenDays[dayKey] = true
				result.dayCount = result.dayCount + 1
				local wday = StoredWeekdayOfDayKey(dayKey)
				daySum[wday] = (daySum[wday] or 0) + price
				dayCnt[wday] = (dayCnt[wday] or 0) + 1
				totalSum = totalSum + price
				totalCnt = totalCnt + 1
			end
		end
	end
	if result.dayCount >= PriceEngine.BEST_TIME_MIN_DAYS and totalCnt > 0 then
		local avg = totalSum / totalCnt
		local minDay, minAvg, maxDay, maxAvg = nil, nil, nil, nil
		for wday = 1, 7 do
			if dayCnt[wday] and dayCnt[wday] >= PriceEngine.BEST_TIME_MIN_WEEKDAY_DATES then
				local wAvg = daySum[wday] / dayCnt[wday]
				if minAvg == nil or wAvg < minAvg then
					minAvg, minDay = wAvg, wday
				end
				if maxAvg == nil or wAvg > maxAvg then
					maxAvg, maxDay = wAvg, wday
				end
			end
		end
		if minDay and maxDay then
			local spreadPct = (avg > 0) and (((maxAvg - minAvg) / avg) * 100) or 0
			if spreadPct < PriceEngine.BEST_TIME_MIN_SPREAD_PCT then
				result.daysFlat = true
			else
				result.hasDays = true
				result.buyDay = minDay
				result.buyDayPct = PctDelta(minAvg, avg)
				result.sellDay = maxDay
				result.sellDayPct = PctDelta(maxAvg, avg)
			end
		end
	end

	-- 6-hour buckets from real 7D points (each point is one 6-hour bucket).
	local hourly = PriceEngine.GetSeries(key, "7D", nowDay, nowHour)
	local seenLocalDays = {}
	local bucketSum, bucketCnt = {}, {}
	local hTotalSum, hTotalCnt = 0, 0
	for i = 1, #hourly do
		local pt = hourly[i]
		local price = BestTimePointPrice(pt)
		local at = tonumber(pt and pt.at)
		if price and at then
			local lh = LocalHourKeyOf(at)
			local lDay = math.floor(lh / 24)
			if not seenLocalDays[lDay] then
				seenLocalDays[lDay] = true
				result.hourDayCount = result.hourDayCount + 1
			end
			local bucket = math.floor((lh % 24) / 6)
			bucketSum[bucket] = (bucketSum[bucket] or 0) + price
			bucketCnt[bucket] = (bucketCnt[bucket] or 0) + 1
			hTotalSum = hTotalSum + price
			hTotalCnt = hTotalCnt + 1
		end
	end
	if result.hourDayCount >= PriceEngine.BEST_TIME_MIN_HOUR_DAYS and hTotalCnt > 0 then
		local avg = hTotalSum / hTotalCnt
		local minB, minAvg, maxB, maxAvg = nil, nil, nil, nil
		for b = 0, 3 do
			if bucketCnt[b] and bucketCnt[b] > 0 then
				local bAvg = bucketSum[b] / bucketCnt[b]
				if minAvg == nil or bAvg < minAvg then
					minAvg, minB = bAvg, b
				end
				if maxAvg == nil or bAvg > maxAvg then
					maxAvg, maxB = bAvg, b
				end
			end
		end
		if minB ~= nil and maxB ~= nil then
			local spreadPct = (avg > 0) and (((maxAvg - minAvg) / avg) * 100) or 0
			if spreadPct < PriceEngine.BEST_TIME_MIN_SPREAD_PCT then
				result.hoursFlat = true
			else
				result.hasHours = true
				result.buyBucket = minB
				result.buyBucketPct = PctDelta(minAvg, avg)
				result.sellBucket = maxB
				result.sellBucketPct = PctDelta(maxAvg, avg)
			end
		end
	end

	return result
end

--- Window and minimum sale count for the player's own sales per day (#224).
PriceEngine.OWN_SALES_DAYS = 14
PriceEngine.OWN_SALES_MIN_COUNT = 3

-- Registered lazily by the optional accounting module so the core never names it directly.
---@type (fun(fromDay: integer, toDay: integer): table[]|nil)|nil
local ownSalesReader = nil

--- Registers (or clears with nil) the reader that returns sale entries between two local day numbers.
---@param reader (fun(fromDay: integer, toDay: integer): table[]|nil)|nil
function PriceEngine.RegisterOwnSalesReader(reader)
	if reader == nil or type(reader) == "function" then
		ownSalesReader = reader
	end
end

--- The player's own units sold per day over the last 14 local days, from 3 sales up (#224).
--- Reads only through the registered reader; never loads accounting (#242).
--- AccountingLedger has no per-sale unique ID (mail deduplication runs upstream in acc.soldMails), so every
--- `kind == "sale"` ledger row is counted, including two real sales of the same item, amount and buyer in the same second.
---@param itemKey string|number|table
---@param nowSec number|nil
---@return number|nil salesPerDay
---@return integer saleCount
function PriceEngine.GetOwnSalesPerDay(itemKey, nowSec)
	local key = NormalizeKey(itemKey)
	if not key or not ownSalesReader then
		return nil, 0
	end
	local now = type(nowSec) == "number" and nowSec or NowSec()
	local localTime = Agio.LocalTime
	local today = (localTime and type(localTime.DayOf) == "function")
		and localTime.DayOf(now)
		or math.floor(now / 86400)
	local fromDay = today - (PriceEngine.OWN_SALES_DAYS - 1)
	local entries = ownSalesReader(fromDay, today)
	if type(entries) ~= "table" then
		return nil, 0
	end
	local count, units = 0, 0
	for i = 1, #entries do
		local e = entries[i]
		if type(e) == "table" and e.kind == "sale" and NormalizeKey(e.itemKey) == key then
			count = count + 1
			units = units + math.max(0, tonumber(e.qty) or 0)
		end
	end
	if count < PriceEngine.OWN_SALES_MIN_COUNT then
		return nil, count
	end
	return units / PriceEngine.OWN_SALES_DAYS, count
end

-- The pricebook history points of one chart range, for the history module to fill the hours or days it has no own sample
-- for: hourly points for 1D and 7D (the market price only, as the stored hourly samples), daily points for 14D to 90D.
-- Each point has `at` (its hour or day key). Empty when the item has no history.
---@param key string
---@param range string
---@return table[]
local function HistoryFill(key, range)
	local out = {}
	local history = ReadHistory(key)
	if not history then
		return out
	end
	if range == "1D" or range == "7D" then
		for _, p in ipairs(history.hourly) do
			if p.lowest or p.typical then
				out[#out + 1] = { at = p.key, lowest = p.lowest, typical = p.typical }
			end
		end
	elseif range == "14D" or range == "30D" or range == "60D" or range == "90D" then
		for _, p in ipairs(history.daily) do
			if p.lowest or p.typical then
				out[#out + 1] = { at = p.key, lowest = p.lowest, typical = p.typical }
			end
		end
	end
	return out
end

-- Imported chart points of one range, kept separate from the pricebook fill so an imported value is never averaged with
-- another source and carries lowestFrom / typicalFrom.
---@param key string
---@param range string
---@return table[] points, string|nil importedFrom
local function ImportFill(key, range)
	if not ImportsActive() then
		return {}, nil
	end
	local own = Agio.AH and type(Agio.AH.PlayerHouseKey) == "function" and Agio.AH.PlayerHouseKey() or nil
	if not own then
		return {}, nil
	end
	local res = Agio.Imports.GetPoints(own, key)
	if not res then
		return {}, nil
	end
	local out = {}
	if range == "1D" or range == "7D" then
		for _, p in ipairs(res.hourly or {}) do
			if p.lowest or p.typical then
				out[#out + 1] = { at = p.key, lowest = p.lowest, typical = p.typical }
			end
		end
	elseif range == "14D" or range == "30D" or range == "60D" or range == "90D" then
		for _, p in ipairs(res.daily or {}) do
			if p.lowest or p.typical then
				out[#out + 1] = { at = p.key, lowest = p.lowest, typical = p.typical }
			end
		end
	end
	if #out == 0 then
		return {}, nil
	end
	return out, res.importedFrom
end

--- Whether the pricebook history holds a point of the item in the active series, in this session. The item chart's request
--- button reads it to tell whether a requested history is still to come after the next /reload.
---@param itemKey string|number|table
---@return boolean
function PriceEngine.HasPricebookHistory(itemKey)
	local key = NormalizeKey(itemKey)
	local history = key and ReadHistory(key) or nil
	return history ~= nil and (#history.hourly > 0 or #history.daily > 0)
end

--- Whether the active pricebook history covers every item (all_items = true), so per-item requests are unnecessary.
---@return boolean
function PriceEngine.IsHistoryAllItems()
	local adapter = ProviderAdapter()
	return adapter ~= nil and type(adapter.IsHistoryAllItems) == "function" and adapter.IsHistoryAllItems() == true
end

--- Ensures the load-on-demand Agio_History addon is loaded when available.
---@param reason string|nil
---@return boolean
function PriceEngine.EnsureHistory(reason)
	if Agio.HistoryStore and Agio.HistoryStore.Ensure then
		return Agio.HistoryStore.Ensure(reason or "chart.series")
	end
	return Agio.History365 ~= nil
end

-- Hourly ranges: "1D" has one slot per hour of the last 24 hours, "7D" one slot per 6-hour bucket of the last 7 days.
local HOURLY_SLOTS_1D = 24
local BUCKETS_7D = 28
local BUCKET_HOURS = 6
local DAILY_WINDOWS = { ["14D"] = 14, ["30D"] = 30, ["60D"] = 60, ["90D"] = 90 }

-- Local clock offset of a UTC instant, in seconds modulo one day (0 when the client has no date()). The local time of day
-- comes from date(); the UTC time of day comes from the instant itself.
---@param utcSec number
---@return number
local function LocalOffset(utcSec)
	if type(_G.date) ~= "function" then
		return 0
	end
	local hhmm = tonumber(_G.date("%H%M", utcSec)) or 0
	local localOfDay = math.floor(hhmm / 100) * 3600 + (hhmm % 100) * 60
	return (localOfDay - (utcSec % 86400)) % 86400
end

-- The local hour count of a UTC hour key: its local hour of day is the count % 24 and its local day is floor(count / 24).
---@param hour number
---@return number
local function LocalHour(hour)
	local utcSec = hour * 3600
	return math.floor((utcSec + LocalOffset(utcSec)) / 3600)
end

-- "HH:00" on the local day of now, "d-N HHh" on an older local day (lh and nowLh are local hour counts).
---@param lh number
---@param nowLh number
---@return string
local function SlotLabel(lh, nowLh)
	local hourOfDay = lh % 24
	local daysAgo = math.floor(nowLh / 24) - math.floor(lh / 24)
	if daysAgo <= 0 then
		return string.format("%02d:00", hourOfDay)
	end
	return string.format(Text("chart_label_days_hours", "d-%d %02dh"), daysAgo, hourOfDay)
end

-- The local day of a point relative to the local day of now: "Today" or "-Nd" (lh and nowLh are local hour counts).
---@param lh number
---@param nowLh number
---@return string
local function DayAxisLabel(lh, nowLh)
	local dayDelta = math.floor(nowLh / 24) - math.floor(lh / 24)
	if dayDelta <= 0 then
		return Text("chart_today", "Today")
	end
	return string.format(Text("chart_days_ago", "-%dd"), dayDelta)
end

-- The hourly chart series, built once for both paths (History365 with its own samples, the pricebook fallback without them).
--   own:  hour key -> the player's own market price of that hour (History365 only)
--   fill: pricebook hourly points { at, lowest, typical }
-- A stored own market price wins over the pricebook market price of its hour; the lowest always comes from the pricebook.
-- "1D": one slot per hour of the 24 hours that end with the current hour (now-23 .. now, the current hour at the right edge).
-- "7D": one slot per 6-hour bucket of the local clock (00, 06, 12, 18) over the 28 buckets that end with the current one.
--       A bucket's lowest is the minimum of its hours' lowest; its typical is the average of its hours' market prices,
--       rounded to the copper.
-- A slot with no real reading is a gap: it keeps at, label and axisLabel (7D) but has no lowest or typical. When no slot
-- holds a reading at all the result is {} (the empty state).
---@param own table|nil        hour key -> market price
---@param fill table[]|nil     { at, lowest, typical } by hour key
---@param range string         "1D" | "7D"
---@param nowHour number|nil   UTC hour key of now (defaults to the client clock)
---@param importFill table[]|nil  optional imported hourly points (never averaged with another source)
---@param importFrom string|nil   name of the import addon filling empty fields
---@return table[]
local function BuildHourlySeries(own, fill, range, nowHour, importFill, importFrom)
	local slots = (range == "1D") and HOURLY_SLOTS_1D or ((range == "7D") and BUCKETS_7D or nil)
	if not slots then
		return {}
	end
	local now = nowHour or HourKey()

	-- The reading of each hour: the own market price first, then the pricebook lowest and market where still empty.
	local readings = {}
	for hour, market in pairs(own or {}) do
		if type(market) == "number" and market > 0 then
			readings[hour] = { typical = market }
		end
	end
	for _, pt in ipairs(fill or {}) do
		local cell = readings[pt.at] or {}
		readings[pt.at] = cell
		cell.lowest = cell.lowest or pt.lowest
		cell.typical = cell.typical or pt.typical
	end
	-- Imported points only fill fields that have no reading from own or pricebook.
	if importFill and #importFill > 0 then
		for _, pt in ipairs(importFill) do
			local cell = readings[pt.at]
			if not cell then
				cell = {}
				readings[pt.at] = cell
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

	local nowLh = LocalHour(now)
	local out = {}
	local valued = false
	if range == "1D" then
		for i = 1, slots do
			local hour = now - slots + i
			local cell = readings[hour] or {}
			out[#out + 1] = {
				at = hour,
				label = SlotLabel(LocalHour(hour), nowLh),
				lowest = cell.lowest,
				typical = cell.typical,
				lowestFrom = cell.lowestFrom,
				typicalFrom = cell.typicalFrom,
			}
			valued = valued or cell.lowest ~= nil or cell.typical ~= nil
		end
	else
		local nowBucket = math.floor(nowLh / BUCKET_HOURS)
		local firstBucket = nowBucket - slots + 1
		local lowestOf, sumOf, countOf = {}, {}, {}
		local impLowestOf, impSumOf, impCountOf = {}, {}, {}
		for hour, cell in pairs(readings) do
			if hour <= now then
				local bucket = math.floor(LocalHour(hour) / BUCKET_HOURS)
				if bucket >= firstBucket and bucket <= nowBucket then
					if cell.lowest ~= nil then
						if cell.lowestFrom then
							if impLowestOf[bucket] == nil or cell.lowest < impLowestOf[bucket] then
								impLowestOf[bucket] = cell.lowest
							end
						elseif lowestOf[bucket] == nil or cell.lowest < lowestOf[bucket] then
							lowestOf[bucket] = cell.lowest
						end
					end
					if cell.typical ~= nil then
						if cell.typicalFrom then
							impSumOf[bucket] = (impSumOf[bucket] or 0) + cell.typical
							impCountOf[bucket] = (impCountOf[bucket] or 0) + 1
						else
							sumOf[bucket] = (sumOf[bucket] or 0) + cell.typical
							countOf[bucket] = (countOf[bucket] or 0) + 1
						end
					end
				end
			end
		end
		for bucket = firstBucket, nowBucket do
			local lh = bucket * BUCKET_HOURS
			local lowest = lowestOf[bucket]
			local lowestFrom = nil
			if lowest == nil and impLowestOf[bucket] ~= nil then
				lowest = impLowestOf[bucket]
				lowestFrom = importFrom
			end
			local typical = nil
			local typicalFrom = nil
			if countOf[bucket] then
				typical = math.floor(sumOf[bucket] / countOf[bucket] + 0.5)
			elseif impCountOf[bucket] then
				typical = math.floor(impSumOf[bucket] / impCountOf[bucket] + 0.5)
				typicalFrom = importFrom
			end
			out[#out + 1] = {
				at = lh - math.floor(LocalOffset(lh * 3600) / 3600),
				label = SlotLabel(lh, nowLh),
				axisLabel = DayAxisLabel(lh, nowLh),
				lowest = lowest,
				typical = typical,
				lowestFrom = lowestFrom,
				typicalFrom = typicalFrom,
			}
			valued = valued or lowest ~= nil or typical ~= nil
		end
	end
	if not valued then
		return {}
	end
	return out
end
PriceEngine.BuildHourlySeries = BuildHourlySeries

-- Formats pricebook history points when Agio_History is not loaded yet.
---@param fill table[]
---@param range string
---@param nowDay number|nil
---@param nowHour number|nil
---@param importFill table[]|nil
---@param importFrom string|nil
---@return table[]
local function BuildFallbackSeries(fill, range, nowDay, nowHour, importFill, importFrom)
	if range == "1D" or range == "7D" then
		return BuildHourlySeries({}, fill, range, nowHour, importFill, importFrom)
	end

	local window = DAILY_WINDOWS[range]
	if not window then
		return {}
	end
	local today = nowDay or TodayKey()
	local cutoff = today - window
	local byDay = {}
	for _, pt in ipairs(fill) do
		if pt.at >= cutoff and pt.at <= today and byDay[pt.at] == nil then
			byDay[pt.at] = { lowest = pt.lowest, typical = pt.typical }
		end
	end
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
		local label = (delta == 0) and Text("chart_today", "Today")
			or string.format(Text("chart_days_ago", "-%dd"), delta)
		local value = byDay[day]
		out[#out + 1] = {
			at = day,
			label = label,
			lowest = value.lowest,
			typical = value.typical,
			lowestFrom = value.lowestFrom,
			typicalFrom = value.typicalFrom,
			longTerm = nil,
		}
	end
	return out
end

--- Series for charts (History365 owns the local storage; pricebook history fills gaps and also serves when History365 is not loaded).
--- Optional imported points from Agio.Imports fill only empty fields (lowestFrom / typicalFrom) and are never averaged with other sources.
--- Only real readings: no interpolated or invented value.
--- "1D" gives 24 points, one per hour of the 24 hours ending with the current hour (the right edge is the current hour).
--- "7D" gives 28 points, one per 6-hour bucket of the local clock (00, 06, 12, 18) over the last 7 days: the bucket's lowest is the
--- minimum of its hours' lowest and its typical is the average of its hours' market prices (see BuildHourlySeries).
--- An hour or a bucket with no reading is a gap: its point keeps at, label and axisLabel but has no lowest or typical.
--- "14D", "30D", "60D" and "90D" are one point per day with a reading. Any other range gives {}. A series with no reading at all is {}.
--- With fewer than 2 points that carry a reading, a chart shows its empty state.
---@param itemKey string|number|table
---@param range string  "1D" | "7D" | "14D" | "30D" | "60D" | "90D"
---@param nowDay number|nil   UTC day key for the daily ranges
---@param nowHour number|nil  UTC hour key for the hourly ranges (defaults to the client clock)
---@return table[]
function PriceEngine.GetSeries(itemKey, range, nowDay, nowHour)
	local key = NormalizeKey(itemKey)
	local fill = key and HistoryFill(key, range) or {}
	local importFill, importFrom = nil, nil
	if key then
		importFill, importFrom = ImportFill(key, range)
	end
	local hasImport = importFill ~= nil and #importFill > 0
	local H = Agio.History365
	if H and H.GetSeries then
		if hasImport then
			return H.GetSeries(itemKey, range, nowDay, nowHour, fill, importFill, importFrom)
		end
		return H.GetSeries(itemKey, range, nowDay, nowHour, fill)
	end
	if not key or (#fill == 0 and not hasImport) then
		return {}
	end
	return BuildFallbackSeries(fill, range, nowDay, nowHour, hasImport and importFill or nil, importFrom)
end

---Units sold per day as text ("142/d"), or the em dash when there is no demand. Accepts the demand table or a number.
---@param demandOrPerDay table|number|nil
---@return string
function PriceEngine.FormatDemandDaily(demandOrPerDay)
	local perDay = nil
	if type(demandOrPerDay) == "table" then
		perDay = demandOrPerDay.salesPerDay
	else
		perDay = demandOrPerDay
	end
	return DailyText(perDay)
end

---Units sold per hour as text ("5.2/h"), or the em dash when there is no demand.
---@param perHour number|nil
---@return string
function PriceEngine.FormatDemandHourly(perHour)
	return HourlyText(perHour)
end

---Day and hour demand as one text ("124/d · 5.2/h"); daily only when asked for ("124/d").
---@param demand table|number|nil
---@param dailyOnlyOrPerHour boolean|number|nil
---@param dailyOnly boolean|nil
---@return string
function PriceEngine.FormatDemand(demand, dailyOnlyOrPerHour, dailyOnly)
	if type(demand) == "number" then
		if demand <= 0 then
			return DEMAND_EMPTY
		end
		if dailyOnly == true then
			return DailyText(demand)
		end
		local perHour = (type(dailyOnlyOrPerHour) == "number" and dailyOnlyOrPerHour > 0)
			and dailyOnlyOrPerHour or (demand / 24)
		return DailyText(demand) .. DEMAND_SEPARATOR .. HourlyText(perHour)
	end
	if type(demand) ~= "table" or type(demand.salesPerDay) ~= "number" or demand.salesPerDay <= 0 then
		return DEMAND_EMPTY
	end
	local perDay = demand.salesPerDay
	if dailyOnlyOrPerHour == true or dailyOnly == true then
		return DailyText(perDay)
	end
	local perHour = (type(demand.soldPerHour) == "number" and demand.soldPerHour > 0)
		and demand.soldPerHour or (perDay / 24)
	return DailyText(perDay) .. DEMAND_SEPARATOR .. HourlyText(perHour)
end

return PriceEngine
