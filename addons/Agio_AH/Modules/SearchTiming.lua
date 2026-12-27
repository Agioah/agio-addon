-- Search timing of the Buy tab (ah-search-timing): one record per search of the selected item, from the player's action
-- to the first results drawn. Logging only: it sends no request, reads no page and changes no view.
--
-- The Buy view opens a record where a selected-item search starts (trigger select, r, purchase_reload or
-- fullscan_reload), wraps the send with Wrap (it stamps when the query went out), calls Park when the gate holds the
-- query, calls ResultsArrived on the first results event of that item and Drawn once the grid is drawn. A record ends in
-- exactly one line: `search.timing` (info) when it is drawn, or `search.timing.lost` (warn) with its reason. The drawn line is
-- written in debug mode only (Agio.LogDebugOn); the lost line is an error log and is always written.
--
-- Clock: GetTime (seconds) read in ms, every duration rounded to whole ms. A record waits at most LOST_AFTER_SEC for its
-- results; the timer checks the record's token, so a timer of an earlier record does nothing.
local Agio = _G.Agio or {}
_G.Agio = Agio

local LOG = "ah.buy"

--- Seconds a search may wait for its first results before it is written as lost.
local LOST_AFTER_SEC = 15

Agio.MODULES = Agio.MODULES or {}
local SearchTiming = {}
Agio.MODULES.SearchTiming = SearchTiming
SearchTiming.LOST_AFTER_SEC = LOST_AFTER_SEC

-- The one open record: the Buy tab searches one item at a time, and a new search replaces the open one.
local current = nil
local seq = 0

local function NowMs()
	return math.floor(((_G.GetTime and _G.GetTime()) or 0) * 1000 + 0.5)
end

-- Writes the record's lost line once and detaches it from the open slot. Later calls on the same record do nothing.
local function CloseLost(rec, reason)
	if not rec or rec.closed then
		return
	end
	rec.closed = true
	if current == rec then
		current = nil
	end
	Agio.Log("warn", LOG, "search.timing.lost", "A selected-item search ended without its first results", {
		trigger = rec.trigger,
		reason = reason,
		sent = rec.sentMs ~= nil,
		waitMs = rec.sentMs and (rec.sentMs - rec.startMs) or nil,
		ageMs = NowMs() - rec.startMs,
		parked = rec.parked,
		parkReason = rec.parkReason,
		attempts = rec.attempts,
		othersSent = rec.othersSent,
	})
end

-- The gate reports every request it lets through: the kinds sent while the open record waited are kept, each kind once.
-- The record's own send is excluded (its `sending` flag is set by Wrap while the query goes out).
local function OnRequestSent(kind)
	local rec = current
	if not rec or rec.sending or rec.closed or rec.seen[kind] then
		return
	end
	rec.seen[kind] = true
	rec.othersSent[#rec.othersSent + 1] = kind
end

Agio.AH.Gate.OnRequestSent(OnRequestSent)

--- Opens the record of one search of the selected item. A search still open is written as replaced.
---@param trigger string "select" | "r" | "purchase_reload" | "fullscan_reload"
---@param itemKey table
---@return table rec
function SearchTiming.Begin(trigger, itemKey)
	CloseLost(current, "replaced")
	seq = seq + 1
	local token = seq
	local rec = {
		token = token,
		trigger = trigger,
		itemKey = itemKey,
		key = Agio.AH.Api.KeyString(itemKey),
		startMs = NowMs(),
		parked = false,
		othersSent = {},
		seen = {},
		sending = false,
		closed = false,
	}
	current = rec
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(LOST_AFTER_SEC, function()
			if current and current.token == token then
				CloseLost(current, "no_results")
			end
		end)
	end
	return rec
end

--- Wraps the send of the search. The query goes out exactly as before; the record stamps the moment it was sent (the
--- first send that returned ok: at once, or when the gate sends the parked query).
---@param rec table|nil
---@param send fun(): boolean, TWPurchaseRefusal|nil
---@return fun(): boolean, TWPurchaseRefusal|nil
function SearchTiming.Wrap(rec, send)
	return function()
		if not rec or rec.closed then
			return send()
		end
		rec.sending = true
		local sent, reason = send()
		rec.sending = false
		if sent ~= false and rec.sentMs == nil then
			rec.sentMs = NowMs()
		end
		return sent, reason
	end
end

--- The gate holds the query of the record. `attempts` is the number of tries so far; the first park reason is kept.
---@param rec table|nil
---@param reason string|nil
---@param attempts number|nil
function SearchTiming.Park(rec, reason, attempts)
	if not rec or rec.closed then
		return
	end
	rec.parked = true
	if rec.parkReason == nil then
		rec.parkReason = reason
	end
	if attempts and (rec.attempts == nil or attempts > rec.attempts) then
		rec.attempts = attempts
	end
end

--- The first results event of the item the open record searched. Returns the record to draw (it leaves the open slot),
--- or nil when no sent search of this item waits: a later page, another item, or a query not sent yet.
---@param itemKey table
---@return table|nil rec
function SearchTiming.ResultsArrived(itemKey)
	local rec = current
	if not rec or rec.sentMs == nil or rec.key ~= Agio.AH.Api.KeyString(itemKey) then
		return nil
	end
	current = nil
	rec.resultAtMs = NowMs()
	rec.serverMs = rec.resultAtMs - rec.sentMs
	return rec
end

--- The grid of the item is drawn: stamps drawMs, reads the completeness flag of the client and writes `search.timing`.
---@param rec table|nil the record ResultsArrived returned
---@param info { offers: number, commodity: boolean }
function SearchTiming.Drawn(rec, info)
	if not rec or rec.closed then
		return
	end
	rec.closed = true
	-- The success line is a measure: it is written in debug mode only (Agio.LogDebugOn). The record ends here either way.
	if not Agio.LogDebugOn() then
		return
	end
	local commodity = info.commodity == true
	local full
	if commodity then
		full = Agio.AH.Api.HasFullCommoditySearchResults(Agio.ItemKey.ToID(rec.itemKey))
	else
		full = Agio.AH.Api.HasFullItemSearchResults(rec.itemKey)
	end
	Agio.Log("info", LOG, "search.timing", "First results of a selected-item search drawn", {
		trigger = rec.trigger,
		waitMs = rec.sentMs - rec.startMs,
		parked = rec.parked,
		reason = rec.parkReason,
		attempts = rec.attempts,
		serverMs = rec.serverMs,
		drawMs = NowMs() - rec.resultAtMs,
		offers = info.offers or 0,
		full = full,
		commodity = commodity,
		othersSent = rec.othersSent,
	})
end

--- Writes a record as lost (the gate dropped its parked query, or the view ended the search).
---@param rec table|nil
---@param reason string
function SearchTiming.Lost(rec, reason)
	CloseLost(rec, reason)
end

--- Writes the open record as lost (tab change, selection change, the Auction House closing).
---@param reason string
function SearchTiming.CancelOpen(reason)
	CloseLost(current, reason)
end
