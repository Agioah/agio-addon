local Agio = _G.Agio or {}
_G.Agio = Agio

local Scanner = {}
Agio.AuctionScanner = Scanner

local FULL_SCAN_COOLDOWN_SEC = 900 -- 15 minutes
-- Seconds an own request waits for the server's replicate list. A large Auction House can take well over 30 s to answer;
-- while the request is pending the list still belongs to this scan (the status never goes idle in between), so the wait is generous.
local FULL_SCAN_TIMEOUT_SEC = 120
-- Seconds after which an own scan that has had no replicate event yet tells the window that the server is slow. The scan
-- is NOT cancelled by it: it keeps waiting until a list arrives or FULL_SCAN_TIMEOUT_SEC ends the wait.
local FULL_SCAN_SLOW_NOTICE_SEC = 30
local FULL_SCAN_CHUNK = 200
local PASSIVE_SCAN_CHUNK = 150
local PASSIVE_TICK_SEC = 0.05
local PASSIVE_PAUSE_SEC = 2.0
local FULL_TICK_SEC = 0.01
local FULL_PAUSE_SEC = 0.5
-- The client fires REPLICATE_ITEM_LIST_UPDATE once per chunk while a replicate list arrives (hundreds of times in one
-- Full Scan in game), and GetNumReplicateItems grows with each one (types/WowForeverAPI.lua documents no per-chunk
-- behaviour). A list is read only once no update has come for this long: it is then complete at its final size.
local REPLICATE_SETTLE_SEC = 0.5
-- A list requested by another addon that keeps arriving is read anyway after this long from its first event.
local EXTERNAL_MAX_WAIT_SEC = FULL_SCAN_TIMEOUT_SEC
-- A replicate list read to its end less than this long ago is not read again: it is the same data.
local REREAD_GUARD_MS = 5000
-- Seconds the reading/saving pause after a player request (search, browse, bid, commodity, post, cancel).
local GIVE_WAY_SEC = 3
-- Maximum consecutive seconds the scan gives way before continuing until GIVE_WAY_SEC passes without a request.
local GIVE_WAY_MAX_SEC = 15
local GIVE_WAY_KINDS = { search = true, browse = true, bid = true, commodity = true, post = true, cancel = true }
local OTHER_ADDON_MAX_SEC = FULL_SCAN_TIMEOUT_SEC

-- Full Scan runtime state
local fullState = "idle" -- "idle" | "waiting" | "processing" | "writing" | "paused"
-- "own": the list arrived while our press waited for it. "external": it arrived with no press waiting (another addon asked,
-- or our own request was answered late: the client does not say which). For the logs only, never a text of the window.
local fullSource = "own"
local fullProgress = 0
local fullTotal = 0
local fullOp = nil
local ownEmptyAttempts = 0 -- updates received while our own request waits that did not carry items (count of them)
local ownEmptyReported = false -- true once the server answered our own request with a readable list of 0 items
local fullSlow = false -- our own wait passed FULL_SCAN_SLOW_NOTICE_SEC with no replicate event: the window says so
-- Our own list has arrived with items and waits for its settle: the scan reads it whatever the window does, so closing the
-- Auction House does not cancel it (only the wait for the list is cancelled, see OnAuctionHouseClosed).
local ownListSettling = false
-- True when the Auction House closed while our own replicate list was still arriving (settle timer had not finished yet):
-- the prices read are kept, but the scan is not marked complete.
local fullPartial = false
local fullStartMs = 0
-- The house the running (or last) Full Scan reads, fixed once when the scan starts: "horde" | "alliance" | "neutral", nil when
-- the open house is unknown. Every row of the scan goes to this house, even when the window closes during the write phase.
local scanHouse = nil
local externalPending = false -- an external replicate list is arriving and waits for its settle
local externalStartMs = 0 -- GetTime() ms of the first event of the pending external list
local lastReadMs = nil -- GetTime() ms when a replicate list was last read to its end (own or external)
local replicateEvents = 0 -- REPLICATE_ITEM_LIST_UPDATE events of the current scan (or pending external list)
local replicateLogged = {} -- ignore reasons already logged during the current scan: one ignored log per reason
local replicateGen = 0 -- bumped by every event and every scan start: a settle timer acts only if it is still the latest
local otherRequestedMs = nil -- GetTime() ms when another addon requested a replicate while we were idle
local otherGen = 0 -- bumped whenever otherRequestedMs is set or cleared
local ownRequestSec = nil -- unix seconds when our own press sent ReplicateItems
local lastPlayerRequestMs = nil -- GetTime() ms of the last player request while processing/writing/paused
local giveWayStartedMs = nil -- GetTime() ms when the current giving-way stretch started
local giveWayBlocked = false -- true after GIVE_WAY_MAX_SEC until GIVE_WAY_SEC passes without a player request
local pausedMs = 0 -- accumulated paused time (ms) during reading and saving
local pauseStartedMs = nil -- GetTime() ms when the current pause started
local firstEventMs = nil -- GetTime() ms of the first replicate event of the current scan
local lastEventMs = nil -- GetTime() ms of the latest replicate event of the current scan
local maxEventGapMs = 0 -- longest gap (ms) seen between consecutive replicate events of the current scan
local readStartMs = nil -- GetTime() ms when reading the settled replicate list started
local saveStartMs = nil -- GetTime() ms when writing the accumulated rows started
local gateHooked = false
local replicateHooked = false
local debugRowHook = nil -- optional dev row hook; nil in normal play

-- Page-by-page fallback state after a 120 s Full Scan timeout (#231). Starts only on player click.
local PAGE_SCAN_TIMEOUT_SEC = 10
local PAGE_SCAN_MAX_RETRIES = 2
local PAGE_SCAN_MAX_RESTARTS = 2
local PAGE_SCAN_PAUSE_SEC = 0.5
-- Per-house in-memory unfinished scan state (#231): "closed" | "timeout" | nil.
local unfinishedByHouse = {}
local pageScanState = "idle" -- "idle" | "running" | "paused"
local pageScanHouse = nil
local pageScanCause = nil -- why the reading was offered ("closed" | "timeout"): offered again when the Auction House closes in the middle
local pageScanStartMs = 0
local pageScanOp = nil
local pageScanPage = 0
local pageScanTotalPages = 0
local pageScanItems = {} -- canonical itemKey string -> true (distinct count only)
local pageScanCount = 0
local pageScanCursor = 0 -- entries already consumed from Api.GetBrowseResults()
local pageScanGen = 0 -- bumped on every send, stop, pause, or invalidation
local pageScanWaiting = nil -- "browse" | "more" | nil
local pageScanLedgerMark = nil -- Query.BrowseLedger().sent right after our own SendBrowseQuery
local pageScanBrowseInvalid = false -- true when a player browse/search superseded our browse buffer
local pageScanRetries = 0 -- consecutive unanswered / stalled attempts on the current request
local pageScanRestarts = 0 -- consecutive restarts from page 1 caused by player browse/search

-- Passive Daily Scanner runtime state
local passiveRunning = false
local externalIngestRunning = false
local externalSessionLatest = {}
local externalLoginArmed = false

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	if type(_G.GetServerTime) == "function" then
		return _G.GetServerTime()
	end
	return 0
end

local function NowMs()
	if type(_G.GetTime) == "function" then
		return math.floor(_G.GetTime() * 1000)
	end
	return 0
end

local function IsSecret(val)
	return type(_G.issecretvalue) == "function" and _G.issecretvalue(val)
end

local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

-- The history addon (Agio.History365), loaded on first use: a Full Scan or a passive snapshot writes to it. nil when it
-- cannot load (Agio.HistoryStore logs why).
---@param reason string
---@return table|nil
local function HistoryNow(reason)
	if Agio.HistoryStore and Agio.HistoryStore.Ensure and Agio.HistoryStore.Ensure(reason) then
		return Agio.History365
	end
	return nil
end

-- The house open now ("horde" | "alliance" | "neutral"), nil when the Auction House is closed or its house is unknown.
---@return string|nil
local function OpenHouseNow()
	local AH = Agio.AH
	return AH and type(AH.GetOpenHouseKey) == "function" and AH.GetOpenHouseKey() or nil
end

-- The player's own house ("horde" | "alliance"), nil when the client does not tell it.
---@return string|nil
local function PlayerHouseNow()
	local AH = Agio.AH
	return AH and type(AH.PlayerHouseKey) == "function" and AH.PlayerHouseKey() or nil
end

-- Whether the player's price history takes the rows of a scan of this house: the own house, or any scan whose house is
-- unknown (the history then routes by the open window, as before).
---@param house string|nil
---@return boolean
local function WritesHistory(house)
	return house == nil or house == PlayerHouseNow()
end

-- The day key of a time (the history clock: UTC days), or of now.
---@param nowSec number|nil
---@return number
local function DayKey(nowSec)
	if Agio.HistoryStore and Agio.HistoryStore.TodayKey then
		return Agio.HistoryStore.TodayKey(nowSec)
	end
	return math.floor((nowSec or NowSec()) / 86400)
end

-- The scanner's bookkeeping when the history store is not loaded: kept for this session only.
local sessionMeta = {}

-- The bookkeeping (the store's meta) of the bound store, read through the history addon on every call (nothing cached).
-- nil while the store is not bound (the addon is not loaded, or its saved data is not loaded yet).
---@return table|nil
local function StoreMeta()
	local history = Agio.History365
	if not history or type(history.IsBound) ~= "function" or not history.IsBound() then
		return nil
	end
	local db = history.EnsureDB()
	if type(db.meta) ~= "table" then
		db.meta = {}
	end
	return db.meta
end

-- The bookkeeping (the store's meta) without loading the history addon: nil while the store is not bound.
---@return table|nil
local function PeekMeta()
	return StoreMeta()
end

-- The bookkeeping (the store's meta). It never loads the history addon: the Auction House loads it when it opens, and
-- the full scan (the only writer of the bookkeeping) runs inside that window. Without the bound store the state is kept
-- for this session only.
---@return table
local function EnsureMeta()
	return StoreMeta() or sessionMeta
end

-- Series of the active scopes (nil while unresolved): the passive snapshot runs once a day per series.
local function ActiveSeriesId()
	local bridge = Agio.MarketProvider --[[@as table|nil]]
	if not bridge or type(bridge.GetActiveSeriesId) ~= "function" then
		return nil
	end
	return bridge.GetActiveSeriesId()
end

-- Day of the last passive snapshot of a series. It lives with the latest prices in the core, so the passive scan never
-- needs the history addon.
---@param series string
---@return number|nil
local function PassiveDayOf(series)
	return Agio.PriceLatest and Agio.PriceLatest.PassiveDay(series) or nil
end

---@param series string
---@param day number
local function SetPassiveDay(series, day)
	if Agio.PriceLatest then
		Agio.PriceLatest.SetPassiveDay(series, day)
	end
end

-- Seconds left of the full-scan cooldown. The stored stamp is read only when the history store is loaded (the Auction
-- House loads it when it opens), so a status read never loads the addon.
---@param nowSec number|nil
---@return number
local function RemainingCooldown(nowSec)
	local meta = PeekMeta()
	if not meta then
		return 0
	end
	local last = tonumber(meta.lastFullScanAt) or 0
	if last <= 0 then
		return 0
	end
	local rem = FULL_SCAN_COOLDOWN_SEC - ((nowSec or NowSec()) - last)
	return rem > 0 and math.ceil(rem) or 0
end

-- Starts the Full Scan cooldown at `atSec` (unix seconds) and arms the ready notice for when it ends.
---@param atSec number|nil
---@return number stamp
local function StartCooldown(atSec)
	local stamp = tonumber(atSec) or NowSec()
	local meta = EnsureMeta()
	meta.lastFullScanAt = stamp
	if Agio.FullScanReady and type(Agio.FullScanReady.Arm) == "function" then
		Agio.FullScanReady.Arm(stamp + FULL_SCAN_COOLDOWN_SEC)
	end
	return stamp
end

local function SniperActive()
	local sniper = Agio.MODULES and Agio.MODULES.SniperEngine
	return (sniper and sniper.IsActive and sniper.IsActive()) == true
end

-- True only when the client exposes its message system and it is throttled (a request sent then is dropped silently).
local function MessageSystemThrottled()
	local Api = Agio.AH and Agio.AH.Api
	return Api ~= nil and Api.IsAvailable() and not Api.IsMessageSystemReady()
end

-- Seconds of the wait for REPLICATE_ITEM_LIST_UPDATE before the scan gives up (the notice shows it).
Scanner.TIMEOUT_SEC = FULL_SCAN_TIMEOUT_SEC
-- Seconds the cooldown lasts after a scan (the window shows it in the Full Scan button's label).
Scanner.COOLDOWN_SEC = FULL_SCAN_COOLDOWN_SEC

---@param nowSec number|nil
---@return table
function Scanner.GetFullScanStatus(nowSec)
	-- A list another addon requested is part of the scan from its first event: while it settles the status is `waiting`
	-- (source external), so the window stays covered until the list is read or dropped. The scanner itself is idle until then.
	local settling = fullState == "idle" and externalPending
	local state = settling and "waiting" or fullState
	local source = settling and "external" or fullSource
	local startMs = settling and externalStartMs or fullStartMs
	local rem = RemainingCooldown(nowSec)
	local house = OpenHouseNow()
	local unfinished = house and unfinishedByHouse[house] or nil
	-- Rule 3: when the turn is free again after a cut scan, clear it so the button returns to a normal Full Scan.
	if house and unfinished == "closed" and rem <= 0 and fullState == "idle" and pageScanState == "idle" then
		unfinishedByHouse[house] = nil
		unfinished = nil
	end
	return {
		state = state,
		source = source,
		progress = settling and 0 or fullProgress,
		total = settling and 0 or fullTotal,
		remainingCooldown = rem,
		-- GetTime() seconds at which the running scan (or the settling list) started, nil while idle: the window's elapsed time.
		startedAt = state ~= "idle" and startMs / 1000 or nil,
		-- True while our own wait is past FULL_SCAN_SLOW_NOTICE_SEC without any answer: the scan still waits.
		slow = fullState == "waiting" and fullSlow,
		-- True while the scanner is idle after another addon's ReplicateItems request, younger than 120 s and no list read since.
		otherAddon = fullState == "idle" and otherRequestedMs ~= nil and (NowMs() - otherRequestedMs) < OTHER_ADDON_MAX_SEC * 1000,
		-- Unfinished scan state for the open house ("closed" | "timeout" | nil).
		unfinished = unfinished,
		-- True when the open house offers Continue (page-by-page fallback or retry).
		offerPageScan = fullState == "idle" and pageScanState == "idle" and unfinished ~= nil,
		pageScan = pageScanState,
		pageProgress = pageScanPage,
		pageTotal = pageScanTotalPages,
	}
end

local function EmitFullScanState(nowSec)
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("FULL_SCAN_STATE", Scanner.GetFullScanStatus(nowSec))
	end
end

-- Every end of a scan (done, empty, timeout, failed, cancelled) is announced once with FULL_SCAN_FINISHED: the Auction House
-- window shows its notice from this event. The state is already idle when it is emitted. `source` tells whether our
-- own press or another addon's request produced the scan.
---@param outcome "done"|"empty"|"timeout"|"failed"|"cancelled"
---@param items number
---@param extra table|nil
local function EmitFullScanFinished(outcome, items, extra)
	if Agio.Events and Agio.Events.Emit then
		local payload = {
			outcome = outcome,
			items = items or 0,
			durationSec = math.max(0, NowMs() - fullStartMs) / 1000,
			source = fullSource,
			house = scanHouse,
			remainingCooldown = RemainingCooldown(),
		}
		if type(extra) == "table" then
			for k, v in pairs(extra) do
				payload[k] = v
			end
		end
		Agio.Events.Emit("FULL_SCAN_FINISHED", payload)
	end
end

-- The first guard that refuses a Full Scan start, or nil when none does. Order: a scan running, the AH closed, the
-- Sniper, a purchase or posting in flight (busy), a purchase in flight that holds the throttle (also between its quote
-- and its confirm), the client's message system throttled.
---@return string|number|nil
local function StartBlockReason()
	if fullState ~= "idle" then
		return "running"
	end
	if Agio.AH and Agio.AH.Api and Agio.AH.Api.IsLimitedAccount and Agio.AH.Api.IsLimitedAccount() then
		return "limited_account"
	end
	if Agio.AH and Agio.AH.Gate and not Agio.AH.Gate.IsAHOpen() then
		return Agio.Enums.PurchaseRefusal.AH_CLOSED
	end
	if SniperActive() then
		return "sniper"
	end
	if Agio.AH and Agio.AH.Gate and Agio.AH.Gate.IsBusy() then
		return Agio.Enums.PurchaseRefusal.BUSY
	end
	if Agio.AH and Agio.AH.Gate and Agio.AH.Gate.PurchaseHoldRefusal("fullscan") then
		return Agio.Enums.PurchaseRefusal.BUSY
	end
	if MessageSystemThrottled() then
		return Agio.Enums.PurchaseRefusal.THROTTLED
	end
	return nil
end

-- The state behind a refusal, for the structured log: the busy flag and the request that holds it (a purchase,
-- bid, posting or cancel), the client throttle, the Sniper and the state of the scan.
---@return table
function Scanner.DescribeBlock()
	local gate = Agio.AH and Agio.AH.Gate
	return {
		scanState = fullState,
		source = fullSource,
		externalPending = externalPending,
		ahOpen = (gate ~= nil and gate.IsAHOpen()) or false,
		busy = (gate ~= nil and gate.IsBusy()) or false,
		busyKind = gate and gate.GetBusyKind() or nil,
		purchaseHeld = (gate ~= nil and gate.IsPurchaseHeld()) or false,
		throttled = MessageSystemThrottled(),
		sniper = SniperActive(),
	}
end

---@param nowSec number|nil
---@return boolean, string|number
function Scanner.CanFullScan(nowSec)
	local block = StartBlockReason()
	if block then
		return false, block
	end
	local rem = RemainingCooldown(nowSec)
	if rem > 0 then
		return false, rem
	end
	return true, 0
end

local function GivingWay()
	if not lastPlayerRequestMs then
		return false
	end
	local now = NowMs()
	if now - lastPlayerRequestMs >= GIVE_WAY_SEC * 1000 then
		giveWayStartedMs = nil
		giveWayBlocked = false
		return false
	end
	if giveWayBlocked then
		return false
	end
	if not giveWayStartedMs then
		giveWayStartedMs = now
	end
	if now - giveWayStartedMs >= GIVE_WAY_MAX_SEC * 1000 then
		giveWayBlocked = true
		giveWayStartedMs = nil
		return false
	end
	return true
end

local function ShouldPauseFullScan()
	if InCombat() then
		return true
	end
	if Agio.AH and Agio.AH.Gate and Agio.AH.Gate.IsBusy() then
		return true
	end
	if GivingWay() then
		return true
	end
	return false
end

local SchedulePageResume, FinishPageScan

local function OnGateRequestSent(kind)
	if not GIVE_WAY_KINDS[kind] then
		return
	end
	if fullState == "processing" or fullState == "writing" or fullState == "paused" then
		lastPlayerRequestMs = NowMs()
		return
	end
	if pageScanState == "running" or pageScanState == "paused" then
		lastPlayerRequestMs = NowMs()
		-- A player browse or search replaces the client's browse buffer: never consume that answer as ours.
		if kind == "browse" or kind == "search" then
			pageScanBrowseInvalid = true
			pageScanWaiting = nil
			pageScanLedgerMark = nil
			pageScanGen = pageScanGen + 1
			if pageScanRestarts >= PAGE_SCAN_MAX_RESTARTS then
				FinishPageScan("cancelled", "player_browse_limit", "fullscan.page.stopped", "Page-by-page fallback stopped after repeated player searches", "info")
				return
			end
			pageScanRestarts = pageScanRestarts + 1
			pageScanState = "paused"
			EmitFullScanState()
			SchedulePageResume(pageScanGen)
		end
	end
end

local function EnsureGateListener()
	if gateHooked then
		return
	end
	local gate = Agio.AH and Agio.AH.Gate
	if gate and type(gate.OnRequestSent) == "function" then
		gateHooked = true
		gate.OnRequestSent(OnGateRequestSent)
	end
end

-- Folds one replicate row into the per-item facts of the scan: the lowest unit price (buyout / count), the units
-- and the listings. Only real counts are kept; no market value is derived from them.
local function AccumulateRow(byItem, itemID, count, buyoutPrice)
	if IsSecret(itemID) or IsSecret(count) or IsSecret(buyoutPrice) then
		return
	end
	local id = tonumber(itemID)
	local buyout = tonumber(buyoutPrice)
	if not id or id <= 0 or not buyout or buyout <= 0 then
		return
	end
	local qty = math.floor(tonumber(count) or 1)
	if qty < 1 then
		qty = 1
	end
	local unitPrice = math.floor(buyout / qty)
	if unitPrice <= 0 then
		return
	end
	local row = byItem[id]
	if not row then
		row = { min = unitPrice, totalQty = 0, listings = 0 }
		byItem[id] = row
	end
	if unitPrice < row.min then
		row.min = unitPrice
	end
	row.totalQty = row.totalQty + qty
	row.listings = row.listings + 1
end

-- Stores one item of a Full Scan: its last known price in the house of the scan (HouseLatest, every house) and, through
-- History365.RecordScan, the player's price history. `history` is nil when the scan does not write the history (another
-- house). `house` nil (unknown) keeps the legacy routing of History365 by the open window.
---@param history table|nil  the history addon, or nil
---@param house string|nil
---@param id number
---@param row table  { min, totalQty, listings } of the item
---@param todayKey number
---@param hourKey number|nil
---@param stamp number  unix seconds of the reading
---@param partial boolean|nil true when the Auction House closed while the list was still arriving
local function RecordScanRow(history, house, id, row, todayKey, hourKey, stamp, partial)
	if debugRowHook then
		Agio.SafeCall("scanner", "fullscan.debugRow", debugRowHook, id, row)
	end
	local key = "i:" .. tostring(id)
	if house and Agio.HouseLatest then
		Agio.HouseLatest.RecordFor(house, key, row.min, stamp)
	end
	-- The usual price (Agio_History/UsualPrice.lua): only a complete scan writes it, one day per house and item.
	if not partial and house and Agio.UsualPrice then
		Agio.UsualPrice.RecordFor(house, key, row.min, stamp)
	end
	if history then
		local provider = Agio.MarketProvider and Agio.MarketProvider.GetItemPrices and Agio.MarketProvider.GetItemPrices(key) or nil
		history.RecordScan(key, row.min, row.totalQty, row.listings, todayKey, provider and provider.typical or nil, hourKey, house)
	end
end

local function WriteAccumulatedChunked(byItem, todayKey, nowSec)
	saveStartMs = NowMs()
	-- The house and partial flag are fixed for the whole write: read once here, not again while the rows are written.
	local house = scanHouse
	local partial = fullPartial
	local stamp = nowSec or NowSec()
	local keys = {}
	for id in pairs(byItem) do
		keys[#keys + 1] = id
	end
	local totalItems = #keys
	local idx = 1
	-- The writing phase counts the items it has saved (progress of the window bar).
	fullTotal = totalItems
	fullProgress = 0

	local function StepWrite()
		if ShouldPauseFullScan() then
			if pauseStartedMs == nil then
				pauseStartedMs = NowMs()
			end
			fullState = "paused"
			EmitFullScanState()
			if _G.C_Timer and _G.C_Timer.After then
				_G.C_Timer.After(FULL_PAUSE_SEC, function()
					Agio.SafeCall("scanner", "fullscan.resumeWrite", StepWrite)
				end)
			end
			return
		end
		if pauseStartedMs ~= nil then
			pausedMs = pausedMs + math.max(0, NowMs() - pauseStartedMs)
			pauseStartedMs = nil
		end

		fullState = "writing"
		-- The history addon is loaded before the first row: it holds the usual price too (Agio_History/UsualPrice.lua), and
		-- the neutral house's scan does not load it otherwise.
		local loaded = HistoryNow("fullscan.write")
		local history = WritesHistory(house) and loaded or nil
		local limit = math.min(idx + FULL_SCAN_CHUNK - 1, totalItems)
		for i = idx, limit do
			RecordScanRow(history, house, keys[i], byItem[keys[i]], todayKey, nil, stamp, partial)
		end
		idx = limit + 1
		fullProgress = idx - 1
		EmitFullScanState()

		if idx <= totalItems and _G.C_Timer and _G.C_Timer.After then
			_G.C_Timer.After(FULL_TICK_SEC, function()
				Agio.SafeCall("scanner", "fullscan.writeChunk", StepWrite)
			end)
			return
		end

		-- The hourly samples of the scan are stored now, while the Auction House may still be open.
		local flushed = HistoryNow("fullscan.flush")
		if flushed then
			flushed.FlushHourly()
		end
		local stampDone
		if partial then
			stampDone = StartCooldown(ownRequestSec or nowSec or NowSec())
		elseif fullSource == "external" and RemainingCooldown(nowSec) > 0 then
			-- Another addon's request already started the cooldown: reading its list does not move it.
			local meta = EnsureMeta()
			stampDone = meta.lastFullScanAt or (nowSec or NowSec())
		else
			stampDone = StartCooldown(nowSec or NowSec())
		end
		ownRequestSec = nil
		local doneMs = NowMs()
		lastReadMs = doneMs
		local durMs = math.max(0, doneMs - fullStartMs)
		local waitMs = (fullSource == "own" and firstEventMs) and math.max(0, math.floor(firstEventMs - fullStartMs)) or 0
		local arriveMs = (firstEventMs and readStartMs) and math.max(0, math.floor(readStartMs - firstEventMs)) or 0
		local readMs = (readStartMs and saveStartMs) and math.max(0, math.floor(saveStartMs - readStartMs)) or 0
		local saveMs = saveStartMs and math.max(0, math.floor(doneMs - saveStartMs)) or 0
		local totalPausedMs = math.max(0, math.floor(pausedMs))
		local op = fullOp
		fullState = "idle"
		fullProgress = totalItems
		fullTotal = totalItems
		fullOp = nil
		fullPartial = false
		if house then
			if partial then
				unfinishedByHouse[house] = "closed"
			else
				unfinishedByHouse[house] = nil
			end
		end
		EmitFullScanState(stampDone)
		if partial then
			Agio.Log("info", "scanner", "fullscan.partial", "Full AH scan stopped early: the Auction House closed while the list was arriving", {
				reason = "ah_closed_arriving",
				itemsUpdated = totalItems,
				source = fullSource,
				replicateEvents = replicateEvents,
				house = house,
				waitMs = waitMs,
				arriveMs = arriveMs,
				readMs = readMs,
				saveMs = saveMs,
				pausedMs = totalPausedMs,
			}, durMs, op)
			if house and Agio.HouseLatest then
				Agio.HouseLatest.Notify(house, nil, "fullscan")
			end
			EmitFullScanFinished("cancelled", totalItems)
			return
		end
		Agio.Log("info", "scanner", "fullscan.done", "Full AH scan completed", {
			itemsUpdated = totalItems,
			source = fullSource,
			replicateEvents = replicateEvents,
			house = house,
			waitMs = waitMs,
			arriveMs = arriveMs,
			readMs = readMs,
			saveMs = saveMs,
			pausedMs = totalPausedMs,
		}, durMs, op)
		-- The scan proved which items the house holds: the items it did not find are older than this stamp.
		if house and Agio.HouseLatest then
			Agio.HouseLatest.MarkFullScan(house, stamp)
			-- The house's readings changed: the listeners (the side panel, the Buy list) refresh from the store now.
			Agio.HouseLatest.Notify(house, nil, "fullscan")
		end
		if house and Agio.UsualPrice then
			Agio.UsualPrice.MarkScanDay(house, stamp)
		end
		if WritesHistory(house) and Agio.PriceLatest and Agio.PriceLatest.SetFullScanDay then
			local series = ActiveSeriesId()
			if series then
				Agio.PriceLatest.SetFullScanDay(series, todayKey)
			end
		end
		EmitFullScanFinished("done", totalItems)
	end

	StepWrite()
end

-- Sets the bookkeeping of one scan (own or external) and its state. The one place a scan starts its state. A scan
-- that starts cancels a pending external list and every settle timer still armed.
---@param source "own"|"external"
---@param state "waiting"|"processing"
local function BeginFullScan(source, state)
	EnsureGateListener()
	externalPending = false
	otherRequestedMs = nil
	otherGen = otherGen + 1
	replicateGen = replicateGen + 1
	fullState = state
	fullSource = source
	fullProgress = 0
	fullTotal = 0
	fullOp = Agio.NewOp and Agio.NewOp("fullscan") or nil
	fullStartMs = NowMs()
	if source == "own" then
		firstEventMs = nil
	end
	lastEventMs = nil
	maxEventGapMs = 0
	readStartMs = nil
	saveStartMs = nil
	lastPlayerRequestMs = nil
	giveWayStartedMs = nil
	giveWayBlocked = false
	pausedMs = 0
	pauseStartedMs = nil
	-- The house of the scan is fixed here, once: the window may close or switch house before the rows are written.
	scanHouse = OpenHouseNow()
	ownEmptyAttempts = 0
	ownEmptyReported = false
	fullSlow = false
	ownListSettling = false
	fullPartial = false
end

-- The one read pipeline of every Full Scan, own or external: the replicate list of the server is read in chunks,
-- folded per item, written with RecordScan, the cooldown starts and FULL_SCAN_FINISHED is emitted. The caller has
-- set the scan with BeginFullScan and has checked that the list is readable and holds items.
local function ProcessReplicateList()
	readStartMs = NowMs()
	local Api = Agio.AH.Api
	local total = Api.GetNumReplicateItems() or 0
	fullTotal = total
	fullProgress = 0
	-- Logged once per scan: the size the list has when it is read (it has stopped growing by now).
	Agio.Log("info", "scanner", "fullscan.list.settled", "Replicate list settled: reading its final size", {
		count = total,
		replicateEvents = replicateEvents,
		source = fullSource,
	}, nil, fullOp)

	local byItem = {}
	local idx = 0
	local todayKey = DayKey()

	local StepRead
	StepRead = function()
		if ShouldPauseFullScan() then
			if pauseStartedMs == nil then
				pauseStartedMs = NowMs()
			end
			fullState = "paused"
			EmitFullScanState()
			if _G.C_Timer and _G.C_Timer.After then
				_G.C_Timer.After(FULL_PAUSE_SEC, function()
					Agio.SafeCall("scanner", "fullscan.resumeRead", StepRead)
				end)
			end
			return
		end
		if pauseStartedMs ~= nil then
			pausedMs = pausedMs + math.max(0, NowMs() - pauseStartedMs)
			pauseStartedMs = nil
		end

		fullState = "processing"
		local limit = math.min(idx + FULL_SCAN_CHUNK - 1, total - 1)
		for i = idx, limit do
			local row = Api.GetReplicateItemRow(i)
			if row then
				AccumulateRow(byItem, row.itemID, row.count, row.buyout)
			end
		end
		idx = limit + 1
		fullProgress = idx
		EmitFullScanState()

		if idx < total and _G.C_Timer and _G.C_Timer.After then
			_G.C_Timer.After(FULL_TICK_SEC, function()
				Agio.SafeCall("scanner", "fullscan.readChunk", StepRead)
			end)
			return
		end

		-- The list may have grown while it was read (a pause of the server longer than the settle time): read the rest too.
		local grown = Api.CanReadReplicated() and Api.GetNumReplicateItems() or 0
		if grown > total then
			Agio.Log("info", "scanner", "fullscan.list.grown", "Replicate list grew while it was read: reading the rest", {
				from = total,
				count = grown,
			}, nil, fullOp)
			total = grown
			fullTotal = grown
			StepRead()
			return
		end

		WriteAccumulatedChunked(byItem, todayKey)
	end

	StepRead()
end

-- Why a replicate list requested by another addon must not be read now, or nil when it may be. Checked when its
-- event arrives and again after the settle time, because the window, the Sniper or a purchase can change meanwhile.
-- `atSettle`: the reread guard (a list read less than 5 s ago) is checked only then, so a list that arrives right after
-- our read settles (the status stays busy) and is dropped at the end, instead of being ignored at once.
---@param atSettle boolean
---@return string|nil
local function ExternalBlockReason(atSettle)
	if fullState ~= "idle" then
		return "running"
	end
	local Gate = Agio.AH and Agio.AH.Gate
	if not Gate or not Gate.IsAHOpen() then
		return Agio.Enums.PurchaseRefusal.AH_CLOSED
	end
	if SniperActive() then
		return "sniper"
	end
	if Gate.IsBusy() then
		return Agio.Enums.PurchaseRefusal.BUSY
	end
	if atSettle and lastReadMs and NowMs() - lastReadMs < REREAD_GUARD_MS then
		return "duplicate"
	end
	local Api = Agio.AH.Api
	if not Api.CanReadReplicated() then
		return "unreadable"
	end
	if (Api.GetNumReplicateItems() or 0) <= 0 then
		return "empty"
	end
	return nil
end

-- Runs after the settle of an external replicate list: reads it when nothing changed meanwhile.
local function ReadExternalAfterSettle()
	externalPending = false
	local reason = ExternalBlockReason(true)
	if reason then
		if otherRequestedMs ~= nil then
			otherRequestedMs = nil
			otherGen = otherGen + 1
		end
		Agio.Log("info", "scanner", "fullscan.external.dropped", "Replicate list of another addon dropped after the settle time", { reason = reason })
		-- The status was busy while the list settled: it goes idle now, and otherAddon clears at once.
		EmitFullScanState()
		return
	end
	BeginFullScan("external", "processing")
	EmitFullScanState()
	Agio.Log("info", "scanner", "fullscan.external.started", "Reading a replicate list that no press of ours waits for", { source = "external", house = scanHouse }, nil, fullOp)
	ProcessReplicateList()
end

-- An ignored event is logged once per scan and reason. The events themselves are only counted (replicateEvents of the
-- scan's end log), so a list that keeps arriving during a scan cannot fill the log.
---@param reason string
---@param msg string
---@param level "info"|"warn"
local function LogReplicateIgnoredOnce(reason, msg, level)
	if replicateLogged[reason] then
		return
	end
	replicateLogged[reason] = true
	Agio.Log(level, "scanner", "fullscan.external.ignored", msg, { reason = reason })
end

-- Arms the settle of the replicate list: OnReplicateSettled(gen) runs REPLICATE_SETTLE_SEC after the event that bumped
-- replicateGen to gen, and acts only while no later event or scan start has replaced it. Returns false without a timer.
---@return boolean
local function ArmReplicateSettle()
	if not (_G.C_Timer and _G.C_Timer.After) then
		return false
	end
	local gen = replicateGen
	_G.C_Timer.After(REPLICATE_SETTLE_SEC, function()
		Agio.SafeCall("scanner", "fullscan.settle", function()
			if gen ~= replicateGen then
				return
			end
			if fullState == "waiting" then
				-- Our own request: the list is read now that it has stopped growing (still empty: the wait goes on).
				local Api = Agio.AH.Api
				if Api.CanReadReplicated() and (Api.GetNumReplicateItems() or 0) > 0 then
					ProcessReplicateList()
				else
					ownListSettling = false
				end
			elseif externalPending then
				ReadExternalAfterSettle()
			end
		end)
	end)
	return true
end

-- An event of a replicate list that our own press did not ask for: another addon requested it. It is read once the
-- list has settled, and only when the Auction House is open and no guard refuses it.
local function OnExternalReplicate()
	if externalPending then
		-- Still arriving: the settle restarts with this event; a list that keeps arriving is read at the maximum wait.
		if NowMs() - externalStartMs >= EXTERNAL_MAX_WAIT_SEC * 1000 then
			ReadExternalAfterSettle()
			return
		end
		ArmReplicateSettle()
		return
	end
	local reason = ExternalBlockReason(false)
	if reason then
		if otherRequestedMs ~= nil then
			otherRequestedMs = nil
			otherGen = otherGen + 1
			EmitFullScanState()
		end
		LogReplicateIgnoredOnce(reason, "Replicate list of another addon not read", "info")
		return
	end
	if not (_G.C_Timer and _G.C_Timer.After) then
		LogReplicateIgnoredOnce("no_timer", "Replicate list of another addon not read: no timer", "warn")
		return
	end
	-- The first event of a new external list: its count starts here.
	replicateEvents = 1
	replicateLogged = {}
	externalPending = true
	externalStartMs = NowMs()
	firstEventMs = externalStartMs
	Agio.Log("info", "scanner", "fullscan.external.pending", "Replicate list requested by another addon: reading it once it has settled", { settleSec = REPLICATE_SETTLE_SEC })
	ArmReplicateSettle()
	-- The window is covered from this event on (the status is `waiting`, source external), not only when the read starts.
	EmitFullScanState()
end

-- REPLICATE_ITEM_LIST_UPDATE, registered once at load: the server's list is ready for every addon. While our own press
-- waits for it, it is ours; otherwise another addon requested it. The event fires once per chunk while the list arrives,
-- so every event restarts the settle and the list is read at its final size.
local function OnReplicateItemListUpdate()
	replicateGen = replicateGen + 1
	replicateEvents = replicateEvents + 1
	-- Only stop the page scan / clear the offer when the late full list is actually readable with items (B5).
	local LateApi = Agio.AH and Agio.AH.Api
	local openH = OpenHouseNow()
	if ((openH and unfinishedByHouse[openH] ~= nil) or pageScanState ~= "idle") and LateApi and LateApi.CanReadReplicated() and (LateApi.GetNumReplicateItems() or 0) > 0 then
		if pageScanState ~= "idle" then
			Scanner.StopPageScan("late_full_list")
		end
		if openH then
			unfinishedByHouse[openH] = nil
		end
		EmitFullScanState()
	end
	if fullState == "waiting" then
		local evNow = NowMs()
		if firstEventMs == nil then
			firstEventMs = evNow
		end
		if lastEventMs ~= nil then
			local gap = math.max(0, evNow - lastEventMs)
			if gap > maxEventGapMs then
				maxEventGapMs = gap
			end
		end
		lastEventMs = evNow
		-- Our own request is pending: its list is this scan's, however late. A list that reads 0 items, or is not readable
		-- yet, keeps the same scan waiting for the next update; the wait's timeout ends it.
		local Api = Agio.AH.Api
		local readable = Api.CanReadReplicated()
		if readable and (Api.GetNumReplicateItems() or 0) > 0 then
			ownListSettling = true
			if not ArmReplicateSettle() then
				ProcessReplicateList()
			end
			return
		end
		ownEmptyAttempts = ownEmptyAttempts + 1
		ownEmptyReported = ownEmptyReported or readable
		if ownEmptyAttempts == 1 then
			Agio.Log("info", "scanner", "fullscan.list.empty_wait", "Replicate list not ready: our scan keeps waiting for the next update", {
				attempt = ownEmptyAttempts, readable = readable, source = "own",
			}, math.max(0, NowMs() - fullStartMs), fullOp)
		end
		return
	end
	OnExternalReplicate()
end

-- Test hook: runs the real REPLICATE_ITEM_LIST_UPDATE handler once, as the client would after ReplicateItems.
function Scanner.HandleReplicateListForTests()
	OnReplicateItemListUpdate()
end

---@return boolean, string|number
function Scanner.StartFullScan()
	-- The cooldown is read from the history store: the store loads here, so the stamp of the last scan is known.
	HistoryNow("fullscan.start")
	local ok, reason = Scanner.CanFullScan()
	if not ok then
		local data = Scanner.DescribeBlock()
		data.reason = reason
		Agio.Log("info", "scanner", "fullscan.blocked", "Full scan cannot start", data)
		EmitFullScanState()
		return false, reason
	end

	if not Agio.AH.Api.CanReplicate() then
		Agio.Log("warn", "scanner", "fullscan.unsupported", "C_AuctionHouse.ReplicateItems unavailable")
		return false, "unsupported"
	end

	-- Our press starts its own count of replicate events (the end log reports it).
	replicateEvents = 0
	replicateLogged = {}
	ownRequestSec = NowSec()
	BeginFullScan("own", "waiting")
	EmitFullScanState()

	local sent = Agio.AH.Api.ReplicateItems()
	if not sent then
		Agio.Log("warn", "scanner", "fullscan.replicate_failed", "C_AuctionHouse.ReplicateItems was refused", nil, math.max(0, NowMs() - fullStartMs), fullOp)
		fullState = "idle"
		fullOp = nil
		ownRequestSec = nil
		EmitFullScanState()
		EmitFullScanFinished("failed", 0)
		return false, "replicate_failed"
	end

	-- The client accepted the request: the list comes with REPLICATE_ITEM_LIST_UPDATE, also when another addon's
	-- request (or the server's cooldown) answers it instead. The wait below covers both.
	Agio.Log("info", "scanner", "fullscan.started", "Requested C_AuctionHouse.ReplicateItems", { source = "own", house = scanHouse }, nil, fullOp)
	local waitOp = fullOp
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(FULL_SCAN_TIMEOUT_SEC, function()
			Agio.SafeCall("scanner", "fullscan.timeout", function()
				if fullState == "waiting" and fullOp == waitOp then
					-- Another addon can request and consume the same replicate: the data may already be readable
					-- although our event never fired. Use it instead of reporting a silent server.
					local Api = Agio.AH.Api
					if Api.CanReadReplicated() and (Api.GetNumReplicateItems() or 0) > 0 then
						Agio.Log("info", "scanner", "fullscan.recovered", "Replicate data was already readable after the wait", nil, FULL_SCAN_TIMEOUT_SEC * 1000, waitOp)
						ProcessReplicateList()
						return
					end
					-- The server answered with an empty list during the wait: the scan ends as empty, once, and starts the
					-- cooldown as every empty answer does. Without such an answer it ends as a timeout.
					local emptied = ownEmptyReported
					fullState = "idle"
					fullOp = nil
					ownRequestSec = nil
					if emptied then
						StartCooldown(NowSec())
						lastReadMs = NowMs()
					end
					EmitFullScanState()
					if emptied then
						Agio.Log("info", "scanner", "fullscan.empty", "Full AH scan returned 0 items", { source = "own", attempts = ownEmptyAttempts, replicateEvents = replicateEvents }, FULL_SCAN_TIMEOUT_SEC * 1000, waitOp)
						EmitFullScanFinished("empty", 0)
					else
						if scanHouse then
							unfinishedByHouse[scanHouse] = "timeout"
						end
						Agio.Log("warn", "scanner", "fullscan.timeout", "No REPLICATE_ITEM_LIST_UPDATE before the timeout", { timeoutSec = FULL_SCAN_TIMEOUT_SEC, attempts = ownEmptyAttempts, replicateEvents = replicateEvents, offerPageScan = true }, FULL_SCAN_TIMEOUT_SEC * 1000, waitOp)
						EmitFullScanState()
						EmitFullScanFinished("timeout", 0, { offerPageScan = true })
					end
				end
			end)
		end)
		_G.C_Timer.After(FULL_SCAN_SLOW_NOTICE_SEC, function()
			Agio.SafeCall("scanner", "fullscan.slow", function()
				-- Only a wait that is still silent is slow: any replicate event (an empty answer included) means the server answered.
				if fullState ~= "waiting" or fullOp ~= waitOp or replicateEvents > 0 then
					return
				end
				local Api = Agio.AH.Api
				if Api.CanReadReplicated() and (Api.GetNumReplicateItems() or 0) > 0 then
					return
				end
				fullSlow = true
				Agio.Log("warn", "scanner", "fullscan.slow", "No answer from the server after 30 s; still waiting", {
					attempts = ownEmptyAttempts, replicateEvents = replicateEvents,
				}, FULL_SCAN_SLOW_NOTICE_SEC * 1000, waitOp)
				EmitFullScanState()
			end)
		end)
	end
	return true, 0
end

-- AUCTION_HOUSE_CLOSED: the server never answers a request once the Auction House is closed, so our own wait for the
-- replicate list is cancelled at once. If chunks had already started arriving (settle timer still armed), keep reading the
-- prices already in the client but mark the scan as partial so it is never saved as complete. A list that finished arriving
-- (reading/writing already started) stays complete. The cooldown counts from our request.
local function OnAuctionHouseClosed()
	if pageScanState ~= "idle" then
		Scanner.StopPageScan("ah_closed")
	end
	if fullState ~= "waiting" or fullSource ~= "own" then
		return
	end
	if ownListSettling then
		local quietMs = lastEventMs and math.max(0, NowMs() - lastEventMs) or 0
		local thresholdMs = maxEventGapMs * 1.5
		local finished = (replicateEvents >= 2) and (quietMs >= thresholdMs)
		fullPartial = not finished
		local caseName = finished and "finished" or (replicateEvents < 2 and "single_event" or "short_quiet")
		Agio.Log("info", "scanner", "fullscan.ah_closed_arriving", "Auction House closed after replicate events arrived", {
			case = caseName,
			partial = fullPartial,
			events = replicateEvents,
			quietMs = quietMs,
			maxGapMs = maxEventGapMs,
			thresholdMs = thresholdMs,
		}, math.max(0, NowMs() - fullStartMs), fullOp)
		return
	end
	local waitedMs = math.max(0, NowMs() - fullStartMs)
	local op = fullOp
	local reqSec = ownRequestSec or NowSec()
	ownRequestSec = nil
	replicateGen = replicateGen + 1
	fullState = "idle"
	fullOp = nil
	fullSlow = false
	local stamp = StartCooldown(reqSec)
	if scanHouse then
		unfinishedByHouse[scanHouse] = "closed"
	end
	Agio.Log("info", "scanner", "fullscan.cancelled", "Full Scan cancelled: the Auction House closed before the server's list arrived", {
		reason = "ah_closed",
		source = "own",
		waitedSec = waitedMs / 1000,
		attempts = ownEmptyAttempts,
		replicateEvents = replicateEvents,
	}, waitedMs, op)
	EmitFullScanState(stamp)
	EmitFullScanFinished("cancelled", 0)
end

-- Deterministic offline test helper for Full Scan accumulation, cooldown and busy guards.
---@param rows table[]
---@param nowSec number|nil
---@return table
function Scanner.ProcessReplicateItemsForTests(rows, nowSec)
	local stamp = nowSec or NowSec()
	local ok, reason = Scanner.CanFullScan(stamp)
	if not ok then
		return { ok = false, reason = reason, itemsUpdated = 0 }
	end

	fullSource = "own"
	fullStartMs = NowMs()
	scanHouse = OpenHouseNow()
	local house = scanHouse
	local byItem = {}
	if type(rows) == "table" then
		for i = 1, #rows do
			local r = rows[i]
			if type(r) == "table" then
				AccumulateRow(byItem, r.itemID, r.count, r.buyoutPrice)
			end
		end
	end

	local todayKey = DayKey(stamp)
	local hourKey = (Agio.HistoryStore and Agio.HistoryStore.HourKey) and Agio.HistoryStore.HourKey(stamp) or math.floor(stamp / 3600)
	local updated = 0
	local loaded = HistoryNow("fullscan.replicate")
	local history = WritesHistory(house) and loaded or nil
	for id, row in pairs(byItem) do
		RecordScanRow(history, house, id, row, todayKey, hourKey, stamp)
		updated = updated + 1
	end
	if history then
		history.FlushHourly(todayKey, hourKey)
	end
	if house and Agio.HouseLatest then
		Agio.HouseLatest.MarkFullScan(house, stamp)
		Agio.HouseLatest.Notify(house, nil, "fullscan")
	end
	if house and Agio.UsualPrice then
		Agio.UsualPrice.MarkScanDay(house, stamp)
	end
	if WritesHistory(house) and Agio.PriceLatest and Agio.PriceLatest.SetFullScanDay then
		local series = ActiveSeriesId()
		if series then
			Agio.PriceLatest.SetFullScanDay(series, todayKey)
		end
	end

	StartCooldown(stamp)
	fullState = "idle"
	fullProgress = updated
	fullTotal = updated
	EmitFullScanState(stamp)
	Agio.Log("info", "scanner", "fullscan.test.done", "Processed test replicate items", { itemsUpdated = updated })
	EmitFullScanFinished("done", updated)
	return { ok = true, itemsUpdated = updated, remainingCooldown = FULL_SCAN_COOLDOWN_SEC }
end

-- =========================================================================
-- Daily passive market provider scanner (1x per UTC day, ~150 items/tick)
-- =========================================================================

local function ShouldPausePassive()
	if InCombat() then
		return true
	end
	if Agio.AH and Agio.AH.Gate and Agio.AH.Gate.IsAHOpen() then
		return true
	end
	return false
end

-- Records one provider snapshot of an item: its latest price always (core), and its history when the history addon is
-- loaded and the item is relevant (the history addon decides that).
---@param series string
---@param key string
---@param minB number|nil
---@param mkt number|nil
---@param hist number|nil
---@param day number
local function RecordPassive(series, key, minB, mkt, hist, day)
	if Agio.PriceLatest then
		Agio.PriceLatest.Publish(series, key, day, { lowest = minB, typical = mkt, longTerm = hist })
	end
	local history = Agio.History365
	if history then
		history.RecordSnapshot(key, minB, mkt, hist, day)
	end
end

--- Starts the daily passive snapshot of every provider item: once per UTC day and series, in chunks, paused while the
--- Auction House is open. Every item gets its latest price in the core; the history addon, when it is loaded, keeps the
--- relevant items only. The snapshot never loads the history addon, so it runs at the Auction House window.
---@param nowDay number|nil
---@return boolean, string|nil
function Scanner.StartPassiveScan(nowDay)
	if passiveRunning then
		return false, "running"
	end
	local series = ActiveSeriesId()
	if not series then
		return false, "unresolved_series"
	end
	local today = nowDay or DayKey()
	if PassiveDayOf(series) == today then
		Scanner.StartExternalIngest()
		return false, "already_ran"
	end
	if not Agio.MarketProvider or type(Agio.MarketProvider.GetAllItemKeys) ~= "function" then
		return false, "no_bridge"
	end

	passiveRunning = true
	-- The key list (cold, a sort of the whole pricebook) and the first chunk run on the next frame, after the opening of the
	-- window that asked for them. The same keys and chunks as when they ran at once.
	local function Begin()
		local keys = Agio.MarketProvider.GetAllItemKeys()
		if type(keys) ~= "table" or #keys == 0 then
			passiveRunning = false
			return
		end
		local op = Agio.NewOp and Agio.NewOp("passive") or nil
		local t0 = NowMs()
		local total = #keys
		local idx = 1
		local recorded = 0

		local function Step()
			if ShouldPausePassive() then
				if _G.C_Timer and _G.C_Timer.After then
					_G.C_Timer.After(PASSIVE_PAUSE_SEC, function()
						Agio.SafeCall("scanner", "passive.resume", Step)
					end)
				else
					passiveRunning = false
				end
				return
			end

			local limit = math.min(idx + PASSIVE_SCAN_CHUNK - 1, total)
			for i = idx, limit do
				local key = keys[i]
				local p = Agio.MarketProvider.GetItemPrices(key)
				-- A desktop-app row has the age of its file: StartExternalIngest records it on that day, never on today.
				if p and not p.fromApp and (p.lowest or p.typical or p.longTerm) then
					RecordPassive(series, key, p.lowest, p.typical, p.longTerm, today)
					recorded = recorded + 1
				end
			end
			idx = limit + 1

			if idx <= total and _G.C_Timer and _G.C_Timer.After then
				_G.C_Timer.After(PASSIVE_TICK_SEC, function()
					Agio.SafeCall("scanner", "passive.tick", Step)
				end)
				return
			end

			passiveRunning = false
			SetPassiveDay(series, today)
			Scanner.StartExternalIngest()
			local durMs = math.max(0, NowMs() - t0)
			Agio.Log("info", "scanner", "passive.done", "Daily passive provider snapshot completed", {
				day = today,
				series = series,
				scanned = total,
				recorded = recorded,
			}, durMs, op)
		end

		Step()
	end
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(0, function()
			Agio.SafeCall("scanner", "passive.begin", Begin)
		end)
	else
		Begin()
	end
	return true, nil
end

-- Deterministic offline test helper for the daily passive scanner.
---@param nowDay number|nil
---@return table
function Scanner.RunPassiveScanForTests(nowDay)
	local series = ActiveSeriesId()
	if not series then
		return { skipped = true, reason = "unresolved_series", recorded = 0 }
	end
	local today = nowDay or DayKey()
	if PassiveDayOf(series) == today then
		return { skipped = true, reason = "already_ran", recorded = 0 }
	end
	if ShouldPausePassive() then
		return { paused = true, reason = "ah_open", recorded = 0 }
	end
	if not Agio.MarketProvider or type(Agio.MarketProvider.GetAllItemKeys) ~= "function" then
		return { skipped = true, reason = "no_bridge", recorded = 0 }
	end

	local keys = Agio.MarketProvider.GetAllItemKeys()
	local recorded = 0
	for i = 1, #keys do
		local key = keys[i]
		local p = Agio.MarketProvider.GetItemPrices(key)
		if p and not p.fromApp and (p.lowest or p.typical or p.longTerm) then
			RecordPassive(series, key, p.lowest, p.typical, p.longTerm, today)
			recorded = recorded + 1
		end
	end
	SetPassiveDay(series, today)
	Agio.Log("info", "scanner", "passive.test.done", "Daily passive test scan completed", {
		day = today,
		series = series,
		recorded = recorded,
	})
	return { skipped = false, paused = false, recorded = recorded, day = today }
end

function Scanner.ResetForTests()
	fullState = "idle"
	fullSource = "own"
	fullProgress = 0
	fullTotal = 0
	fullOp = nil
	externalPending = false
	lastReadMs = nil
	replicateEvents = 0
	replicateLogged = {}
	replicateGen = replicateGen + 1
	otherRequestedMs = nil
	otherGen = otherGen + 1
	ownRequestSec = nil
	lastPlayerRequestMs = nil
	giveWayStartedMs = nil
	giveWayBlocked = false
	pausedMs = 0
	pauseStartedMs = nil
	firstEventMs = nil
	lastEventMs = nil
	maxEventGapMs = 0
	readStartMs = nil
	saveStartMs = nil
	fullSlow = false
	ownListSettling = false
	fullPartial = false
	unfinishedByHouse = {}
	pageScanState = "idle"
	pageScanHouse = nil
	pageScanCause = nil
	pageScanStartMs = 0
	pageScanOp = nil
	pageScanPage = 0
	pageScanTotalPages = 0
	pageScanItems = {}
	pageScanCount = 0
	pageScanCursor = 0
	pageScanGen = pageScanGen + 1
	pageScanWaiting = nil
	pageScanLedgerMark = nil
	pageScanBrowseInvalid = false
	pageScanRetries = 0
	pageScanRestarts = 0
	debugRowHook = nil
	passiveRunning = false
	externalIngestRunning = false
	externalSessionLatest = {}
end

local function ExternalDownloadTimeOf(series)
	local pl = Agio.PriceLatest --[[@as table|nil]]
	return pl and pl.ExternalDownloadTime and pl.ExternalDownloadTime(series) or nil
end

local function SetExternalDownloadTime(series, dlTime)
	local pl = Agio.PriceLatest --[[@as table|nil]]
	if pl and pl.SetExternalDownloadTime then
		pl.SetExternalDownloadTime(series, dlTime)
	end
end

local function HourKey(nowSec)
	if Agio.HistoryStore and Agio.HistoryStore.HourKey then
		return Agio.HistoryStore.HourKey(nowSec)
	end
	return math.floor((nowSec or NowSec()) / 3600)
end

local function RecordExternalSnapshot(series, key, p, day, hour)
	if Agio.PriceLatest then
		Agio.PriceLatest.Publish(series, key, day, {
			lowest = p.lowest,
			typical = p.typical,
			longTerm = p.longTerm,
			listings = p.listings,
		})
	end
	local history = Agio.History365 --[[@as table|nil]]
	if history then
		history.RecordSnapshot(key, p.lowest, p.typical, p.longTerm, day)
		if p.typical and hour and history.BufferHourly then
			history.BufferHourly(key, p.typical, hour)
		end
	end
end

--- Ingests external desktop-app market snapshots whenever a newer downloadTime is available.
---@return boolean started, string|nil reason
function Scanner.StartExternalIngest()
	if externalIngestRunning then
		return false, "running"
	end
	local series = ActiveSeriesId()
	if not series then
		return false, "unresolved_series"
	end
	local bridge = Agio.MarketProvider --[[@as table|nil]]
	local dlTime = bridge and bridge.GetExternalDownloadTime and bridge.GetExternalDownloadTime() or 0
	if dlTime <= 0 then
		return false, "no_external_data"
	end
	local historyLoaded = Agio.History365 ~= nil
	local lastPersisted = ExternalDownloadTimeOf(series) or 0
	if dlTime <= lastPersisted then
		return false, "already_ingested"
	end
	if not historyLoaded and externalSessionLatest[series] == dlTime then
		return false, "already_ingested_session"
	end
	local keys = bridge and bridge.GetExternalItemKeys and bridge.GetExternalItemKeys() or {}
	if not bridge or type(keys) ~= "table" or #keys == 0 then
		return false, "empty"
	end

	externalIngestRunning = true
	local op = Agio.NewOp and Agio.NewOp("extingest") or nil
	local t0 = NowMs()
	local total = #keys
	local idx = 1
	local recorded = 0
	local day = DayKey(dlTime)
	local hour = HourKey(dlTime)

	local function Step()
		if ShouldPausePassive() then
			if _G.C_Timer and _G.C_Timer.After then
				_G.C_Timer.After(PASSIVE_PAUSE_SEC, function()
					Agio.SafeCall("scanner", "external.ingest.resume", Step)
				end)
			else
				externalIngestRunning = false
			end
			return
		end

		local limit = math.min(idx + PASSIVE_SCAN_CHUNK - 1, total)
		for i = idx, limit do
			local key = keys[i]
			local p = bridge.GetItemPrices(key)
			-- An item Agio Sync answers for is not recorded here: its price has another time.
			if p and p.fromApp and p.asOfHour and (p.lowest or p.typical or p.longTerm) then
				RecordExternalSnapshot(series, key, p, day, hour)
				recorded = recorded + 1
			end
		end
		idx = limit + 1

		if idx <= total and _G.C_Timer and _G.C_Timer.After then
			_G.C_Timer.After(PASSIVE_TICK_SEC, function()
				Agio.SafeCall("scanner", "external.ingest.tick", Step)
			end)
			return
		end

		externalIngestRunning = false
		if Agio.History365 then
			Agio.History365.FlushHourly(day, hour)
			SetExternalDownloadTime(series, dlTime)
		else
			externalSessionLatest[series] = dlTime
		end
		local durMs = math.max(0, NowMs() - t0)
		Agio.Log("info", "scanner", "external.ingest.done", "External desktop-app snapshot ingested", {
			downloadTime = dlTime,
			day = day,
			hour = hour,
			series = series,
			scanned = total,
			recorded = recorded,
			historyLoaded = Agio.History365 ~= nil,
		}, durMs, op)
	end

	Step()
	return true, nil
end

--- Deterministic offline test helper for downloadTime-tracked external ingestion.
---@return table
function Scanner.RunExternalIngestForTests()
	local series = ActiveSeriesId()
	if not series then
		return { skipped = true, reason = "unresolved_series", recorded = 0 }
	end
	local bridge = Agio.MarketProvider --[[@as table|nil]]
	local dlTime = bridge and bridge.GetExternalDownloadTime and bridge.GetExternalDownloadTime() or 0
	if dlTime <= 0 then
		return { skipped = true, reason = "no_external_data", recorded = 0 }
	end
	local historyLoaded = Agio.History365 ~= nil
	local lastPersisted = ExternalDownloadTimeOf(series) or 0
	if dlTime <= lastPersisted then
		return { skipped = true, reason = "already_ingested", recorded = 0 }
	end
	if not historyLoaded and externalSessionLatest[series] == dlTime then
		return { skipped = true, reason = "already_ingested_session", recorded = 0 }
	end
	if ShouldPausePassive() then
		return { paused = true, reason = "ah_open", recorded = 0 }
	end
	local keys = bridge and bridge.GetExternalItemKeys and bridge.GetExternalItemKeys() or {}
	if not bridge or type(keys) ~= "table" or #keys == 0 then
		return { skipped = true, reason = "empty", recorded = 0 }
	end

	local day = DayKey(dlTime)
	local hour = HourKey(dlTime)
	local recorded = 0
	for i = 1, #keys do
		local key = keys[i]
		local p = bridge.GetItemPrices(key)
		if p and p.fromApp and p.asOfHour and (p.lowest or p.typical or p.longTerm) then
			RecordExternalSnapshot(series, key, p, day, hour)
			recorded = recorded + 1
		end
	end
	if Agio.History365 then
		Agio.History365.FlushHourly(day, hour)
		SetExternalDownloadTime(series, dlTime)
	else
		externalSessionLatest[series] = dlTime
	end
	return {
		skipped = false,
		paused = false,
		recorded = recorded,
		downloadTime = dlTime,
		day = day,
		hour = hour,
	}
end

local function OnReplicateRequested(own)
	if own or fullState ~= "idle" then
		return
	end
	local gate = Agio.AH and Agio.AH.Gate
	if not (gate and gate.IsAHOpen()) then
		return
	end
	if RemainingCooldown() == 0 then
		StartCooldown(NowSec())
	end
	otherRequestedMs = NowMs()
	otherGen = otherGen + 1
	local gen = otherGen
	Agio.Log("info", "scanner", "fullscan.other_addon.requested", "Another addon requested a Full Scan", {
		cooldownSec = RemainingCooldown(),
	})
	EmitFullScanState()
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(OTHER_ADDON_MAX_SEC, function()
			Agio.SafeCall("scanner", "fullscan.other_addon.expire", function()
				if otherGen == gen and otherRequestedMs ~= nil then
					otherRequestedMs = nil
					EmitFullScanState()
				end
			end)
		end)
	end
end

local function EnsureReplicateHook()
	if replicateHooked then
		return
	end
	local Api = Agio.AH and Agio.AH.Api
	if Api and type(Api.OnReplicateRequested) == "function" and Api.OnReplicateRequested(OnReplicateRequested) then
		replicateHooked = true
	end
end

--- Optional dev hook called for each row written during a Full Scan (nil in normal play).
---@param fn fun(itemID: number, row: table)|nil
function Scanner.SetDebugRowHook(fn)
	debugRowHook = type(fn) == "function" and fn or nil
end

local function CancelParkedPageRequest()
	local gate = Agio.AH and Agio.AH.Gate
	if gate and type(gate.CancelUser) == "function" then
		gate.CancelUser(Agio.Enums.PurchaseRefusal.CANCELLED, function(kind)
			return kind == "refresh"
		end)
	end
end

local function ResetPageScanState()
	pageScanGen = pageScanGen + 1
	pageScanState = "idle"
	pageScanHouse = nil
	pageScanCause = nil
	pageScanOp = nil
	pageScanItems = {}
	pageScanCount = 0
	pageScanPage = 0
	pageScanTotalPages = 0
	pageScanCursor = 0
	pageScanWaiting = nil
	pageScanLedgerMark = nil
	pageScanBrowseInvalid = false
	pageScanRetries = 0
	pageScanRestarts = 0
end

FinishPageScan = function(outcome, reason, logEvent, logMsg, level)
	if pageScanState == "idle" then
		return false, 0
	end
	CancelParkedPageRequest()
	local itemsSaved = pageScanCount
	local house = pageScanHouse
	local cause = pageScanCause
	local op = pageScanOp
	local durMs = math.max(0, NowMs() - pageScanStartMs)
	ResetPageScanState()
	if house then
		if reason == "ah_closed" then
			-- The cause stays: a request without an answer starts no turn, so "closed" would be cleared at once.
			unfinishedByHouse[house] = cause or "closed"
		elseif outcome == "done" or reason == "player_stop" or reason == "late_full_list" then
			unfinishedByHouse[house] = nil
		end
	end
	if house and itemsSaved > 0 and Agio.HouseLatest then
		Agio.HouseLatest.Notify(house, nil, "pagescan")
	end
	Agio.Log(level or "info", "scanner", logEvent, logMsg, {
		reason = reason,
		itemsUpdated = itemsSaved,
		house = house,
	}, durMs, op)
	EmitFullScanState()
	EmitFullScanFinished(outcome, itemsSaved, { pageScan = true, partial = true })
	return true, itemsSaved
end

local function RecordBrowseRows(fromPos)
	local Api = Agio.AH and Agio.AH.Api
	if not Api or type(Api.GetBrowseResults) ~= "function" then
		return 0, 0
	end
	local raw = Api.GetBrowseResults()
	if type(raw) ~= "table" then
		return 0, 0
	end
	local total = #raw
	local startIdx = math.max(1, (tonumber(fromPos) or 0) + 1)
	if startIdx > total then
		return 0, total
	end
	local house = pageScanHouse
	local stamp = NowSec()
	local todayKey = DayKey(stamp)
	local history = WritesHistory(house) and HistoryNow("pagescan.write") or nil
	local added = 0
	for i = startIdx, total do
		local entry = raw[i]
		local itemKey = type(entry) == "table" and entry.itemKey or nil
		if type(itemKey) == "table" and tonumber(itemKey.itemID) and itemKey.itemID > 0 then
			local keyStr = Api.KeyString and Api.KeyString(itemKey) or ("i:" .. tostring(itemKey.itemID))
			local minPrice = tonumber(entry.minPrice) or 0
			local qty = tonumber(entry.totalQuantity) or 0
			if minPrice > 0 then
				if house and Agio.HouseLatest then
					Agio.HouseLatest.RecordFor(house, keyStr, minPrice, stamp)
				end
				if history then
					history.RecordScan(keyStr, minPrice, qty, 1, todayKey, nil, nil, house)
				end
				if not pageScanItems[keyStr] then
					pageScanItems[keyStr] = true
					pageScanCount = pageScanCount + 1
				end
				added = added + 1
			end
		end
	end
	return added, total
end

local SendNextPageRequest

SchedulePageResume = function(gen)
	if not (_G.C_Timer and type(_G.C_Timer.After) == "function") then
		return
	end
	_G.C_Timer.After(PAGE_SCAN_PAUSE_SEC, function()
		Agio.SafeCall("scanner", "fullscan.page.resume", function()
			if pageScanState == "idle" or gen ~= pageScanGen then
				return
			end
			SendNextPageRequest()
		end)
	end)
end

local function ArmPageWatchdog(gen, kind)
	if not (_G.C_Timer and type(_G.C_Timer.After) == "function") then
		return
	end
	_G.C_Timer.After(PAGE_SCAN_TIMEOUT_SEC, function()
		Agio.SafeCall("scanner", "fullscan.page.timeout", function()
			if pageScanState == "idle" or gen ~= pageScanGen then
				return
			end
			if pageScanRetries < PAGE_SCAN_MAX_RETRIES then
				pageScanRetries = pageScanRetries + 1
				Agio.Log("warn", "scanner", "fullscan.page.retry", "No browse answer; retrying page scan request", {
					kind = kind,
					retry = pageScanRetries,
				}, PAGE_SCAN_TIMEOUT_SEC * 1000, pageScanOp)
				if kind == "browse" then
					pageScanBrowseInvalid = true
				end
				SendNextPageRequest()
				return
			end
			FinishPageScan("failed", "timeout", "fullscan.page.timeout", "Page-by-page fallback stopped: server did not answer", "warn")
		end)
	end)
end

local function SendPageKind(kind)
	local Query = Agio.AH and Agio.AH.Query
	if not Query then
		return false, "no_query"
	end
	if kind == "browse" then
		local ok, reason = Query.Browse("", nil, nil, "pagescan")
		if not ok then
			return false, reason
		end
		pageScanGen = pageScanGen + 1
		local gen = pageScanGen
		pageScanWaiting = "browse"
		pageScanBrowseInvalid = false
		pageScanCursor = 0
		pageScanLedgerMark = Query.BrowseLedger().sent
		pageScanState = "running"
		EmitFullScanState()
		ArmPageWatchdog(gen, "browse")
		return true, nil
	end
	local ok, reason = Query.RequestMoreBrowse("pagescan")
	if not ok then
		return false, reason
	end
	pageScanGen = pageScanGen + 1
	local gen = pageScanGen
	pageScanWaiting = "more"
	pageScanState = "running"
	EmitFullScanState()
	ArmPageWatchdog(gen, "more")
	return true, nil
end

SendNextPageRequest = function()
	if pageScanState == "idle" then
		return
	end
	if SniperActive() or ShouldPauseFullScan() then
		pageScanState = "paused"
		EmitFullScanState()
		SchedulePageResume(pageScanGen)
		return
	end
	local needBrowse = (pageScanPage == 0) or pageScanBrowseInvalid
	local kind = needBrowse and "browse" or "more"
	local ok, reason = SendPageKind(kind)
	if ok then
		return
	end
	local gate = Agio.AH and Agio.AH.Gate
	if gate and type(gate.ParkUser) == "function" then
		local parkGen = pageScanGen
		pageScanState = "paused"
		EmitFullScanState()
		gate.ParkUser("refresh", reason, function()
			if pageScanState == "idle" or parkGen ~= pageScanGen then
				return false
			end
			return SendPageKind(kind)
		end, {
			automatic = true,
			onDrop = function(dropReason)
				if pageScanState == "idle" or parkGen ~= pageScanGen then
					return
				end
				FinishPageScan("failed", dropReason or "dropped", "fullscan.page.dropped", "Page-by-page fallback stopped: request dropped", "warn")
			end,
		})
		return
	end
	FinishPageScan("failed", reason or "send_failed", "fullscan.page.failed", "Page-by-page fallback could not send browse query", "warn")
end

local function OnPageBrowseUpdated()
	if pageScanState == "idle" or pageScanWaiting ~= "browse" then
		return
	end
	if pageScanBrowseInvalid then
		return
	end
	local Query = Agio.AH and Agio.AH.Query
	local ledger = Query and type(Query.BrowseLedger) == "function" and Query.BrowseLedger() or nil
	if ledger and pageScanLedgerMark and ledger.sent ~= pageScanLedgerMark then
		return
	end
	pageScanWaiting = nil
	pageScanLedgerMark = nil
	pageScanRetries = 0
	pageScanGen = pageScanGen + 1
	pageScanPage = pageScanPage + 1
	local added, total = RecordBrowseRows(0)
	pageScanCursor = total
	local Api = Agio.AH and Agio.AH.Api
	local full = Api and type(Api.HasFullBrowseResults) == "function" and Api.HasFullBrowseResults() == true
	if total == 0 then
		FinishPageScan("empty", "empty_browse", "fullscan.page.empty", "Page-by-page fallback returned no auctions", "info")
		return
	end
	if full or not (Api and Api.Has and Api.Has("RequestMoreBrowseResults")) then
		FinishPageScan("done", "complete", "fullscan.page.done", "Page-by-page fallback scan finished (not a Full Scan)", "info")
		return
	end
	if added == 0 then
		Agio.Log("debug", "scanner", "fullscan.page.zero_priced", "Browse page had no positive unit prices", { page = pageScanPage }, nil, pageScanOp)
	end
	EmitFullScanState()
	SendNextPageRequest()
end

local function OnPageBrowseAdded()
	if pageScanState == "idle" or pageScanWaiting ~= "more" or pageScanBrowseInvalid then
		return
	end
	pageScanWaiting = nil
	pageScanGen = pageScanGen + 1
	local added, total = RecordBrowseRows(pageScanCursor)
	pageScanCursor = total
	local Api = Agio.AH and Agio.AH.Api
	local full = Api and type(Api.HasFullBrowseResults) == "function" and Api.HasFullBrowseResults() == true
	if full then
		pageScanRetries = 0
		pageScanPage = pageScanPage + 1
		FinishPageScan("done", "complete", "fullscan.page.done", "Page-by-page fallback scan finished (not a Full Scan)", "info")
		return
	end
	if added == 0 then
		if pageScanRetries < PAGE_SCAN_MAX_RETRIES then
			pageScanRetries = pageScanRetries + 1
			SendNextPageRequest()
			return
		end
		FinishPageScan("failed", "empty_page", "fullscan.page.timeout", "Page-by-page fallback stopped: empty page with more results pending", "warn")
		return
	end
	pageScanRetries = 0
	pageScanPage = pageScanPage + 1
	EmitFullScanState()
	SendNextPageRequest()
end

--- Starts the optional page-by-page fallback scan offered after a 120 s timeout (#231).
--- Starts only on an explicit player click, sends real browse queries through Agio.AH.Query,
--- and never marks the house as fully scanned (#246).
---@return boolean started, string|nil reason
function Scanner.StartPageScan()
	if pageScanState ~= "idle" or fullState ~= "idle" then
		return false, "running"
	end
	if Agio.AH and Agio.AH.Gate and not Agio.AH.Gate.IsAHOpen() then
		return false, Agio.Enums.PurchaseRefusal.AH_CLOSED
	end
	if SniperActive() then
		return false, "sniper"
	end
	EnsureGateListener()
	pageScanHouse = OpenHouseNow()
	pageScanCause = pageScanHouse and unfinishedByHouse[pageScanHouse] or nil
	if pageScanHouse then
		unfinishedByHouse[pageScanHouse] = nil
	end
	pageScanState = "running"
	pageScanStartMs = NowMs()
	pageScanOp = Agio.NewOp and Agio.NewOp("pagescan") or nil
	pageScanPage = 0
	pageScanTotalPages = 0
	pageScanItems = {}
	pageScanCount = 0
	pageScanCursor = 0
	pageScanWaiting = nil
	pageScanLedgerMark = nil
	pageScanBrowseInvalid = false
	pageScanRetries = 0
	pageScanRestarts = 0
	lastPlayerRequestMs = nil
	giveWayStartedMs = nil
	giveWayBlocked = false
	Agio.Log("info", "scanner", "fullscan.page.started", "Started page-by-page fallback scan", { house = pageScanHouse }, nil, pageScanOp)
	EmitFullScanState()
	SendNextPageRequest()
	return true, nil
end

--- Stops an active page-by-page fallback scan, keeping already-read prices without marking the scan complete (#246).
---@param reason string|nil
---@return boolean stopped, number itemsSaved
function Scanner.StopPageScan(reason)
	return FinishPageScan("cancelled", reason or "player_stop", "fullscan.page.stopped", "Page-by-page fallback scan stopped (incomplete)", "info")
end

-- Test seam: puts the scanner into an unfinished/page-reading state for QA preview scenes.
function Scanner.SetOfferPageScanForTests(on, houseOverride)
	local house = houseOverride or OpenHouseNow()
	if on == "reading" then
		if house then
			unfinishedByHouse[house] = nil
		end
		pageScanState = "running"
		pageScanPage = 2
		pageScanTotalPages = 10
		EmitFullScanState()
		return
	end
	pageScanState = "idle"
	if not house then
		return
	end
	if on == "closed" or on == "timeout" then
		unfinishedByHouse[house] = on
	elseif on == true then
		unfinishedByHouse[house] = "timeout"
	else
		unfinishedByHouse[house] = nil
	end
	EmitFullScanState()
end

Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnPageBrowseUpdated)
Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", OnPageBrowseAdded)

-- Registered once at load, so the list is read whoever requested it (our press or another addon's scan).
Agio.Events.RegisterWoWEvent("REPLICATE_ITEM_LIST_UPDATE", OnReplicateItemListUpdate)
-- The event hub keeps every listener: this one cancels our own wait when the Auction House closes (see OnAuctionHouseClosed).
Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", OnAuctionHouseClosed)
Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", function()
	EnsureReplicateHook()
	EnsureGateListener()
end)
EnsureReplicateHook()
EnsureGateListener()

Agio.Events.RegisterWoWEvent("PLAYER_ENTERING_WORLD", function()
	if externalLoginArmed then
		return
	end
	externalLoginArmed = true
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(3, function()
			Agio.SafeCall("scanner", "external.ingest.login", Scanner.StartExternalIngest)
		end)
	end
end)

-- The daily passive snapshot is not started at login: it writes the history addon, which loads on demand (see
-- StartPassiveScan). The Auction House window starts it when it opens.
