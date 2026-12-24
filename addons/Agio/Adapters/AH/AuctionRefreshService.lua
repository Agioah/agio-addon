-- Agio.AH.Refresh: the 'R' refresh of the Auction House window and the status the window shows (AH_REFRESH_STATE: idle,
-- busy or Full Scan with its progress). R runs at once: the window binds the function that performs the refresh of its
-- active tab, and that function sends the player's request (a request the client is not ready for is parked by the
-- gate and sent on readiness). Before it refreshes, R stops everything in flight (see StopInFlight). Nothing refreshes
-- by itself.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Gate = Agio.AH.Gate
local Enums = Agio.Enums
local State = Enums.RefreshState
local Source = Enums.RefreshSource
local Refusal = Enums.PurchaseRefusal

---@class TWAHRefresh
local Refresh = {}
Agio.AH.Refresh = Refresh

local LOG = "ah.refresh"

local function NowSeconds()
	return _G.GetTime and _G.GetTime() or 0
end

---@class TWAHRefreshBinding
---@field perform fun() Refreshes the active tab (never blocks on charts or history).
---@field stopBuys fun(reason: string): table|nil Stops the purchases of the window that wait for the player (the buy
---  coordinator, see Coordinator.StopAll) and returns what it stopped.

---@type TWAHRefreshBinding|nil
local binding = nil

---@type fun(): boolean|nil Cancels the posting waiting for its confirmation; true when one was dropped (see BindPostingCancel).
local postingCancel = nil

--- Stops everything in flight before a refresh: the gate's parked and held requests, the purchase hold and the busy flag
--- (Gate.StopAll), the posting waiting for its confirmation (the canceller bound by BindPostingCancel, its modal closes on
--- AH_POST_CANCELLED) and the purchases the window holds for the player (binding.stopBuys). A request already sent to the
--- client is not undone: its answer still settles it. Logs one refresh.stop_all line with what was stopped.
---@param source TWRefreshSource
local function StopInFlight(source)
	local started = NowSeconds()
	local gate = Gate.StopAll(Refusal.CANCELLED)
	-- The canceller belongs to the posting service: an error in it is logged and counts as no posting dropped, so R still runs.
	local posting = false
	if postingCancel then
		local ok, dropped = Agio.SafeCall(LOG, "refresh.posting_cancel", postingCancel)
		posting = ok == true and dropped == true
	end
	local buys = (binding and binding.stopBuys and binding.stopBuys(Refusal.CANCELLED)) or {}
	Agio.Log("info", LOG, "refresh.stop_all", "R stopped the work in flight before refreshing", {
		source = source,
		parkedRequest = gate.parked,
		heldRequest = gate.held,
		busyCleared = gate.busy,
		busyKind = gate.busyKind,
		purchaseHoldEnded = gate.purchaseHold,
		postingCancelled = posting,
		commodityCancelled = buys.commodityCancelled == true,
		askModalClosed = buys.askModal == true,
		pendingRowReset = buys.rowReset == true,
		duration = math.floor(math.max(0, NowSeconds() - started) * 10 + 0.5) / 10,
	})
end

--- Current status of the refresh and of a running Full Scan.
---@return TWRefreshStatus
function Refresh.GetStatus()
	local scanner = Agio.AuctionScanner
	local scan = scanner and scanner.GetFullScanStatus and scanner.GetFullScanStatus() or nil
	local state = State.IDLE
	local progress = nil
	if scan and scan.state ~= "idle" then
		state = State.FULL_SCAN
		local total = tonumber(scan.total) or 0
		progress = (total > 0) and math.min(1, (tonumber(scan.progress) or 0) / total) or 0
	elseif Gate.IsBusy() then
		state = State.BUSY
	end
	return { state = state, progress = progress, scan = scan }
end

local function Publish()
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_REFRESH_STATE", Refresh.GetStatus())
	end
end

--- Binds the window: `perform` refreshes the active tab.
---@param b TWAHRefreshBinding|nil
function Refresh.Bind(b)
	binding = b
end

--- Binds the canceller of the posting waiting for its confirmation. Agio_AH's posting service calls it once, when it
--- loads: this core file never names that service, so the dependency points from Agio_AH to the core only.
---@param fn fun(): boolean|nil returns true when a posting was dropped
function Refresh.BindPostingCancel(fn)
	postingCancel = fn
end

--- Stops everything in flight (StopInFlight), then refreshes the active tab now. The R button and the hotkey pass their
--- source, which is logged; nothing is queued here. Returns false when no window is bound.
---@param source TWRefreshSource
---@return boolean ok
function Refresh.RequestRefresh(source)
	if not binding then
		return false
	end
	StopInFlight(source or Source.BUTTON)
	Agio.Log("debug", LOG, "refresh.fast", "AH refresh requested", { source = source or Source.BUTTON })
	binding.perform()
	return true
end

if Agio.Events and Agio.Events.On then
	-- A Full Scan changes the status the window shows (its bar): republish it.
	local scanEv = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.FULL_SCAN_STATE) or "FULL_SCAN_STATE"
	Agio.Events.On(scanEv, function()
		Publish()
	end)
end
