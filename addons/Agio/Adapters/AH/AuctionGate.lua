-- Agio.AH.Gate: the one gate for every request the addon sends to the Auction House. It knows whether the window is
-- open, whether a purchase or posting is still awaiting its answer (the busy flag, with a safety timeout) and whether
-- the client's message system is throttled.
--
-- A browsing request (the explicit item search, the R key, browse, Full Scan, the Sniper page) that the client refuses
-- (throttled, or a purchase in flight holds the throttle) is parked in ONE slot (Gate.ParkUser) and sent as soon as the
-- client is ready; a newer player action replaces the parked one (the older one is dropped, its onDrop receives REPLACED).
-- A purchase (the buy start and confirm, kinds "bid" and "commodity") is never refused for the throttle: the client queues
-- it (AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED) and sends it when it can, and it drops it only when its queue is full
-- (AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED, see Agio_AH's purchase service). A purchase is still refused BUSY while another one is
-- in flight, and it is never parked: only the player's next click sends it.
-- Resume: the client's readiness (AH_THROTTLE_READY, emitted when the throttle lifts or a purchase ends), the end of a
-- busy flag by its safety timeout and a short poll (Gate.PARK_POLL_SECONDS) while a request waits send the parked request.
-- No waiting request outlives Gate.PARK_TIMEOUT_SECONDS: it is dropped and its onDrop tells the caller why.
-- Purchase priority: a purchase in flight (from its first request until its result or cancel) holds the auction
-- throttle for itself (Gate.BeginPurchaseHold). While it holds, the browsing queries are deferred and parked, never sent,
-- so the purchase confirm goes out at once; they are sent when the purchase ends. A purchase quote that waits for its
-- confirm click holds for Gate.PURCHASE_QUOTE_HOLD_SECONDS at most, so a quote nobody confirms cannot block searches.
-- The Full Scan start is refused while a purchase holds (Gate.PurchaseHoldRefusal); the Sniper's next page is parked
-- like a browsing query (Gate.CanSend("sniper")) and sent once the hold ends.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Refusal = Agio.Enums.PurchaseRefusal

---@class TWAHGate
local Gate = {}
Agio.AH = Agio.AH or {}
Agio.AH.Gate = Gate

local LOG = "ah.gate"

--- Seconds a request may stay unanswered before the busy flag is released by itself.
Gate.AH_BUSY_TIMEOUT = 5
--- Seconds between two checks of the waiting request while one waits (the safety poll).
Gate.PARK_POLL_SECONDS = 0.25
--- Seconds a parked request may wait before it is dropped (the player is told).
Gate.PARK_TIMEOUT_SECONDS = 8
--- Seconds a purchase quote may hold the auction throttle while it waits for its Confirmar click (see BeginPurchaseHold).
Gate.PURCHASE_QUOTE_HOLD_SECONDS = 10
--- Seconds the client may report busy/throttled continuously before the gate tries one request instead of waiting forever (#219).
Gate.THROTTLE_STUCK_SECONDS = 8

local ahOpen = false
local busy = false
local busyKind = nil
local busyToken = 0
local timeoutHandler = nil

-- The browsing queries: refused while the Auction House is closed, and held (BUSY) behind a purchase in flight. The Full Scan start and the Sniper's pages are queries too ("fullscan", "sniper"), and so are the
-- steps of the Buy tab's price refresh ("refresh"): an automatic query that a purchase holds and a player request waits ahead of.
local QUERY_KINDS = { search = true, browse = true, favorites = true, owned = true, fullscan = true, sniper = true, refresh = true }

-- The purchase requests (the buy start and the confirm). The client's throttle never refuses them: it queues them.
local PURCHASE_KINDS = { bid = true, commodity = true }

-- The requests a window in browse mode never sends (Ver subasta, no Auction House open): purchases, postings, cancels, the
-- Full Scan and the Sniper. The window hides their controls; this refusal is the second line of defence.
local BROWSE_REFUSED = { bid = true, commodity = true, post = true, cancel = true, fullscan = true, sniper = true }

-- The background queries that yield to a player request waiting in the one slot: the Sniper's pages and category browses
-- ("sniper") and the price refresh's batches ("refresh", the Sniper's key batches too). A player search that waits is sent
-- first: the background query is refused BUSY here, then held behind the parked request (ParkAutomatic) or retried by its owner.
local YIELDING_KINDS = { sniper = true, refresh = true }

-- The purchase in flight that holds the auction throttle: { kind, since }, nil when none holds it (see BeginPurchaseHold).
local purchaseHold = nil
local purchaseHoldToken = 0

local pollArmed = false
-- The kind and the time of the last request the gate let through (the diagnostics of a blocked client action).
local lastCallKind = nil
local lastCallAt = nil
-- Read-only listeners of the requests the gate lets through (see Gate.OnRequestSent).
local sentListeners = {}
-- The one player request waiting for the client:
-- { kind, reason, send, onSent, onRefused, onDrop, parkedAt, expiresAt, attempts }.
local userPark = nil
-- The automatic request held behind the parked player request (see ParkAutomatic), or nil.
local heldRequest = nil
local resuming = false
-- Continuous throttle tracking for stuck recovery (#219).
local throttledSince = nil
local stuckTried = false
local stuckRetryActive = false

-- Forward declarations: the busy timer and the poll both resume the waiting request.
local Resume, ArmPoll, Poll

local function Now()
	return _G.GetTime and _G.GetTime() or 0
end

--- Seconds since `since`, rounded to a tenth (log durations).
local function Since(since)
	if not since then
		return 0
	end
	return math.floor(math.max(0, Now() - since) * 10 + 0.5) / 10
end

---@return boolean
function Gate.IsAHOpen()
	return ahOpen
end

---@param open boolean
function Gate.SetAHOpen(open)
	ahOpen = open == true
end

---@return boolean
function Gate.IsBusy()
	return busy
end

--- The kind of the request that holds the busy flag ("bid", "commodity", "post" or "cancel"), nil when none does.
---@return string|nil
function Gate.GetBusyKind()
	return busy and busyKind or nil
end

--- Registers the one function called when the safety timeout releases a request that never got its answer
--- (the buy service names it in the log and clears its pending record).
---@param fn fun(kind: string|nil)|nil
function Gate.SetTimeoutHandler(fn)
	timeoutHandler = fn
end

--- Raises or releases the busy flag. `kind` names the request that raised it ("commodity" quote or confirm, "bid"
--- buyout, "post"), so a timeout in the log says which request never got its answer. Every busy -> idle transition
--- resumes the waiting request: by the readiness event when the purchase ends, and directly when the safety timeout
--- releases the flag (the case where no answer ever came).
---@param flag boolean
---@param kind string|nil
function Gate.SetBusy(flag, kind)
	local wasBusy = busy
	busy = flag == true
	busyKind = busy and kind or nil
	busyToken = busyToken + 1
	local token = busyToken
	-- A request in flight just ended: the parked player request may send now, and the views that were waiting to
	-- navigate too.
	if wasBusy and not busy and Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_THROTTLE_READY")
	end
	if busy and _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(Gate.AH_BUSY_TIMEOUT, function()
			if busyToken == token and busy then
				busy = false
				Agio.Log("warn", LOG, "busy.timeout", "Cleared busy state after safety timeout",
					{ timeout = Gate.AH_BUSY_TIMEOUT, kind = kind or "unknown" })
				if timeoutHandler then
					timeoutHandler(kind)
				end
				-- The UI owns the pending confirm state: it must release the button and the pointer.
				if Agio.Events and Agio.Events.Emit then
					Agio.Events.Emit("AH_BUSY_TIMEOUT", kind)
				end
				-- The purchase is over: the parked player request is sent now.
				Resume("busy_timeout")
			end
		end)
	end
end

--- True when the client can take a request right now (its message system is not throttled).
---@return boolean
function Gate.IsReadyToSend()
	local ready = Agio.AH.Api.IsMessageSystemReady()
	if ready then
		throttledSince = nil
		stuckTried = false
	elseif throttledSince == nil then
		throttledSince = Now()
	end
	return ready
end

--- Why the gate is currently not taking requests: "busy" (a request or purchase holds it), "throttled" (the client
--- message system is busy), or nil when ready (#219).
---@return string|nil
function Gate.WaitReason()
	if busy or purchaseHold then
		return Refusal.BUSY
	end
	if not Gate.IsReadyToSend() then
		return Refusal.THROTTLED
	end
	return nil
end

--- True when the client has been throttled for at least THROTTLE_STUCK_SECONDS and the one recovery try has not run (#219).
---@return boolean
function Gate.IsThrottledStuck()
	if throttledSince == nil or stuckTried then
		return false
	end
	return (Now() - throttledSince) >= Gate.THROTTLE_STUCK_SECONDS
end

--- True while a purchase in flight holds the auction throttle (its browsing queries are deferred).
---@return boolean
function Gate.IsPurchaseHeld()
	return purchaseHold ~= nil
end

-- The verdict without logs: the reason a request of this kind may not be sent now, nil when it may. A purchase in flight
-- holds a request; a purchase in flight holds the browsing queries only. The client's throttle refuses every kind except
-- the purchases: the client queues a purchase request itself and drops it only when its queue is full.
local function Verdict(kind)
	if busy then
		return Refusal.BUSY
	end
	if purchaseHold and QUERY_KINDS[kind] then
		return Refusal.BUSY
	end
	-- While the parked request itself is sent again (resuming), it never yields to itself: a search with several texts sends a
	-- "refresh" query.
	if userPark and not userPark.automatic and YIELDING_KINDS[kind] and not resuming then
		return Refusal.BUSY
	end
	if not PURCHASE_KINDS[kind] and not stuckRetryActive and not Gate.IsReadyToSend() then
		return Refusal.THROTTLED
	end
	return nil
end

--- The kind of the last request the gate let through and its age in seconds (nil, nil when none was sent yet).
---@return string|nil kind
---@return number|nil ageSec
function Gate.LastCall()
	if not lastCallKind then
		return nil, nil
	end
	return lastCallKind, Since(lastCallAt)
end

--- Registers a read-only listener, called with the kind of every request the gate lets through (CanSend ok). It never
--- changes a decision: a listener that raises is logged by Agio.SafeCall and the request goes on as before.
---@param fn fun(kind: string)
function Gate.OnRequestSent(fn)
	sentListeners[#sentListeners + 1] = fn
end

-- Logs a request of `kind` that a purchase in flight holds (request.deferred_for_buy). Needs a purchase in flight.
local function LogDeferred(kind, reason)
	Agio.Log("info", LOG, "request.deferred_for_buy", "Request deferred: a purchase is in flight and has the auction throttle", {
		kind = kind, reason = reason, purchaseKind = purchaseHold and purchaseHold.kind or nil,
		heldSec = purchaseHold and Since(purchaseHold.since) or nil,
	})
end

--- May a request of this kind be sent now? A purchase in flight or the client's throttle refuse it.
---@param kind string "search" | "refresh" | "browse" | "fullscan" | "sniper" | "cancel" | "bid" | "commodity" | "post"
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal BUSY | THROTTLED
function Gate.CanSend(kind)
	local reason = Verdict(kind)
	-- A browsing query is never sent once the Auction House is closed (the session has ended).
	if not ahOpen and QUERY_KINDS[kind] then
		reason = Refusal.AH_CLOSED
	end
	-- Browse mode (Ver subasta): an action is refused whatever the client says, the auction house is not open.
	if BROWSE_REFUSED[kind] and Agio.AH and Agio.AH.IsBrowse and Agio.AH.IsBrowse() then
		reason = Refusal.BROWSING
	end
	if reason == nil then
		lastCallKind = kind
		lastCallAt = Now()
		for i = 1, #sentListeners do
			Agio.SafeCall(LOG, "sent.listener", sentListeners[i], kind)
		end
		return true, nil
	end
	if reason == Refusal.AH_CLOSED then
		Agio.Log("warn", LOG, "request.refused", "Request not sent: the auction house is closed", { kind = kind, reason = reason })
	elseif reason == Refusal.BROWSING then
		Agio.Log("warn", LOG, "request.refused_browse", "Request not sent: the window is in browse mode, no auction house is open",
			{ kind = kind, reason = reason })
	elseif QUERY_KINDS[kind] and purchaseHold then
		-- A purchase in flight has the auction throttle: the query is parked and sent when the purchase ends.
		LogDeferred(kind, reason)
	elseif YIELDING_KINDS[kind] and userPark and not userPark.automatic then
		Agio.Log("info", LOG, "request.yielded", "Background request yields: a player request waits for the auction house", {
			kind = kind, reason = reason, waitingKind = userPark.kind,
		})
	elseif reason == Refusal.BUSY then
		Agio.Log("warn", LOG, "request.refused", "Request not sent: a purchase or posting is still in flight",
			{ kind = kind, reason = reason })
	else
		Agio.Log("warn", LOG, "request.refused", "Request not sent: the auction message system is throttled",
			{ kind = kind, reason = reason })
	end
	return false, reason
end

--- The refusal of a request of `kind` that a purchase in flight holds: BUSY while it holds the auction throttle, nil when
--- none does. For the senders that do not pass CanSend (the Full Scan start, which sends its own replicate request): the
--- caller refuses the start as busy. A held request is logged as deferred (request.deferred_for_buy).
---@param kind string
---@return TWPurchaseRefusal|nil
function Gate.PurchaseHoldRefusal(kind)
	if not (purchaseHold and QUERY_KINDS[kind]) then
		return nil
	end
	LogDeferred(kind, Refusal.BUSY)
	return Refusal.BUSY
end

-- ---------------------------------------------------------------------------
-- The parked player request (one slot) and the automatic request held behind it
-- ---------------------------------------------------------------------------

-- Calls the onDrop handler of a request that ended without being sent (logged by Agio.SafeCall).
local function NotifyDrop(p, reason, info)
	if p.onDrop then
		Agio.SafeCall(LOG, "user.park.onDrop", p.onDrop, reason, info)
	end
end

-- Drops the automatic request held behind the parked one (a newer request replaced it, or a cancel ended it).
local function DropHeld(reason)
	local h = heldRequest
	if not h then
		return false
	end
	heldRequest = nil
	local info = { attempts = h.attempts, waitedSec = Since(h.parkedAt), cancelled = true }
	Agio.Log("info", LOG, "user.park.cancelled", "Parked user request dropped", {
		kind = h.kind, reason = reason, attempts = h.attempts, waitedSec = info.waitedSec, held = true,
	})
	NotifyDrop(h, reason, info)
	return true
end

-- The held request takes the slot once the parked one has left it (sent, failed, timed out or replaced).
local function PromoteHeld(trigger)
	if userPark or not heldRequest then
		return false
	end
	userPark = heldRequest
	heldRequest = nil
	Agio.Log("info", LOG, "user.park.followup", "Held request now waits for the client", {
		kind = userPark.kind, trigger = trigger, attempts = userPark.attempts, waitedSec = Since(userPark.parkedAt),
	})
	return true
end

-- Drops the parked request when filter(kind) passes (every request when filter is nil), and the held request likewise.
-- With `promote`, a dropped parked request hands the slot to the held request (unless the Auction House closed).
local function DropUser(reason, filter, promote)
	local dropped = false
	local p = userPark
	if p and (not filter or filter(p.kind)) then
		userPark = nil
		dropped = true
		local info = { attempts = p.attempts, waitedSec = Since(p.parkedAt), cancelled = true }
		Agio.Log("info", LOG, "user.park.cancelled", "Parked user request dropped", {
			kind = p.kind, reason = reason, attempts = p.attempts, waitedSec = info.waitedSec,
		})
		NotifyDrop(p, reason, info)
		if promote and reason ~= Refusal.AH_CLOSED then
			PromoteHeld("cancel")
		end
	end
	local h = heldRequest
	if h and (not filter or filter(h.kind)) then
		dropped = DropHeld(reason) or dropped
	end
	return dropped
end

-- An automatic request (a refresh nobody asked for at this moment: after a posting, a bag refresh, a purchase reload)
-- never replaces a player request. It waits behind a parked player request and is sent right after it, or it is dropped
-- when that request searches the same item. Among automatic requests the latest one wins (`collapsed` counts the ones it
-- replaced, carried to the sent request's info).
local function ParkAutomatic(request)
	local p, h = userPark, heldRequest
	if p and not p.automatic then
		if p.kind == "search" and request.kind == "search" and request.itemKey and p.itemKey
			and Agio.ItemKey.Same(p.itemKey, request.itemKey) then
			Agio.Log("info", LOG, "user.park.superseded", "Automatic search dropped: the parked player request searches the same item",
				{ kind = request.kind, reason = request.reason })
			NotifyDrop(request, Refusal.REPLACED, { attempts = 1, waitedSec = 0, cancelled = true })
			return
		end
		if h and not h.automatic then
			Agio.Log("info", LOG, "user.park.yielded", "Automatic request dropped: a player request already waits behind the parked one",
				{ kind = request.kind, reason = request.reason })
			NotifyDrop(request, Refusal.REPLACED, { attempts = 1, waitedSec = 0, cancelled = true })
			return
		end
		request.collapsed = h and (h.collapsed + 1) or 0
		DropHeld(Refusal.REPLACED)
		heldRequest = request
		Agio.Log("info", LOG, "user.park.held", "Automatic request held behind the parked player request", {
			kind = request.kind, reason = request.reason, purchaseKind = p.kind, collapsed = request.collapsed,
			timeoutSec = Gate.PARK_TIMEOUT_SECONDS,
		})
		ArmPoll()
		return
	end
	if p then
		request.collapsed = p.collapsed + 1
		DropUser(Refusal.REPLACED, nil, false)
		userPark = request
		Agio.Log("info", LOG, "user.park.collapsed", "Waiting automatic request replaced by a newer one", {
			kind = request.kind, reason = request.reason, collapsed = request.collapsed,
		})
		ArmPoll()
		return
	end
	userPark = request
	Agio.Log("info", LOG, "user.park", "Automatic request parked until the auction house is ready", {
		kind = request.kind, reason = request.reason, attempts = 1, timeoutSec = Gate.PARK_TIMEOUT_SECONDS,
	})
	ArmPoll()
end

--- Parks the one player request that the client refused for now (throttled or busy). `send()` is the whole request again
--- (it passes the gate itself) and returns (ok, reason). Handlers, all optional:
---   onSent(info)            the request was sent once the client was ready
---   onRefused(reason, info) still refused at the retry: it stays parked
---   onDrop(reason, info)    the request ended without being sent. info.cancelled is true for a dismissal (a newer
---                           action replaced it, the window closed, a cancel); info.timeout is true when it waited longer
---                           than Gate.PARK_TIMEOUT_SECONDS; otherwise the retry itself failed with `reason`.
---   automatic               true for a request nobody asked for at this moment: it never replaces a player request
---                           (see ParkAutomatic); itemKey names the item it searches (same-item automatic searches drop).
--- `info` is { attempts, waitedSec, collapsed }.
--- A purchase (kind "buy") is never parked: the client forbids a purchase confirm that a timer sends, so a purchase the
--- client refuses is answered at once (onDrop with the refusal, logged) and the player's next click sends it again.
---@param kind string what the request is ("search", "browse", "sniper", ...; never "buy")
---@param reason TWPurchaseRefusal the refusal that parked it (THROTTLED or BUSY)
---@param send fun(): boolean, TWPurchaseRefusal|nil
---@param handlers table|nil
function Gate.ParkUser(kind, reason, send, handlers)
	local h = handlers or {}
	local request = {
		kind = kind, reason = reason, send = send, onSent = h.onSent, onRefused = h.onRefused, onDrop = h.onDrop,
		parkedAt = Now(), expiresAt = Now() + Gate.PARK_TIMEOUT_SECONDS, attempts = 1,
		automatic = h.automatic == true, itemKey = h.itemKey, collapsed = 0,
	}
	if kind == "buy" then
		Agio.Log("warn", LOG, "user.park.refused_buy", "A purchase is never parked: it is sent only by the player's click", {
			reason = reason,
		})
		NotifyDrop(request, reason, { attempts = 1, waitedSec = 0, cancelled = false })
		return
	end
	if request.automatic then
		ParkAutomatic(request)
		return
	end
	-- A newer player action replaces the parked request (automatic or not) and the request held behind it.
	DropUser(Refusal.REPLACED, nil, false)
	userPark = request
	Agio.Log("info", LOG, "user.park", "User request parked until the auction house is ready", {
		kind = kind, reason = reason, attempts = 1, timeoutSec = Gate.PARK_TIMEOUT_SECONDS,
	})
	ArmPoll()
end

--- Drops the parked player request when `filter(kind)` is true (the parked request when filter is nil), and the query
--- held behind it likewise. Its onDrop receives `reason`. Returns true when one was dropped.
--- A dropped parked request hands the slot to the request held behind it, except when the Auction House closed.
---@param reason TWPurchaseRefusal
---@param filter fun(kind: string): boolean|nil
---@return boolean
function Gate.CancelUser(reason, filter)
	return DropUser(reason, filter, true)
end

-- ---------------------------------------------------------------------------
-- Hard timeout and the safety poll
-- ---------------------------------------------------------------------------

-- Drops the waiting requests when they outlived PARK_TIMEOUT_SECONDS. The caller's onDrop shows the refusal and returns
-- its control to idle.
local function ExpireWaiting()
	-- A browsing query that waits behind a purchase in flight does not age: its clock restarts when the purchase ends.
	if purchaseHold then
		if userPark and QUERY_KINDS[userPark.kind] then
			userPark.expiresAt = Now() + Gate.PARK_TIMEOUT_SECONDS
		end
		if heldRequest and QUERY_KINDS[heldRequest.kind] then
			heldRequest.expiresAt = Now() + Gate.PARK_TIMEOUT_SECONDS
		end
	end
	local p = userPark
	if p and Now() >= p.expiresAt then
		userPark = nil
		local info = { attempts = p.attempts, waitedSec = Since(p.parkedAt), timeout = true, cancelled = false }
		Agio.Log("warn", LOG, "user.park.timeout", "Parked user request timed out: released, the player is told", {
			kind = p.kind, reason = p.reason, attempts = p.attempts, waitedSec = info.waitedSec,
			timeoutSec = Gate.PARK_TIMEOUT_SECONDS,
		})
		NotifyDrop(p, p.reason, info)
		PromoteHeld("timeout")
	end
	local h = heldRequest
	if h and Now() >= h.expiresAt then
		heldRequest = nil
		local info = { attempts = h.attempts, waitedSec = Since(h.parkedAt), timeout = true, cancelled = false }
		Agio.Log("warn", LOG, "user.park.timeout", "Held request timed out: released, the player is told", {
			kind = h.kind, reason = h.reason, attempts = h.attempts, waitedSec = info.waitedSec, held = true,
			timeoutSec = Gate.PARK_TIMEOUT_SECONDS,
		})
		NotifyDrop(h, h.reason, info)
	end
end

-- The safety poll: while a request waits, it re-checks every PARK_POLL_SECONDS whether the request can go now, so a
-- missing readiness event or a busy flag that never reports back cannot leave a request waiting for ever.
ArmPoll = function()
	if pollArmed or not (userPark or heldRequest) or not (_G.C_Timer and _G.C_Timer.After) then
		return
	end
	pollArmed = true
	_G.C_Timer.After(Gate.PARK_POLL_SECONDS, function()
		pollArmed = false
		Poll()
	end)
end

Poll = function()
	-- Stuck-throttle recovery (#219): run BEFORE ExpireWaiting so a click that was the first observer of the
	-- throttle still gets its single retry at THROTTLE_STUCK_SECONDS instead of expiring without ever being sent.
	if userPark and not busy and not purchaseHold and not Gate.IsReadyToSend() and Gate.IsThrottledStuck() then
		stuckTried = true
		Agio.Log("warn", LOG, "throttle.stuck_retry", "Client stayed throttled past 8 s: trying waiting request once", {
			kind = userPark.kind, waitedSec = Since(throttledSince), thresholdSec = Gate.THROTTLE_STUCK_SECONDS,
		})
		stuckRetryActive = true
		local ok, err = pcall(Resume, "stuck_retry")
		stuckRetryActive = false
		if not ok then
			Agio.Log("error", LOG, "throttle.stuck_retry_error", "Stuck throttle retry failed", { err = tostring(err) })
		end
	end
	ExpireWaiting()
	if userPark and Verdict(userPark.kind) == nil then
		Agio.Log("info", LOG, "poll.resume", "Safety poll found the auction house ready: sending the waiting request", {
			user = userPark.kind,
		})
		Resume("poll")
	end
	ArmPoll()
end

-- ---------------------------------------------------------------------------
-- Resume
-- ---------------------------------------------------------------------------

-- One retry of the held request. A send that raises is logged by Agio.SafeCall and counts as a failed retry.
local function Retry(kind, send)
	local called, sentOk, reason = Agio.SafeCall(LOG, "retry." .. tostring(kind), send)
	if not called then
		return false, Refusal.CALL_FAILED
	end
	return sentOk, reason
end

-- Sends the parked player request. A refused request keeps its place. When the parked request goes out, the request held
-- behind it takes the slot and is tried at once (it waits for readiness when the client refuses it).
Resume = function(trigger)
	if resuming then
		return
	end
	resuming = true
	local again = true
	while again do
		again = false
		local p = userPark
		if p then
			local ok, reason = Retry(p.kind, p.send)
			if ok ~= false then
				userPark = nil
				local info = { attempts = p.attempts, waitedSec = Since(p.parkedAt), collapsed = p.collapsed }
				Agio.Log("info", LOG, "user.park.sent", "Parked user request sent on readiness", {
					kind = p.kind, trigger = trigger, attempts = p.attempts, waitedSec = info.waitedSec,
				})
				if p.onSent then
					Agio.SafeCall(LOG, "user.park.onSent", p.onSent, info)
				end
				again = PromoteHeld("sent")
			elseif reason == Refusal.THROTTLED or reason == Refusal.BUSY then
				p.attempts = p.attempts + 1
				if p.onRefused then
					Agio.SafeCall(LOG, "user.park.onRefused", p.onRefused, reason, { attempts = p.attempts, waitedSec = Since(p.parkedAt) })
				end
			else
				userPark = nil
				local info = { attempts = p.attempts, waitedSec = Since(p.parkedAt) }
				Agio.Log("warn", LOG, "user.park.dropped", "Parked user request could not be sent", {
					kind = p.kind, reason = reason, attempts = p.attempts, waitedSec = info.waitedSec,
				})
				NotifyDrop(p, reason or Refusal.CALL_FAILED, info)
				PromoteHeld("dropped")
			end
		end
	end
	resuming = false
	ArmPoll()
end

-- ---------------------------------------------------------------------------
-- Purchase priority: a purchase in flight holds the auction throttle
-- ---------------------------------------------------------------------------

--- Puts a purchase in flight on the auction throttle, from its first request until its result or cancel. While it holds,
--- the browsing queries (search, browse, owned, favorites) are deferred and parked (see Verdict), so the purchase confirm
--- goes out at once. `windowSec` bounds the hold by itself (the quote waiting for its Confirmar click); nil means the hold
--- ends with the purchase's result or cancel, or with the busy flag's safety timeout (the buy service ends it then).
--- Calling it again moves the bound and keeps the hold's start.
---@param kind string "commodity" (the start), "quote" (the price waits for its confirm), "confirm" or "bid"
---@param windowSec number|nil
function Gate.BeginPurchaseHold(kind, windowSec)
	purchaseHoldToken = purchaseHoldToken + 1
	local token = purchaseHoldToken
	if purchaseHold then
		purchaseHold.kind = kind
	else
		purchaseHold = { kind = kind, since = Now() }
		Agio.Log("info", LOG, "buy.priority.hold", "Purchase in flight: browsing and search requests wait until it ends", {
			kind = kind, windowSec = windowSec,
		})
	end
	if windowSec and _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(windowSec, function()
			if purchaseHoldToken == token then
				Gate.EndPurchaseHold("window_timeout")
			end
		end)
	end
end

--- Ends the purchase hold: its result, its cancel, its busy timeout or its quote window. The parked browsing queries are
--- sent at once when the client is ready (else they keep waiting). Returns false when no hold was on.
---@param reason string why it ends ("result", "cancelled", "busy_timeout", "window_timeout", ...)
---@return boolean ended
function Gate.EndPurchaseHold(reason)
	local h = purchaseHold
	if not h then
		return false
	end
	purchaseHold = nil
	purchaseHoldToken = purchaseHoldToken + 1
	Agio.Log(reason == "window_timeout" and "warn" or "info", LOG, "buy.priority.released",
		"Purchase ended: browsing and search requests may go again", {
			kind = h.kind, reason = reason, heldSec = Since(h.since),
		})
	Resume(reason)
	return true
end

--- Stops everything the gate holds: the parked player request and the automatic request held behind it (their onDrop runs
--- with `reason`, nothing is sent), the purchase hold (the browsing queries it deferred are not sent either) and the busy
--- flag. A purchase sent and still unanswered (busy kind "bid" or "commodity") keeps the busy flag and the purchase hold: its
--- answer settles it, and releasing the gate now would let another purchase overtake that answer. The one reset of the end of
--- a session (AUCTION_HOUSE_CLOSED, see Buy.OnAHClosed) and of the R refresh (Refresh.RequestRefresh). Returns what it stopped:
--- `kept` is true when a sent purchase kept the gate.
---@param reason TWPurchaseRefusal
---@return { parked: boolean, held: boolean, busy: boolean, busyKind: string|nil, purchaseHold: boolean, kept: boolean }
function Gate.StopAll(reason)
	local purchaseSent = busy and (busyKind == "bid" or busyKind == "commodity")
	local stopped = {
		parked = userPark ~= nil,
		held = heldRequest ~= nil,
		busy = busy and not purchaseSent,
		busyKind = busy and busyKind or nil,
		purchaseHold = purchaseHold ~= nil and not purchaseSent,
		kept = purchaseSent == true,
	}
	-- The waiting requests go first: ending the purchase hold resumes the parked browsing queries, and they must not be sent.
	DropUser(reason, nil, false)
	if not purchaseSent then
		Gate.EndPurchaseHold(reason)
		Gate.SetBusy(false)
	end
	return stopped
end

--- Offline tests: forces the open and busy flags without the client.
---@param open boolean|nil
---@param isBusy boolean|nil
function Gate.SetStateForTests(open, isBusy)
	if open ~= nil then
		ahOpen = open == true
	end
	if isBusy ~= nil then
		busy = isBusy == true
		busyToken = busyToken + 1
	end
end

--- True while a request waits for the client: the parked one or the one held behind it. An automatic search checks this
--- before it is sent, so it never goes ahead of a waiting player request.
---@return boolean
function Gate.HasWaitingUser()
	return userPark ~= nil or heldRequest ~= nil
end

--- Offline tests: forgets the parked request, without calling its handlers.
function Gate.ResetForTests()
	pollArmed = false
	userPark = nil
	heldRequest = nil
	resuming = false
	purchaseHold = nil
	purchaseHoldToken = purchaseHoldToken + 1
	lastCallKind = nil
	lastCallAt = nil
	throttledSince = nil
	stuckTried = false
	stuckRetryActive = false
end

-- AUCTION_HOUSE_SHOW opens the session. Closing is handled by the buy service (it also ends the pending purchases).
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", function()
		ahOpen = true
	end)
end

-- The client's readiness and the end of a purchase (SetBusy) let the waiting request go.
if Agio.Events and Agio.Events.On then
	Agio.Events.On("AH_THROTTLE_READY", function()
		throttledSince = nil
		stuckTried = false
		Resume("throttle_ready")
	end)
end
