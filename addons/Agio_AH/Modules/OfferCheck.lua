-- OfferCheck: the check of a selected item whose search of the Buy tab gets no answer. The client sends no answer for an item
-- that has no auctions, and its price query may still name an item whose last auction is gone (#234). So every search ends:
-- NOTICE_SEC after it was really sent (a parked search counts from its send) the view says there is no quote yet
-- (deps.onWaiting), and WAIT_SEC after it one price query of that single item goes out (deps.send, Query.SearchItemKeys
-- through the gate). Its browse answer decides:
--   * it names the item: the item is searched once more (deps.onFound). That search is the last one: it sends no price query,
--     and when it gets no answer within TIMEOUT_SEC either, the wait ends (deps.onSilent).
--   * it is empty and complete, while the check is the request in flight and this answer is the check's own (attributed to its
--     query through deps.browse): the item has no offers (deps.onNobody). A player's empty search is not the check's answer.
--   * no answer within TIMEOUT_SEC: nothing is known, nothing is recorded (deps.onSilent).
-- A refused send (throttle, a purchase in flight) is tried again every RETRY_SEC until the timeout. A search answer of the item,
-- a new selection (Begin), the view hidden or the Auction House closing (Cancel) ends the check. Every search of the player is
-- checked, also a second one of the same item. The check's answer is taken by Answer, which the view calls before the browse
-- answer goes anywhere else (Categories, the price refresh). No frame and no client API here: the view supplies them through the dependencies of OfferCheck.New.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local OfferCheck = {}
Agio.MODULES.OfferCheck = OfferCheck

--- Seconds between a search being sent and the note that there is no quote yet (a normal answer takes about 0.3 s).
OfferCheck.NOTICE_SEC = 0.5
--- Seconds between a search being sent and its check (the answer of a search that never comes).
OfferCheck.WAIT_SEC = 1
--- Seconds the check may wait for its answer, counted from the start of the check (refused tries included). The last search of
--- an item the check found may wait as long, counted from its send.
OfferCheck.TIMEOUT_SEC = 4
--- Seconds between two tries of a check the gate refused (throttled or busy).
OfferCheck.RETRY_SEC = 0.25

--- The outcomes of a check (deps.onNobody, deps.onFound, deps.onSilent).
OfferCheck.NOBODY = "nobody"
OfferCheck.FOUND = "found"
OfferCheck.SILENT = "silent"

local LOG = "ah.offer_check"

--- The check of one view.
--- `deps` (all required unless marked):
---   now() -> number                   the clock (GetTime)
---   after(sec, fn)                    a timer (C_Timer.After); it may drop fn when the client has no timers
---   keyOf(itemKey) -> string          the key an item is compared by (Api.KeyString)
---   send(itemKey) -> ok, refusal      one price query of the item through the gate (Query.SearchItemKeys)
---   browse() -> ledger|nil            the ledger of the browse queries (Query.BrowseLedger), read right after the query is sent
---                                     and when an answer arrives: an empty answer is the check's only when attributed to it
---   close(number)                     optional: that browse query has its answer or was given up (Query.CloseBrowse, the default)
---   active() -> boolean               the check may go on: the view is shown and the Auction House is open
---   onWaiting(itemKey)                optional: the search has no answer after NOTICE_SEC; its check or its answer follows
---   onNobody(itemKey)                 the check answered without the item: the item has no offers
---   onFound(itemKey)                  the check answered with the item: the item is searched once more
---   onSilent(itemKey)                 the check got no answer in time
---@class AHOfferCheck
---@field Begin fun()
---@field Sent fun(itemKey: table)
---@field SearchAnswered fun(itemKey: table)
---@field Answer fun(items: table[], complete: boolean|nil): boolean
---@field Cancel fun(reason: string)
---@field IsChecking fun(): boolean

---@param deps table
---@return AHOfferCheck check
function OfferCheck.New(deps)
	local check = {}
	-- The selection the checks belong to: a new selection (Begin) makes every timer of an earlier one do nothing.
	local selection = 0
	-- The key of the item the check found: its next search is the last one (it is not checked again, so the wait always ends).
	local lastSearchKey = nil
	-- The search waiting for its check: { key, itemKey, selection }. Nil when no search waits.
	local watch = nil
	-- The check in flight: { key, itemKey, startedAt, deadline, sent }. Nil when none is running.
	local inFlight = nil

	local function Since(t0)
		return math.floor(math.max(0, deps.now() - t0) * 10 + 0.5) / 10
	end

	-- The check in flight ends: its query is closed in the ledger, whether it has its answer or gives up.
	local function EndFlight()
		local mark = inFlight and inFlight.mark
		inFlight = nil
		if mark then
			local close = deps.close or (Agio.AH and Agio.AH.Query and Agio.AH.Query.CloseBrowse)
			if close then
				close(mark.sent)
			end
		end
	end

	local function ClearAll()
		watch = nil
		EndFlight()
	end

	-- Ends the check with its outcome. The state is cleared before the callback runs.
	local function Finish(outcome, reason)
		local c = inFlight
		if not c then
			return
		end
		EndFlight()
		Agio.Log("info", LOG, "check.result", "Offer check answered", {
			outcome = outcome, reason = reason, waitedSec = Since(c.startedAt),
		})
		if outcome == OfferCheck.NOBODY then
			Agio.SafeCall(LOG, "check.nobody", deps.onNobody, c.itemKey)
		elseif outcome == OfferCheck.FOUND then
			lastSearchKey = c.key
			Agio.SafeCall(LOG, "check.found", deps.onFound, c.itemKey)
		else
			Agio.SafeCall(LOG, "check.silent", deps.onSilent, c.itemKey)
		end
	end

	-- True when the browse answer that arrives now is the answer of the check's query (see Query.BrowseLedger): no browse query
	-- was sent after it, the ones before it had been answered, and this is the first answer since it went out.
	local function Owned(c)
		local mark = c.mark
		local ledger = deps.browse and deps.browse() or nil
		return mark ~= nil and ledger ~= nil and mark.clean == true and ledger.sent == mark.sent
			and ledger.answered == mark.answered + 1
	end

	local Attempt

	-- A try of the check's query: sent, refused and tried again (throttle, busy), or failed for good.
	Attempt = function(c)
		if inFlight ~= c or c.sent then
			return
		end
		if not deps.active() then
			Agio.Log("info", LOG, "check.dropped", "Offer check stopped: the view is not active", { reason = "inactive" })
			EndFlight()
			return
		end
		local ok, refusal = deps.send(c.itemKey)
		if ok ~= false then
			c.sent = true
			c.mark = deps.browse and deps.browse() or nil
			Agio.Log("info", LOG, "check.sent", "Offer check query sent", { key = c.key })
			return
		end
		if refusal == Agio.Enums.PurchaseRefusal.AH_CLOSED then
			Agio.Log("info", LOG, "check.dropped", "Offer check stopped: the Auction House closed", { reason = refusal })
			EndFlight()
			return
		end
		if refusal == Agio.Enums.PurchaseRefusal.BUSY or refusal == Agio.Enums.PurchaseRefusal.THROTTLED then
			if deps.now() < c.deadline then
				local mine = c
				deps.after(OfferCheck.RETRY_SEC, function()
					if inFlight == mine then
						Attempt(mine)
					end
				end)
				return
			end
		end
		-- A refusal that is not a wait, or a wait that ran out of time: the check gets no answer.
		Agio.Log("warn", LOG, "check.refused", "Offer check query not sent", { key = c.key, reason = refusal or "call_failed" })
		Finish(OfferCheck.SILENT, refusal or "call_failed")
	end

	--- A new selection: every check and watch of the earlier one is dropped.
	function check.Begin()
		selection = selection + 1
		lastSearchKey = nil
		ClearAll()
	end

	--- A search of the item was really sent (a parked search at its send). It is checked after WAIT_SEC when it stays silent;
	--- the last search of an item the check found ends as silent after TIMEOUT_SEC instead.
	---@param itemKey table
	function check.Sent(itemKey)
		if type(itemKey) ~= "table" then
			return
		end
		local mine = { key = deps.keyOf(itemKey), itemKey = itemKey, selection = selection }
		local last = lastSearchKey == mine.key
		lastSearchKey = nil
		watch = mine
		if deps.onWaiting then
			deps.after(OfferCheck.NOTICE_SEC, function()
				if watch == mine and deps.active() then
					Agio.SafeCall(LOG, "check.waiting", deps.onWaiting, itemKey)
				end
			end)
		end
		if last then
			deps.after(OfferCheck.TIMEOUT_SEC, function()
				if watch ~= mine then
					return
				end
				watch = nil
				if not deps.active() then
					return
				end
				Agio.Log("warn", LOG, "check.last_silent", "The search of an item the house names got no answer: the wait ends", {
					key = mine.key, waitedSec = OfferCheck.TIMEOUT_SEC,
				})
				Agio.SafeCall(LOG, "check.silent", deps.onSilent, itemKey)
			end)
			return
		end
		deps.after(OfferCheck.WAIT_SEC, function()
			if watch ~= mine or selection ~= mine.selection then
				return
			end
			watch = nil
			-- A check of an earlier search of this selection still runs: its outcome answers this search too.
			if not deps.active() or inFlight then
				return
			end
			local c = { key = mine.key, itemKey = itemKey, startedAt = deps.now(), sent = false,
				deadline = deps.now() + OfferCheck.TIMEOUT_SEC }
			inFlight = c
			deps.after(OfferCheck.TIMEOUT_SEC, function()
				if inFlight == c then
					Agio.Log("warn", LOG, "check.timeout", "Offer check got no answer in time", {
						key = c.key, waitedSec = OfferCheck.TIMEOUT_SEC, sent = c.sent,
					})
					Finish(OfferCheck.SILENT, "timeout")
				end
			end)
			Attempt(c)
		end)
	end

	--- A search answer of the item arrived: the search is answered, so its watch and any check of it end.
	---@param itemKey table
	function check.SearchAnswered(itemKey)
		if type(itemKey) ~= "table" then
			return
		end
		local key = deps.keyOf(itemKey)
		if watch and watch.key == key then
			watch = nil
		end
		if inFlight and inFlight.key == key then
			EndFlight()
			Agio.Log("info", LOG, "check.superseded", "Offer check ended: the search answered", { key = key })
		end
	end

	--- A browse answer, offered first by the view. It is the check's answer only while the check is in flight and sent: the answer
	--- names the item (found), or it is empty, complete and attributed to the check's query (nobody sells it). Any other answer is
	--- not taken (false), so an empty answer of a player's search reaches the Buy tab as before.
	---@param items table[] the browse items (key)
	---@param complete boolean|nil the client says the answer holds every result
	---@return boolean taken
	function check.Answer(items, complete)
		local c = inFlight
		if not c or not c.sent or type(items) ~= "table" then
			return false
		end
		for i = 1, #items do
			if items[i].key == c.key then
				Finish(OfferCheck.FOUND, "named")
				return true
			end
		end
		if #items == 0 and complete == true and Owned(c) then
			Finish(OfferCheck.NOBODY, "empty_complete")
			return true
		end
		return false
	end

	--- Ends the check and the watch: the selection changed, the view was hidden, the Auction House closed. Nothing is recorded.
	---@param reason string
	function check.Cancel(reason)
		if watch or inFlight then
			Agio.Log("info", LOG, "check.cancelled", "Offer check cancelled", { reason = reason, watching = watch ~= nil })
		end
		watch = nil
		ClearAll()
	end

	---@return boolean true while a check is in flight
	function check.IsChecking()
		return inFlight ~= nil
	end

	return check
end

return OfferCheck
