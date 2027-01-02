local Agio = _G.Agio or {}
_G.Agio = Agio

-- Entry point of the core to the price history, which lives in its own load-on-demand addon (Agio_History):
-- the addon is loaded the first time the Auction House or the Accounting window needs it (Agio.HistoryStore.Ensure).
-- Nothing of the history is in memory before that: the core answers from the latest prices (Core/PriceLatest.lua).
-- This file also owns the time keys both sides write with, the event the charts listen to, and the relevance rule:
-- only the items that matter to the player keep a history (IsRelevant).

local HistoryStore = {}
Agio.HistoryStore = HistoryStore

HistoryStore.ADDON_NAME = "Agio_History"
-- Fired by the history addon when hourly samples are stored; open charts reload on it.
HistoryStore.CHANGED_EVENT = "PRICE_HISTORY_CHANGED"

local SECONDS_PER_DAY = 86400
local SECONDS_PER_HOUR = 3600
-- The relevance set is rebuilt at most this often (ms) and at every InvalidateRelevance (AH open and close, purge).
local RELEVANCE_TTL_MS = 120000

---@return number
local function NowMs()
	if type(_G.GetTime) == "function" then
		return math.floor(_G.GetTime() * 1000)
	end
	return 0
end

---@return number
local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	return 0
end

--- UTC day key: floor(epoch seconds / 86400). The daily prices are keyed by it.
---@param nowSec number|nil
---@return number
function HistoryStore.TodayKey(nowSec)
	local t = nowSec or (_G.time and _G.time()) or (_G.GetServerTime and _G.GetServerTime()) or 0
	return math.floor(t / SECONDS_PER_DAY)
end

--- UTC hour key: floor(epoch seconds / 3600). The hourly samples are keyed by it.
---@param nowSec number|nil
---@return number
function HistoryStore.HourKey(nowSec)
	local t = nowSec or (_G.time and _G.time()) or (_G.GetServerTime and _G.GetServerTime()) or 0
	return math.floor(t / SECONDS_PER_HOUR)
end

--- Whether the history addon is loaded in this session AND its store is bound: the addon sets Agio.History365 when its files
--- run, but its saved data (and so the store) only at its ADDON_LOADED, which the client fires after the files (see
--- Agio_History/History365.lua). Until then nothing of the store may be read or written.
---@return boolean
function HistoryStore.IsLoaded()
	local history = Agio.History365
	return history ~= nil and type(history.IsBound) == "function" and history.IsBound() == true
end

-- ---------------------------------------------------------------------------
-- Relevance: which items keep a history
-- ---------------------------------------------------------------------------

-- Registered sources: name -> enumerate(add). enumerate calls add(rawItemKey) for every item it finds relevant now.
local sources = {}
-- Registered rules: name -> rule(key) -> boolean, asked for one item at a time (cheap checks, no enumeration).
local rules = {}
-- The merged set of relevant item keys, built lazily and rebuilt after InvalidateRelevance or the TTL.
local relevantSet = nil
local relevantBuiltMs = 0

---@param raw any
---@return string|nil  the normalized item key ("i:<id>"), or nil
local function NormalizeItem(raw)
	if Agio.ItemKey and Agio.ItemKey.Normalize then
		return Agio.ItemKey.Normalize(raw)
	end
	if type(raw) == "string" and raw ~= "" then
		return raw
	end
	return nil
end

--- Registers (or, with enumerate nil, removes) a relevance source. The Auction House registers its favorites, lists and
--- sniper items; the core registers the owned stock and the ledger; the history addon registers the items viewed lately.
--- enumerate(add) must call add(rawItemKey) for each relevant item; it runs when the relevance set is built.
---@param name string
---@param enumerate fun(add: fun(rawItemKey: any))|nil
function HistoryStore.RegisterRelevance(name, enumerate)
	if type(name) ~= "string" then
		return
	end
	sources[name] = enumerate
	HistoryStore.InvalidateRelevance()
end

--- Registers (or, with rule nil, removes) a relevance rule: rule(normalizedKey) -> true when the item is relevant. Rules are
--- asked on every IsRelevant call, so they must be cheap; a source that enumerates items (RegisterRelevance) is preferred.
---@param name string
---@param rule fun(key: string): boolean|nil
function HistoryStore.RegisterRelevanceRule(name, rule)
	if type(name) ~= "string" then
		return
	end
	rules[name] = rule
end

--- Forgets the built relevance set: the next IsRelevant rebuilds it from every source.
function HistoryStore.InvalidateRelevance()
	relevantSet = nil
end

-- Builds the merged set from every registered source. A source that fails is logged and contributes nothing. exclude
-- (optional) is a set of source names to leave out; the built set is kept for IsRelevant only when nothing is excluded.
---@param exclude table|nil  source name -> true
---@return table  key -> true
local function BuildRelevance(exclude)
	local t0 = NowMs()
	local set = {}
	local function add(raw)
		local key = NormalizeItem(raw)
		if key then
			set[key] = true
		end
	end
	local names = {}
	for name in pairs(sources) do
		if not (exclude and exclude[name]) then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	for i = 1, #names do
		Agio.SafeCall("history", "relevance." .. names[i], sources[names[i]], add)
	end
	if exclude == nil then
		relevantSet = set
		relevantBuiltMs = NowMs()
	end
	local count = 0
	for _ in pairs(set) do
		count = count + 1
	end
	Agio.Log("debug", "history", "relevance.built", "Relevant items for the price history rebuilt", {
		sources = #names,
		excluded = exclude ~= nil,
		items = count,
	}, math.max(0, NowMs() - t0))
	return set
end

--- The relevant item keys from the registered sources, as key -> true. The history writer (HistoryWanted) uses it and
--- leaves out the sources it classifies itself, through exclude (a set of source names).
HistoryStore.BuildRelevance = BuildRelevance

--- Whether an item keeps a price history: owned stock, a ledger movement in the last 90 days, a favorite, a shopping list
--- item, a sniper item, or an item viewed in the Auction House in the last 14 days. Writers store history only for these;
--- every other item has its latest price only (Agio.PriceLatest).
---@param itemKey string|number|table
---@return boolean
function HistoryStore.IsRelevant(itemKey)
	local key = NormalizeItem(itemKey)
	if not key then
		return false
	end
	local set = relevantSet
	if set == nil or (NowMs() - relevantBuiltMs) > RELEVANCE_TTL_MS then
		set = BuildRelevance()
	end
	if set[key] == true then
		return true
	end
	for _, rule in pairs(rules) do
		if rule(key) == true then
			return true
		end
	end
	return false
end

--- Makes one item relevant in the built set at once (an item viewed now keeps its history without a rebuild).
---@param itemKey string|number|table
function HistoryStore.MarkRelevant(itemKey)
	local key = NormalizeItem(itemKey)
	if key and relevantSet then
		relevantSet[key] = true
	end
end

-- The owned stock (Agio.Inventory contract, every character, units above zero).
HistoryStore.RegisterRelevance("stock", function(add)
	local inventory = Agio.Inventory
	if not inventory or type(inventory.GetTotals) ~= "function" then
		return
	end
	local totals = inventory.GetTotals({ scope = "account" })
	for key, units in pairs(totals or {}) do
		if type(units) == "number" and units > 0 then
			add(key)
		end
	end
end)

-- ---------------------------------------------------------------------------
-- Loading
-- ---------------------------------------------------------------------------

-- The client's addon loader: C_AddOns.LoadAddOn first, the legacy global LoadAddOn otherwise. nil when neither exists.
---@return function|nil
local function Loader()
	if _G.C_AddOns and type(_G.C_AddOns.LoadAddOn) == "function" then
		return _G.C_AddOns.LoadAddOn
	end
	if type(_G.LoadAddOn) == "function" then
		return _G.LoadAddOn
	end
	return nil
end

-- After a failed load the next attempt waits this long: a chart that asks on every refresh does not flood the log.
local RETRY_AFTER_FAILURE_MS = 60000
local lastFailMs = nil

--- Loads the history addon when it is not loaded yet, and returns whether its store is bound afterwards: when this returns
--- true, the store is ready to read and write, and CHANGED_EVENT has been emitted after its load. Logs the start, the end
--- and the duration of a real load, and an error when the addon does not load or does not bind its store (never silent).
--- After a failure the retry waits RETRY_AFTER_FAILURE_MS.
---@param reason string  who needs the history, for the log (for example "ah.open" or "chart.series")
---@return boolean
function HistoryStore.Ensure(reason)
	if HistoryStore.IsLoaded() then
		return true
	end
	if lastFailMs and NowMs() - lastFailMs < RETRY_AFTER_FAILURE_MS then
		Agio.Log("debug", "history", "load.backoff", "Price history addon not retried yet after a failed load", { reason = reason })
		return false
	end
	local load = Loader()
	if not load then
		lastFailMs = NowMs()
		Agio.Log("error", "history", "load.unavailable", "The client cannot load addons on demand: the price history stays off", {
			reason = reason,
			addon = HistoryStore.ADDON_NAME,
		})
		return false
	end
	local t0 = NowMs()
	Agio.Log("info", "history", "load.start", "Loading the price history addon", {
		reason = reason,
		addon = HistoryStore.ADDON_NAME,
	})
	local ok, loaded, why = Agio.SafeCall("history", "load.call", load, HistoryStore.ADDON_NAME)
	local durMs = math.max(0, NowMs() - t0)
	if HistoryStore.IsLoaded() then
		-- The price history of Agio Sync that this addon carries, against its saved copy.
		Agio.SavedPrices.Settle(HistoryStore.ADDON_NAME)
		Agio.Log("info", "history", "load.done", "Price history addon loaded", {
			reason = reason,
			addon = HistoryStore.ADDON_NAME,
		}, durMs)
		if Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit(HistoryStore.CHANGED_EVENT, 0)
		end
		return true
	end
	lastFailMs = NowMs()
	Agio.Log("error", "history", "load.failed", "The price history addon did not load and bind its store: history stays off for a while", {
		reason = reason,
		addon = HistoryStore.ADDON_NAME,
		called = ok == true,
		loaded = tostring(loaded),
		why = tostring(why),
		filesRun = tostring(Agio.History365 ~= nil),
	}, durMs)
	return false
end

return HistoryStore
