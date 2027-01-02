-- Arbitrage rules (Agio.Deals.Model): what to buy in one auction house and resell in the other, and the profit after the
-- house cut. Pure: no frames, nothing is written to saved data, and every price is read through Agio.PriceEngine.
--   Directions: neutral -> own (buy at the neutral house, resell at the player's faction house) and own -> neutral.
--   Current listing (HasCurrentListing): a house side counts only when it has a real listing price (lowest) that is a positive
--     number, seen within the last 10 h (MAX_AGE_SEC), not gone in a later Full Scan or empty search (noListings), and not a
--     provider row that reports 0 listings. A house with only a typical (market value) and no current lowest has no listing.
--   Buy: the lowest of the source house, which must be a current listing. No current lowest, no row.
--   Sell: in the destination house, which must have a current listing: min(lowest, typical) when the house has a typical,
--     else the lowest (sellSource "lowest" | "typical"). The sell age is the lowest's age. No current listing, no row.
--   Net: the sell price after the destination's cut (Money.CutPctFor / Money.NetAfterCut). The deposit is not deducted.
--   Profit: net - buy. Margin: profit / buy. Only rows with profit > 0 are listed by StartBuild.
--   Current: a row is listed only when both its sides are current listings (BuildRow returns nil otherwise), so both prices
--     have an exact age of 10 h or less (IsCurrent).
-- The job that builds the rows runs in chunks (C_Timer) and runs at once when the client has no timer (offline tests).

local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.Deals = Agio.Deals or {}

-- A direction of the window: the house the item is bought in (from) and the one it is resold in (to).
---@class DealsDirection
---@field key string
---@field from string
---@field to string

-- One row of the list: the item's prices in the two houses of a direction (see Model.BuildRow for each field).
---@class DealsRow
---@field key string
---@field id number
---@field name string|nil
---@field buy number
---@field sell number
---@field sellSource string
---@field net number
---@field profit number
---@field margin number|nil
---@field salesPerDay number|nil
---@field ageSec number|nil
---@field stale boolean
---@field buyStale boolean
---@field sellStale boolean
---@field buyAgeSec number|nil
---@field sellAgeSec number|nil

-- The job of Model.StartBuild: Cancel stops it (its onDone never runs), IsRunning tells whether it still reads keys.
---@class DealsBuild
---@field Cancel fun()
---@field IsRunning fun(): boolean

local Model = {}
Agio.Deals.Model = Model

local LOG = "deals"
-- One build step processes at most this many keys and runs for at most this many seconds (about a quarter frame).
local STEP_KEYS = 100
local STEP_SEC = 0.004

-- The view of the window when it opens: most profitable first.
Model.DEFAULT_SORT = { by = "profit", descending = true }

local SORT_FIELDS = {
	buy = true, sell = true, net = true, profit = true, margin = true, sales = true, age = true, name = true,
}

-- The client clock in seconds (GetTime); 0 when the client has none.
local function Clock()
	if type(_G.GetTime) == "function" then
		return _G.GetTime()
	end
	return 0
end

-- The clock of a time budget, in seconds. GetTime does not move inside a frame, so a budget read from it never ends a step.
local function BudgetClock()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop() / 1000
	end
	return Clock()
end

local function HasTimer()
	local timer = _G.C_Timer
	return timer ~= nil and type(timer.After) == "function"
end

-- The item id of an "i:<id>" key (a number is taken as an id), nil for anything else.
local function ItemId(key)
	if type(key) == "number" then
		return key
	end
	if type(key) == "string" then
		local digits = key:match("^i:(%d+)")
		if digits then
			return tonumber(digits)
		end
	end
	return nil
end

local function Quote(itemKey, houseKey)
	local pe = Agio.PriceEngine
	if not pe or type(pe.GetHouseQuote) ~= "function" then
		return nil
	end
	return pe.GetHouseQuote(itemKey, houseKey)
end

-- A row is listed only while both of its prices are current: at most 10 hours old, each one.
Model.MAX_AGE_SEC = 10 * 3600
-- Duration shown for the estimated destination-house deposit line in the detail aside (#215).
Model.DEPOSIT_HOURS = 8

--- Estimated deposit in copper for posting 1 unit at `destHouse` for DEPOSIT_HOURS (8 h),
--- reusing Sell's deposit rule (Agio.AH.Post.CalculateDeposit, #259). The game calculates the deposit for the OPEN
--- auction house only, so this returns a value only when `destHouse` is the open house; otherwise nil ("sin dato").
--- Never changes profit or sort order (#215).
---@param row DealsRow|nil
---@param destHouse string|nil
---@return number|nil copper
function Model.EstimateDeposit(row, destHouse)
	if type(row) ~= "table" or not row.id or type(destHouse) ~= "string" then
		return nil
	end
	local ah = Agio.AH
	local openHouse = nil
	if ah and type(ah.GetOpenHouseKey) == "function" then
		openHouse = ah.GetOpenHouseKey()
	elseif ah and type(ah.GetOpenHouse) == "function" then
		openHouse = ah.GetOpenHouse()
	end
	if not openHouse or openHouse ~= destHouse then
		return nil
	end
	local post = ah and ah.Post
	if not post or type(post.CalculateDeposit) ~= "function" then
		return nil
	end
	local isCommodity = nil
	local api = ah and ah.Api
	if api and type(api.GetItemKeyInfo) == "function" and type(api.MakeItemKey) == "function" then
		local info = api.GetItemKeyInfo(api.MakeItemKey(row.id, 0, 0))
		if type(info) == "table" and type(info.isCommodity) == "boolean" then
			isCommodity = info.isCommodity
		end
	end
	if isCommodity == nil then
		-- Not known from the client yet (GetItemKeyInfo queues the request): never guess from maxStack.
		-- Only maxStack == 1 is guaranteed non-commodity when GetItemKeyInfo has no answer.
		local maxStack = Agio.ItemInfo and type(Agio.ItemInfo.MaxStack) == "function" and Agio.ItemInfo.MaxStack(row.id) or nil
		if maxStack == 1 then
			isCommodity = false
		else
			return nil
		end
	end
	local deposit, known = post.CalculateDeposit(nil, isCommodity, row.id, Model.DEPOSIT_HOURS, 1)
	if known == true and type(deposit) == "number" and deposit >= 0 then
		return deposit
	end
	return nil
end

--- True when a house quote is a current listing: its lowest is a positive price, seen within MAX_AGE_SEC (10 h) with an exact
--- age, the house has not been seen without the item since (noListings), and a provider row does not report 0 listings.
---@param q table|nil  a quote of Agio.PriceEngine.GetHouseQuote
---@return boolean
function Model.HasCurrentListing(q)
	if type(q) ~= "table" then
		return false
	end
	local lowest = q.lowest
	if type(lowest) ~= "number" or lowest <= 0 then
		return false
	end
	if q.lowestAgeSec == nil or q.lowestAgeSec > Model.MAX_AGE_SEC then
		return false
	end
	if q.noListings == true then
		return false
	end
	if q.lowestSource == "provider" and type(q.listings) == "number" and q.listings <= 0 then
		return false
	end
	return true
end

-- The sell price of a destination quote and where it comes from ("lowest" or "typical"): min(lowest, typical) when the house
-- has a typical, else the lowest. The caller has checked the quote with HasCurrentListing, so the lowest exists.
local function SellPrice(q)
	local lowest, typical = q.lowest, q.typical
	if typical ~= nil and lowest > typical then
		return typical, "typical"
	end
	return lowest, "lowest"
end

-- The older of two exact ages; nil when either side has no exact age.
local function OlderSec(a, b)
	if a == nil or b == nil then
		return nil
	end
	return math.max(a, b)
end

-- The exact age in seconds of the sell price: the destination's lowest age, in every case (the listing is what proves the
-- market; the typical is never the sell price alone).
local function SellAgeSec(q)
	return q.lowestAgeSec
end

--- The directions of the player: { key, from, to } for neutral -> own and own -> neutral, where own is the player's faction
--- house. An empty array when the faction house is not known.
---@return DealsDirection[]
function Model.Directions()
	local own = nil
	local AH = Agio.AH
	if AH and type(AH.PlayerHouseKey) == "function" then
		own = AH.PlayerHouseKey()
	end
	if own == nil then
		return {}
	end
	return {
		{ key = "neutral_to_own", from = "neutral", to = own },
		{ key = "own_to_neutral", from = own, to = "neutral" },
	}
end

--- The keys of the two directions, in the order Model.Directions returns them.
Model.DIRECTION_KEYS = { "neutral_to_own", "own_to_neutral" }

--- True when a direction is on in the preference map (dealsDirections): every direction not saved as false is on, and a
--- missing map means every direction is on.
---@param prefs table|nil  { neutral_to_own = boolean, own_to_neutral = boolean }
---@param key string
---@return boolean
function Model.DirectionOn(prefs, key)
	return type(prefs) ~= "table" or prefs[key] ~= false
end

--- The directions the player keeps on: the entries of `directions` whose key is on in `prefs` (the dealsDirections map). A map
--- with none on reads as all on (the configuration window never saves that: it refuses to turn off the last one).
---@param directions DealsDirection[]  Model.Directions()
---@param prefs table|nil  { neutral_to_own = boolean, own_to_neutral = boolean }
---@return DealsDirection[]
function Model.EnabledDirections(directions, prefs)
	local list = directions or {}
	local out = {}
	for i = 1, #list do
		if Model.DirectionOn(prefs, list[i].key) then
			out[#out + 1] = list[i]
		end
	end
	if #out == 0 then
		for i = 1, #list do
			out[#out + 1] = list[i]
		end
	end
	return out
end

--- True when the direction `key` can be turned off: another direction stays on in `prefs`. The last direction on cannot.
---@param prefs table  the dealsDirections map
---@param key string
---@return boolean
function Model.CanDisableDirection(prefs, key)
	for i = 1, #Model.DIRECTION_KEYS do
		local other = Model.DIRECTION_KEYS[i]
		if other ~= key and Model.DirectionOn(prefs, other) then
			return true
		end
	end
	return false
end

--- The direction the window shows when it opens: the one whose key is `prefKey` among `enabled` (the list of
--- Model.EnabledDirections), else the first enabled one. nil when `enabled` is empty.
---@param enabled DealsDirection[]
---@param prefKey string|nil  the dealsOpenDirection preference
---@return DealsDirection|nil
function Model.OpenDirection(enabled, prefKey)
	local list = enabled or {}
	for i = 1, #list do
		if list[i].key == prefKey then
			return list[i]
		end
	end
	return list[1]
end

--- The tab the window shows when it opens: "components", "equipment" or "others" (any other value reads as "others").
---@param prefValue string|nil  the dealsOpenKind preference
---@return string
function Model.OpenKind(prefValue)
	if prefValue == "components" or prefValue == "equipment" then
		return prefValue
	end
	return "others"
end

--- The row of one item in one direction, or nil when either house of the row has no current listing (HasCurrentListing fails
--- on the buy quote or on the sell quote). The sell price is min(lowest, typical) of the destination, or its lowest when it has
--- no typical. The row is returned even when its profit is 0 or less (callers filter it with IsCurrent and profit > 0). Fields:
---   key ("i:<id>"), id, buy, sell, sellSource ("lowest" | "typical"), net, profit, margin (fraction of the buy price),
---   salesPerDay (nil when unknown), ageSec (the older of buyAgeSec and sellAgeSec; nil when either has no exact age),
---   stale (the buy lowest or the sell lowest is stale), buyStale, sellStale, buyAgeSec and sellAgeSec (exact ages in
---   seconds of the buy lowest and of the sell lowest, nil when a price has no exact time).
---@param itemKey string|number  "i:<id>"
---@param fromHouse string  "horde" | "alliance" | "neutral": where the item is bought
---@param toHouse string  "horde" | "alliance" | "neutral": where it is resold
---@return DealsRow|nil
function Model.BuildRow(itemKey, fromHouse, toHouse)
	local id = ItemId(itemKey)
	if id == nil then
		return nil
	end
	local key = "i:" .. tostring(id)
	local buyQ = Quote(key, fromHouse)
	if buyQ == nil or not Model.HasCurrentListing(buyQ) then
		return nil
	end
	local sellQ = Quote(key, toHouse)
	if sellQ == nil or not Model.HasCurrentListing(sellQ) then
		return nil
	end
	local sell, sellSource = SellPrice(sellQ)

	local buy = buyQ.lowest
	local net = Agio.Money.NetAfterCut(sell, Agio.Money.CutPctFor(toHouse))
	local profit = net - buy
	local margin = nil
	if buy > 0 then
		margin = profit / buy
	end

	local buyStale = buyQ.lowestStale == true
	local sellStale = false
	if sellSource == "lowest" then
		sellStale = sellQ.lowestStale == true
	end
	local stale = buyStale or sellStale
	local buyAgeSec = buyQ.lowestAgeSec
	local sellAgeSec = SellAgeSec(sellQ)

	return {
		key = key,
		id = id,
		buy = buy,
		sell = sell,
		sellSource = sellSource,
		net = net,
		profit = profit,
		margin = margin,
		salesPerDay = sellQ.salesPerDay,
		ageSec = OlderSec(buyAgeSec, sellAgeSec),
		stale = stale,
		buyStale = buyStale,
		sellStale = sellStale,
		buyAgeSec = buyAgeSec,
		sellAgeSec = sellAgeSec,
	}
end

--- True when the row's prices are current: the buy lowest and the sell price (lowest or typical) both have an exact age,
--- and each is MAX_AGE_SEC (10 h) or less. A price with no exact time (only a day, or no date) is not current.
---@param row DealsRow
---@return boolean
function Model.IsCurrent(row)
	local buy, sell = row.buyAgeSec, row.sellAgeSec
	return buy ~= nil and sell ~= nil and buy <= Model.MAX_AGE_SEC and sell <= Model.MAX_AGE_SEC
end

-- The build job of the last StartBuild. A new StartBuild cancels it.
local running = nil

local function Deliver(job, rows, failure)
	if type(job.onDone) == "function" then
		Agio.SafeCall(LOG, "rows.ondone", job.onDone, rows, failure)
	end
end

local function Finish(job)
	job.state = "done"
	if running == job then
		running = nil
	end
	local profitable = #job.rows
	Agio.Log("info", LOG, "rows.built", "Arbitrage rows built", {
		from = job.from,
		to = job.to,
		keys = #job.keys,
		rows = profitable,
		chunks = job.chunks,
	}, Clock() - job.started, job.op)
	Deliver(job, job.rows, nil)
end

-- The error is logged by Agio.SafeCall; the caller gets the rows built so far and the message.
local function Fail(job, message)
	job.state = "failed"
	if running == job then
		running = nil
	end
	Deliver(job, job.rows, tostring(message))
end

-- One chunk of keys: rows with profit above 0 are kept. Returns true when every key has been read.
local function RunChunk(job)
	local keys = job.keys
	local chunkStart = BudgetClock()
	local processed = 0
	job.chunks = job.chunks + 1
	while job.index <= #keys do
		local row = Model.BuildRow(keys[job.index], job.from, job.to)
		if row ~= nil and row.profit > 0 and Model.IsCurrent(row) then
			job.rows[#job.rows + 1] = row
		end
		job.index = job.index + 1
		processed = processed + 1
		if processed >= STEP_KEYS or BudgetClock() - chunkStart >= STEP_SEC then
			break
		end
	end
	return job.index > #keys
end

local Step

-- Runs the next chunk: on the next frame when the client has a timer, at once otherwise.
local function Continue(job)
	if HasTimer() then
		_G.C_Timer.After(0, function()
			Step(job)
		end)
		return
	end
	Step(job)
end

Step = function(job)
	if job.state ~= "running" then
		return
	end
	local ok, finishedOrErr = Agio.SafeCall(LOG, "rows.step", RunChunk, job)
	if not ok then
		Fail(job, finishedOrErr)
		return
	end
	if finishedOrErr then
		Finish(job)
		return
	end
	Continue(job)
end

local function Cancel(job)
	if job.state ~= "running" then
		return
	end
	job.state = "cancelled"
	if running == job then
		running = nil
	end
	Agio.Log("debug", LOG, "rows.cancelled", "Arbitrage build cancelled", {
		from = job.from,
		to = job.to,
		index = job.index,
		keys = #job.keys,
	}, nil, job.op)
end

--- Builds the profitable rows of one direction in the background: the item keys of the source house, read in chunks. The
--- rows are the ones with profit above 0, in key order (Sort orders them). onDone(rows, failure) runs once: failure is nil,
--- or the error text when the build failed (then rows holds the rows built so far). A cancelled build never calls onDone.
--- A new StartBuild cancels the build that is running. Without the client's timer (offline tests) the build runs at once.
---@param fromHouse string
---@param toHouse string
---@param onDone fun(rows: DealsRow[], failure: string|nil)|nil
---@return DealsBuild job
function Model.StartBuild(fromHouse, toHouse, onDone)
	if running ~= nil then
		Cancel(running)
	end
	local pe = Agio.PriceEngine
	local keys = {}
	if pe and type(pe.GetHouseItemKeys) == "function" then
		keys = pe.GetHouseItemKeys(fromHouse) or {}
	end
	local job = {
		from = fromHouse,
		to = toHouse,
		onDone = onDone,
		keys = keys,
		index = 1,
		rows = {},
		chunks = 0,
		state = "running",
		started = Clock(),
		op = Agio.NewOp and Agio.NewOp("deals") or nil,
	}
	running = job
	Continue(job)
	return {
		Cancel = function()
			Cancel(job)
		end,
		IsRunning = function()
			return job.state == "running"
		end,
	}
end

--- The rows with the given filters, as a new array (the input is not changed). Pure apart from reading the core:
---   opts.withSales keeps the rows whose destination sells units (salesPerDay above 0).
---   opts.kind keeps one tab by the item's kind (Agio.ItemCatalog.Kind): "components" (Trade Goods), "equipment" (weapons and
---     armor) or "others" (every other item). An item whose record is not known yet is in no tab; the catalog requests it, and
---     the window filters again on ITEM_INFO_LOADED. Any other value keeps every row.
---   opts.showHidden: false (the default) drops the rows of the ignored items (Agio.Deals.Hidden.IsHidden); true keeps ONLY the
---     rows of the ignored items (the ignored view of the window).
---@param rows DealsRow[]
---@param opts table|nil
---@return DealsRow[]
function Model.Filter(rows, opts)
	local out = {}
	local withSales = type(opts) == "table" and opts.withSales == true
	local kind = type(opts) == "table" and opts.kind or nil
	local showHidden = type(opts) == "table" and opts.showHidden == true
	local query = type(opts) == "table" and opts.query or nil
	local nameOf = type(opts) == "table" and opts.nameOf or nil
	local scoped = {}
	local list = rows or {}
	for i = 1, #list do
		local row = list[i]
		local salesOk = not withSales or (type(row.salesPerDay) == "number" and row.salesPerDay > 0)
		local kindOk = true
		if kind == "components" or kind == "equipment" or kind == "others" then
			kindOk = Agio.ItemCatalog.Kind(row.id) == kind
		end
		local ignored = Agio.Deals.Hidden.IsHidden(row.id) == true
		if salesOk and kindOk and (ignored == showHidden) then
			scoped[#scoped + 1] = row
		end
	end
	local matcher = Agio.ItemMatch
	return matcher.FilterWide(scoped, query, function(row, parts, allowFuzzy)
		local name = type(nameOf) == "function" and nameOf(row) or row.name
		return matcher.MatchesWide(name, parts, allowFuzzy)
	end)
end

-- The value a row is sorted by, for one field. nil when the row has no value (it sorts last).
local function SortValue(row, by, nameOf)
	if by == "buy" then
		return row.buy
	elseif by == "sell" then
		return row.sell
	elseif by == "net" then
		return row.net
	elseif by == "margin" then
		return row.margin
	elseif by == "sales" then
		return row.salesPerDay
	elseif by == "age" then
		return row.ageSec
	elseif by == "name" then
		if type(nameOf) ~= "function" then
			return nil
		end
		local name = nameOf(row)
		if type(name) ~= "string" or name == "" then
			return nil
		end
		if Agio.Strings and type(Agio.Strings.Fold) == "function" then
			return Agio.Strings.Fold(name)
		end
		return string.lower(name)
	end
	return row.profit
end

--- Sorts the rows in place by one field: "buy", "sell", "net", "profit", "margin", "sales", "age" (the age in seconds) or "name" (the text of nameOf(row), case and accent folded). An unknown field
--- sorts by profit. Rows without a value come last, whatever the direction; equal values are ordered by item id, ascending.
---@param rows DealsRow[]
---@param by string
---@param descending boolean|nil  true: largest first
---@param nameOf fun(row: DealsRow): string|nil  the catalog name of a row (for "name")
---@return DealsRow[] the same array
function Model.Sort(rows, by, descending, nameOf)
	if type(rows) ~= "table" then
		return rows
	end
	if not SORT_FIELDS[by] then
		by = "profit"
	end
	local desc = descending == true
	local items = {}
	for i = 1, #rows do
		local row = rows[i]
		items[i] = { row = row, value = SortValue(row, by, nameOf), id = row.id or 0 }
	end
	table.sort(items, function(a, b)
		if a.value == nil or b.value == nil then
			if a.value ~= nil then
				return true
			end
			if b.value ~= nil then
				return false
			end
		elseif a.value ~= b.value then
			if desc then
				return a.value > b.value
			end
			return a.value < b.value
		end
		return a.id < b.id
	end)
	for i = 1, #items do
		rows[i] = items[i].row
	end
	return rows
end

--- Recomputes the rows of the given item keys (an update of the houses, for example a HOUSE_PRICES_UPDATED payload): the old
--- row of each key is removed, and a new row is added when the key is still profitable (profit above 0). Other rows are not
--- touched. The new rows come last: call Sort again. keys nil (or rows nil) returns rows unchanged: the caller rebuilds with
--- StartBuild instead. Returns the same array.
---@param rows DealsRow[]
---@param keys string[]|nil  "i:<id>" keys
---@param fromHouse string
---@param toHouse string
---@return DealsRow[]
function Model.UpdateKeys(rows, keys, fromHouse, toHouse)
	if type(keys) ~= "table" or type(rows) ~= "table" then
		return rows
	end
	local wanted = {}
	local list = {}
	for i = 1, #keys do
		local id = ItemId(keys[i])
		if id ~= nil and not wanted[id] then
			wanted[id] = true
			list[#list + 1] = "i:" .. tostring(id)
		end
	end
	local kept = 0
	for i = 1, #rows do
		local row = rows[i]
		if not wanted[row.id] then
			kept = kept + 1
			rows[kept] = row
		end
	end
	for i = #rows, kept + 1, -1 do
		rows[i] = nil
	end
	for i = 1, #list do
		local row = Model.BuildRow(list[i], fromHouse, toHouse)
		if row ~= nil and row.profit > 0 and Model.IsCurrent(row) then
			rows[#rows + 1] = row
		end
	end
	return rows
end

--- The houses that have prices, whatever their source, and the state of the Agio Sync file (PriceEngine.GetHousesAvailability).
---@return table  { connected, houses = { horde, alliance, neutral }, fileDay, fileAgeDays, stale }
function Model.Availability()
	local pe = Agio.PriceEngine
	if not pe or type(pe.GetHousesAvailability) ~= "function" then
		return { connected = false, houses = {}, stale = false }
	end
	return pe.GetHousesAvailability()
end

--- True when Agio Sync is present (Agio.Sync.IsPresent, the one decision). Only the notices about its app read it: the module
--- works without it, with the player's own readings and the desktop-app data.
---@return boolean
function Model.SyncPresent()
	return Agio.Sync ~= nil and Agio.Sync.IsPresent() == true
end

--- True when a direction can list rows: both of its houses have prices.
---@param direction DealsDirection
---@param availability table|nil  Model.Availability() when given; read when nil
---@return boolean
function Model.DirectionReady(direction, availability)
	if type(direction) ~= "table" then
		return false
	end
	local avail = availability or Model.Availability()
	local houses = avail.houses or {}
	return houses[direction.from] == true and houses[direction.to] == true
end

return Model
