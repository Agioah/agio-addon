-- BuyCoordinator: the state machine of a purchase, keyed by the offer (never by a frame or a button).
-- Every mode runs the same purchase; only the way the player confirms it differs (Ask Mode: one modal; Quick: the row's
-- own Confirmar button). Nothing about the purchase itself depends on the mode.
--   Commodity (every mode): IDLE -> IN_FLIGHT (quote asked by the row click) -> the quote is ready and waits for the
--       confirmation. Ask Mode: the one Confirmar modal shows it (IN_FLIGHT while it is open). Quick: the row shows
--       PENDING_CONFIRM and its second click, the Confirmar button, sends the confirmation. Then IN_FLIGHT -> IDLE.
--   Non-commodity (BuySingle): Ask Mode asks in the modal first and its accept buys. Quick shows PENDING_CONFIRM on the row
--       too, and the row's Confirmar click buys: every Quick purchase is confirmed by the row, with or without a warning (the
--       red quote bar shows it; see WarnWithoutBar). Only a Sniper lot under Quick buys inside the click, unless the safe-buy ceiling applies.
--       A Quick confirmation is always the row's own click, never a timer.
-- A quote above the list price is delivered flagged and is confirmed by the player in both modes (never rejected in one and
-- asked in the other). A price that moves while a quote waits drops it in both modes: the row goes idle and a toast says so.
-- A purchase start or confirm is never refused for the client's throttle: the client queues it (see AuctionBuyService).
-- A confirm the client refuses because another purchase is in flight (busy) is never parked: the quote or the Ask modal stays
-- on screen and only the player's next click sends it. A saved mode change (Ask or Goblin) resets a waiting quote and closes
-- the Ask modal. There is no waiting state: a purchase the client drops ends as failed (refusal DROPPED) and its row goes idle.
-- The buttons only render GetButtonState(offerKey) (see OfferGrid); nothing about a purchase is stored on a widget.
-- The log events `ask.*` cover the confirmation of a quote in both modes; `ask.modal.*` only the modal.
-- Presenter: ConfirmPrompt, CloseConfirm, ShowRefusal, Notify, AfterPurchase (set by the window with SetPresenter).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local Enums = Agio.Enums
local State = Enums.BuyButtonState
local Refusal = Enums.PurchaseRefusal
local BuyMode = Enums.BuyMode
local Confirm = Enums.BuyConfirm
local BV = Agio.MODULES.BuyValidation

---@class TWBuyCoordinator
local Coordinator = {}
Agio.MODULES.BuyCoordinator = Coordinator

local LOG = "ah.buy.coordinator"

---@class TWBuyPresenter
---@field ConfirmPrompt fun(prompt: { severity: string, title: string, message: string, cancelText: string|nil }, onConfirm: fun(), onCancel: fun(reason: string)|nil): table|nil handle
---@field CloseConfirm fun(handle: table|nil)
---@field ShowRefusal fun(reason: TWPurchaseRefusal|nil, ...: any)
---@field Notify fun(severity: string, message: string)
---@field AfterPurchase fun()|nil

---@type TWBuyPresenter|nil
local presenter = nil
---@type table<string, TWBuyButtonState>
local states = {}
-- The purchase waiting for the player's confirmation (one at a time):
-- { kind ("commodity" | "item"), key, item, offer, qty, total, startedAt, prompt, warning, mode (the read mode that asked it:
-- ASK, GOBLIN or SNIPER), savedMode (the saved mode then), onDone }.
local quote = nil
-- The open purchase attempts of each offer (by offer key): the list of the callers' onEnd, one per accepted click (see
-- Coordinator.Click). Each runs once, with whether the purchase was confirmed.
local attemptEnds = {}
-- Ask Mode: the open confirmation modal ({ handle, quote, onDismiss }), for either a commodity quote or a non-commodity
-- purchase. It can outlive `quote` (and non-commodity asks have no `quote`), so CloseAskModal closes it on its own.
local askModal = nil

-- Seconds since `startedAt` on the client clock (0 when GetTime is not available, e.g. offline).
local function Elapsed(startedAt)
	local now = type(_G.GetTime) == "function" and _G.GetTime() or 0
	return now - (startedAt or now)
end

---@param p TWBuyPresenter|nil
function Coordinator.SetPresenter(p)
	presenter = p
end

--- State of the purchase of an offer (IDLE when nothing is happening for it).
---@param offerKey string
---@return TWBuyButtonState
function Coordinator.GetButtonState(offerKey)
	return states[offerKey] or State.IDLE
end

local function SetState(key, state)
	local prev = states[key] or State.IDLE
	states[key] = (state ~= State.IDLE) and state or nil
	if prev ~= state and Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_BUY_STATE", key, state)
	end
end

-- Queues the onEnd of an accepted attempt on its offer. A click that opens a purchase queues it; a confirm click queues its
-- own too, because the confirmation ends the purchase those clicks belong to.
local function AddAttemptEnd(key, onEnd)
	if not onEnd then
		return
	end
	local ends = attemptEnds[key] or {}
	ends[#ends + 1] = onEnd
	attemptEnds[key] = ends
end

-- Takes a queued onEnd back out of its offer (a confirm click the client refused ends by itself, see ConfirmQuote).
local function DetachAttemptEnd(key, onEnd)
	local ends = attemptEnds[key]
	if not (ends and onEnd) then
		return
	end
	for i = #ends, 1, -1 do
		if ends[i] == onEnd then
			table.remove(ends, i)
			return
		end
	end
end

-- Ends the open purchase attempts of an offer: every queued onEnd runs once, in order, with `purchased` (true only when the
-- server confirmed it). Idempotent: a second call finds nothing queued.
local function EndAttempt(key, purchased, reason)
	local ends = attemptEnds[key]
	if not ends then
		return
	end
	attemptEnds[key] = nil
	for i = 1, #ends do
		Agio.SafeCall(LOG, "attempt.onEnd", ends[i], purchased == true, reason)
	end
end

-- Ends one click that never queued its onEnd (a click that opened a prompt and was dismissed, or that could not start). The
-- reason of a refusal is passed on as EndAttempt passes it.
local function EndClick(onEnd, purchased, reason)
	if onEnd then
		Agio.SafeCall(LOG, "attempt.onEnd", onEnd, purchased == true, reason)
	end
end

local function ShowRefusal(reason, ...)
	if presenter and presenter.ShowRefusal then
		if reason == Refusal.BUSY and select("#", ...) == 0 then
			presenter.ShowRefusal(reason, Agio.AH.Gate.GetBusyKind())
		elseif reason == Refusal.NOT_ENOUGH_GOLD then
			-- What the purchase costs and what the player carries.
			local total, have = Agio.AH.Buy.GetGoldShortage()
			if total and have then
				presenter.ShowRefusal(reason, Agio.Money.Format(total), Agio.Money.Format(have))
			else
				presenter.ShowRefusal(reason)
			end
		else
			presenter.ShowRefusal(reason, ...)
		end
	end
end

--- The saved purchase mode: Goblin when Goblin Mode is on (Quick), otherwise Ask. Sniper lots do not follow it except
--- over the safe-buy ceiling (see Coordinator.Click).
---@return TWBuyMode
local function SavedMode()
	local get = Agio.Config and Agio.Config.Get
	if (get and get("ahGoblinMode")) == true then
		return BuyMode.GOBLIN
	end
	return BuyMode.ASK
end

--- Which strategy applies to an offer: the Sniper's lots buy directly, otherwise Quick or Ask by the saved mode.
---@param offer table|nil
---@return TWBuyMode
function Coordinator.ReadMode(offer)
	if type(offer) == "table" and offer.isSniper == true then
		return BuyMode.SNIPER
	end
	return SavedMode()
end

-- True when the purchase is confirmed by the modal (Ask Mode, and a Sniper lot under Ask Mode). Quick confirms on the row.
local function AsksInModal(mode, savedMode)
	return mode == BuyMode.ASK or (mode == BuyMode.SNIPER and savedMode == BuyMode.ASK)
end

--- Plans the purchase of a row's Comprar button. Every mode plans it the same way (see BuyValidation.PlanRowPurchase).
---@param unit string|nil "units" | "max" | "stacks"; nil reads the item's QtyUnit
---@param maxUnitPrice number|nil highest unit price the plan may use (defaults to the clicked row's unit price)
---@return table|nil plan
---@return TWBuyValidation reason
function Coordinator.PlanRow(item, offer, offers, qtyText, unit, maxUnitPrice)
	return BV.PlanRowPurchase(item, offer, offers, qtyText, unit, maxUnitPrice)
end

--- Drops the purchase waiting for confirmation (the window reset, the safety timeout, a new purchase). An open Ask Mode
--- confirmation is not closed here: its owner closes it (CloseAskModal with the reason), so the reason is kept in the log.
--- The commodity part is Buy.CancelPendingCommodity: a confirmed commodity is left to its answer and is never cancelled here.
function Coordinator.Reset()
	local q = quote
	if q then
		quote = nil
		SetState(q.key, State.IDLE)
		if q.kind == "item" then
			EndAttempt(q.key, false)
		end
	end
	Agio.AH.Buy.CancelPendingCommodity()
end

--- Stops the purchases the window holds for the player, before a refresh (R): a commodity purchase the client holds for its
--- confirmation is cancelled on the client, the Ask Mode confirmation closes as a cancel (nothing bought) and the row waiting
--- for its Confirmar click is reset. A purchase already sent (confirmed, waiting for its answer) is not touched: its answer
--- still settles it. No toast, nothing is bought.
---@param reason TWPurchaseRefusal
---@return { askModal: boolean, commodityCancelled: boolean, rowReset: boolean }
function Coordinator.StopAll(reason)
	-- Read before anything is cancelled: the client is asked first, then the window's own state follows.
	-- A commodity sent and unanswered (its start, or its confirm) is not waiting for the player: the gate keeps its busy flag
	-- (Gate.StopAll), so it is not cancelled here either.
	local commodityWaiting = Agio.AH.Buy.HasUnconfirmedCommodity() and not Agio.AH.Gate.IsBusy()
	local rowWaiting = quote ~= nil
	-- Buy.CancelPendingCommodity is the one place that cancels a commodity on the client (and clears its state). A purchase
	-- already sent is not touched: only a quote the client holds for the player is cancelled here.
	local commodityCancelled = commodityWaiting and Agio.AH.Buy.CancelPendingCommodity({ client = true }) == true
	local askModalClosed = Coordinator.CloseAskModal(reason)
	if commodityWaiting or rowWaiting then
		Coordinator.Reset()
	end
	return { askModal = askModalClosed == true, commodityCancelled = commodityCancelled == true, rowReset = rowWaiting }
end

local function IsDismissal(reason)
	return reason == Refusal.CANCELLED or reason == Refusal.AH_CLOSED or reason == Refusal.REPLACED
end

-- One line per purchase route: which route ran and with what data. Without it a routed purchase (commodity vs direct item
-- auction) could fail with no trace in the log.
local function LogRoute(item, offer)
	Agio.Log("info", LOG, "buy.route", "Purchase route chosen", {
		itemID = item and item.id,
		context = offer.isSniper == true and "sniper" or "click",
		isCommodity = offer.isCommodity == true,
		isFlipSweep = offer.isFlipSweep == true,
		auctionID = offer.auctionID,
		qty = offer.qty,
		price = offer.price,
		maxStack = item and item.maxStack,
	})
end

-- The safe-buy evaluation of a unit price: the same check for every buy (the Flip ceiling or the market ceiling). The
-- threshold is the saved Config.safeBuyMaxPctMarket. The ceiling is the server market value (typical) of the engine, even
-- when a newer lowest is cheaper; with no market value the engine itself falls back to the latest lowest.
local function SafeCheckUnit(item, radar, unit)
	local threshold = Agio.Config.Get("safeBuyMaxPctMarket")
	local key = item.key or item.id
	-- The market of the open house (the neutral one at the neutral Auction House, else the faction's).
	local ref = Agio.PriceEngine.GetReference(key, { market = true, house = Agio.AH.GetOpenHouseKey() })
	local needsConfirm, reason, info = Agio.MODULES.FlipRadar.CheckSafeBuy(radar, unit, ref, threshold)
	local market = tonumber(ref) or 0
	return {
		needsConfirm = needsConfirm, reason = reason, info = info, threshold = threshold,
		unitPrice = math.floor(unit), marketPrice = market > 0 and market or nil,
		pct = market > 0 and math.floor(unit / market * 100 + 0.5) or nil,
	}
end

-- The safe-buy evaluation of an offer's unit price, read at the click.
local function SafeCheck(item, offer, radar)
	return SafeCheckUnit(item, radar, tonumber(offer.unitPrice or offer.price) or 0)
end

-- The stacks a purchase carries when the player bought in stacks: the offer names them (stackCount, stackSize, set by the
-- Buy view on the purchase it sends). nil for a units purchase.
local function StacksOf(offer)
	if offer.stackCount and offer.stackSize then
		return { count = offer.stackCount, size = offer.stackSize }
	end
	return nil
end

-- The decision of a purchase: the same policy for both modes. `total` is the server's quoted total for a commodity.
---@return AHBuyPolicyDecision
local function DecidePurchase(item, offer, radar, qty, total, ask)
	local unit = total and math.floor(total / qty) or (tonumber(offer.unitPrice or offer.price) or 0)
	local safe = SafeCheckUnit(item, radar, unit)
	return Agio.MODULES.BuyPolicy.Decide({
		item = item, offer = offer, qty = qty, totalPrice = total, money = Agio.Money.PlayerCopper(), ask = ask,
		stacks = StacksOf(offer),
		safe = { needsConfirm = safe.needsConfirm, reason = safe.reason, info = safe.info },
	})
end

--- The price warning the quote bar shows for a purchase of `qty` units for `total` copper, by the same check and the same
--- limit as the purchase itself. nil when the price is under the limit or nothing is quoted.
---@param item table
---@param radar table|nil Flip Radar state
---@param qty number|nil
---@param total number|nil copper
---@return string|nil
function Coordinator.PriceWarning(item, radar, qty, total)
	local units, cost = tonumber(qty) or 0, tonumber(total) or 0
	if units <= 0 or cost <= 0 then
		return nil
	end
	return Agio.MODULES.BuyPolicy.PriceWarningText(SafeCheckUnit(item, radar, math.floor(cost / units)))
end

-- Quick: the warning of a purchase that has no quote bar on screen (a Sniper lot, a competitor's offer of the Sell tab) is
-- one short toast, the title of its prompt. The Buy tab shows it in its red quote bar, so it gets no toast.
local function WarnWithoutBar(offer, decision)
	if decision.warning and (offer.isSniper or offer.isSellTab) and presenter and presenter.Notify then
		presenter.Notify("warn", decision.prompt.title)
	end
end

-- One line per buy decision: the mode of the offer, the saved mode, the safe-buy result and the route it took.
local function LogSafeCheck(item, offer, mode, savedMode, safe, decision, qty)
	Agio.Log("info", LOG, "buy.safe.check", "Safe-buy check evaluated for the purchase", {
		mode = mode, savedMode = savedMode, decision = decision, needsConfirm = safe.needsConfirm == true,
		reason = safe.reason or "none", unitPrice = safe.unitPrice, marketPrice = safe.marketPrice, pct = safe.pct,
		threshold = safe.threshold, isSniper = offer.isSniper == true, isCommodity = offer.isCommodity == true,
		itemID = item and item.id, qty = qty,
	})
end

-- The non-commodity purchase (BuySingle): the caller queued the attempt's onEnd. Its result ends the attempt.
local function StartSingle(item, offer, onDone, qty)
	local key = BV.OfferKey(offer)
	LogRoute(item, offer)
	if not offer.auctionID then
		-- A non-commodity row without an auctionID can never be bought: say it and leave the evidence.
		Agio.Log("error", LOG, "buy.no_auction_id", "Non-commodity row clicked without an auctionID", {
			itemID = item and item.id,
			price = offer.price,
			qty = offer.qty,
			searchIndex = offer.searchIndex,
		})
		SetState(key, State.IDLE)
		if presenter and presenter.Notify then
			presenter.Notify("warn", BV.Text("toast_no_auction_id"))
		end
		EndAttempt(key, false)
		return
	end
	SetState(key, State.IN_FLIGHT)
	-- The row is bought only when the server confirms the purchase (AUCTION_HOUSE_PURCHASE_COMPLETED): onDone, and the
	-- refresh that follows it, never runs while the purchase is still unanswered.
	local ok, reason = Agio.AH.Buy.BuySingle(offer.auctionID, offer.price,
		item and (item.itemKey or item.key or item.id), item and item.name, qty or offer.qty or 1, offer, function(done, why)
			SetState(key, State.IDLE)
			if done then
				if onDone then onDone() end
			elseif not IsDismissal(why) then
				ShowRefusal(why)
			end
			EndAttempt(key, done == true, why)
		end)
	if not ok then
		SetState(key, State.IDLE)
		ShowRefusal(reason)
		EndAttempt(key, false, reason)
	end
end

-- Buys an item now, inside the click that confirmed it: the click's onEnd is queued on its offer first.
local function BuyNow(item, offer, onDone, qty, onEnd)
	AddAttemptEnd(BV.OfferKey(offer), onEnd)
	StartSingle(item, offer, onDone, qty)
end

-- Runs the Ask Mode confirmation of a live commodity quote. Its prompt was built once, when the quote was ready: every showing
-- carries the same quoted total. Assigned below, once CancelQuote exists.
local ShowAskPrompt

-- Drops a quote the player has not confirmed (nothing is bought): its row goes idle, its attempts end, and the Ask Mode
-- confirmation, when one is open for it, is closed by its owner. `reason` says why, for the log.
local function CancelQuote(q, reason)
	if askModal and askModal.quote == q then
		askModal = nil
	end
	if quote ~= q then
		return
	end
	Agio.Log("info", LOG, "ask.cancelled", "Purchase confirmation dropped: the quote is dropped, nothing bought", {
		itemID = q.offer.itemID or q.item.id, qty = q.qty, duration = Elapsed(q.startedAt), reason = reason or "cancelled",
		mode = q.mode,
	})
	-- Reset drops the quote in the buy service and clears it; the completion callback returns the row to IDLE.
	Coordinator.Reset()
	EndAttempt(q.key, false)
	SetState(q.key, State.IDLE)
end

-- The one confirm path of a waiting quote, for both surfaces: the Ask Mode modal ("modal") and the Quick row's Confirmar click
-- ("row"). The player's physical click sends the confirmation of the live quote, and nothing else sends it. A quote that is no
-- longer the live one sends nothing. A confirm the client refuses for now (busy) keeps the quote: the modal stays open, or the
-- row stays PENDING_CONFIRM and this click ends without a purchase; the next click sends it, never a timer. Any other refusal
-- drops the quote. Only the logs, the busy feedback and the end of the click differ by surface.
---@param q table the live quote
---@param feedback { surface: "modal"|"row", onEnd: fun(purchased: boolean)|nil }
local function ConfirmQuote(q, feedback)
	local surface = feedback and feedback.surface
	if surface ~= "modal" and surface ~= "row" then
		Agio.Log("error", LOG, "confirm.surface", "Confirm refused: unknown confirmation surface, nothing sent", { surface = surface })
		return
	end
	local onEnd = feedback.onEnd
	local modal = surface == "modal"
	if modal and askModal and askModal.quote == q then
		askModal = nil
	end
	if quote ~= q then
		Agio.Log("warn", LOG, "ask.stale", "The confirmation no longer matches a live quote: nothing bought", {
			itemID = q.item and q.item.id, qty = q.qty,
		})
		-- The list on screen is out of date (R blinks) before the player is told the quote is stale.
		Agio.AH.Buy.MarkListStale(Refusal.STALE_QUOTE)
		ShowRefusal(Refusal.STALE_QUOTE)
		-- End any attempts still waiting for this stale quote, or notify the quote's opener directly
		-- when Reset/CancelPendingCommodity already drained attemptEnds with CANCELLED.
		if attemptEnds[q.key] then
			EndAttempt(q.key, false, Refusal.STALE_QUOTE)
		elseif q.onEnd then
			EndClick(q.onEnd, false, Refusal.STALE_QUOTE)
		end
		-- The row's click ends here (nothing bought), so its attempt is never left open.
		EndClick(onEnd, false, Refusal.STALE_QUOTE)
		return
	end
	local itemID = q.offer.itemID or q.item.id
	if modal then
		Agio.Log("info", LOG, "ask.confirmed", "Ask Mode purchase confirmed, sending the confirmation", {
			itemID = itemID, qty = q.qty, total = q.total, duration = Elapsed(q.startedAt),
		})
	else
		Agio.Log("info", LOG, "quote.row.confirmed", "Quick confirmation from the row: the purchase is sent", {
			kind = q.kind, itemID = itemID, qty = q.qty, total = q.total, duration = Elapsed(q.startedAt),
		})
	end
	SetState(q.key, State.IN_FLIGHT)
	AddAttemptEnd(q.key, onEnd)
	-- A confirm the gate refuses for now (busy) keeps the quote, for an item as for a commodity: the modal stays open, or the
	-- row stays PENDING_CONFIRM, and the next click sends it.
	local function KeepQuoteWhileBusy(why)
		if modal then
			Agio.Log("info", LOG, "confirm.busy", "Confirm refused for now: the modal stays open, the next Confirmar sends it", {
				reason = why, itemID = itemID, qty = q.qty, total = q.total, duration = Elapsed(q.startedAt),
			})
			ShowAskPrompt(q, BV.Text("confirm_busy"))
			return
		end
		Agio.Log("info", LOG, "confirm.busy", "Confirm refused for now: the quote stays ready, the next click sends it", {
			reason = why, itemID = itemID, qty = q.qty, duration = Elapsed(q.startedAt),
		})
		DetachAttemptEnd(q.key, onEnd)
		SetState(q.key, State.PENDING_CONFIRM)
		if presenter and presenter.Notify then
			presenter.Notify("warn", BV.Text("confirm_busy"))
		end
		EndClick(onEnd, false)
	end
	if q.kind == "item" then
		if Agio.AH.Gate.IsBusy() then
			KeepQuoteWhileBusy(Refusal.BUSY)
			return
		end
		quote = nil
		StartSingle(q.item, q.offer, q.onDone, q.qty)
		return
	end
	local confirmed, why = Agio.AH.Buy.ConfirmCommodity(itemID, q.qty)
	if confirmed then
		-- The quote is spent: a price check on the search results must not touch the purchase now in flight.
		quote = nil
		return
	end
	if why == Refusal.BUSY then
		KeepQuoteWhileBusy(why)
		return
	end
	quote = nil
	SetState(q.key, State.IDLE)
	ShowRefusal(why)
	EndAttempt(q.key, false)
end
Coordinator.ConfirmQuote = ConfirmQuote

-- `notice` (optional) is one line put above the quote's question, for a confirm the client refused for now.
ShowAskPrompt = function(q, notice)
	local prompt = q.prompt
	if notice then
		prompt = { severity = prompt.severity, title = prompt.title, message = notice .. "\n" .. prompt.message }
	end
	-- SetPresenter runs when the Auction House window is built (AHFrame), before any quote can be asked for.
	---@cast presenter -nil
	local handle = presenter.ConfirmPrompt(prompt, function() ConfirmQuote(q, { surface = "modal" }) end, function(reason)
		CancelQuote(q, reason)
	end)
	askModal = handle and { handle = handle, quote = q } or nil
end

--- Closes the Ask Mode confirmation as a cancel: the modal goes, its quote is dropped and nothing is bought. `reason` names
--- why (ah_closed, tab_changed, price_changed, mode_changed, reset...). Does nothing when no such confirmation is on screen.
---@param reason string
---@return boolean closed
function Coordinator.CloseAskModal(reason)
	local open = askModal
	if not open then
		return false
	end
	askModal = nil
	Agio.Log("info", LOG, "ask.modal.closed", "Ask Mode confirmation closed as a cancel: nothing bought", {
		reason = reason, itemID = open.quote.item and open.quote.item.id, qty = open.quote.qty, total = open.quote.total,
	})
	if presenter and presenter.CloseConfirm then
		presenter.CloseConfirm(open.handle)
	end
	-- The closed modal's quote is dropped here too when the presenter did not answer the close (the modal's own cancel runs
	-- first and leaves nothing to drop, so this is a no-op then).
	CancelQuote(open.quote, reason)
	if open.onDismiss then
		open.onDismiss(reason)
	end
	return true
end

-- The quote's offer is no longer what the server quoted: the fresh cheapest offers of its item cost more for the confirmed
-- quantity than the quoted total, or cannot cover it. The quote is dropped (the row goes idle, an Ask Mode modal closes as a
-- cancel), the list is marked out of date (R blinks) and the player is told the price changed. Both modes.
local function CheckQuote(resultItemID)
	local q = quote
	if not q or q.kind ~= "commodity" then
		return
	end
	local itemID = q.offer.itemID or q.item.id
	-- Results of another item say nothing about this quote.
	if resultItemID and itemID and resultItemID ~= itemID then
		return
	end
	local itemKey = type(q.item.itemKey) == "table" and q.item.itemKey or { itemID = itemID }
	local offers = Agio.AH.Query.GetSearchOffers(itemKey, true)
	local plan = BV.PlanCheapestPurchase(offers, q.qty)
	local covered = plan ~= nil and not plan.partial
	local freshTotal = plan and covered and plan.cost or 0
	local expectedTotal = tonumber(q.total) or BV.TotalCost(q.offer, q.qty)
	if covered and freshTotal <= expectedTotal then
		return
	end
	local refusal = (not covered) and Refusal.QUANTITY_CHANGED or Refusal.PRICE_CHANGED
	Agio.Log("info", LOG, "ask.quote.invalidated", "Price or quantity moved while the confirmation was open: the quote no longer holds", {
		itemID = itemID, qty = q.qty, expectedTotal = expectedTotal, freshTotal = freshTotal, mode = q.mode, reason = refusal,
	})
	Agio.AH.Buy.MarkListStale(refusal)
	Coordinator.CloseAskModal(refusal)
	CancelQuote(q, refusal)
	if presenter and presenter.ShowRefusal then
		presenter.ShowRefusal(refusal)
	end
end

--- The client delivered search results (COMMODITY_SEARCH_RESULTS_UPDATED / ITEM_SEARCH_RESULTS_UPDATED). A waiting commodity
--- quote is checked against them on the next frame, after the Buy view has drawn the results (it clears the stale mark
--- when they arrive, so the check must run after it). Only reads the results: nothing is sent.
---@param resultItemID number|nil the item the results belong to (nil when the event does not say)
function Coordinator.OnSearchResults(resultItemID)
	if not quote or quote.kind ~= "commodity" then
		return
	end
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(0, function() CheckQuote(resultItemID) end)
	else
		CheckQuote(resultItemID)
	end
end

-- A commodity purchase: the quote is asked from the row's own click (a hardware event). Ask Mode shows the one Confirmar modal
-- once the server's quote is ready; Quick shows PENDING_CONFIRM on the row. Nothing is bought
-- without the confirmation click.
local function RequestCommodity(item, offer, radar, onDone, qty, onEnd, mode, ask)
	local key = BV.OfferKey(offer)
	if ask and not presenter then
		-- Fail-closed: without the confirmation component no quote is asked.
		Agio.Log("error", LOG, "confirm.unavailable", "No presenter: nothing bought", { mode = mode })
		EndClick(onEnd, false)
		return
	end
	LogRoute(item, offer)
	-- A quote the player has not confirmed is dropped first, and an Ask confirmation still open for it is closed with it:
	-- its attempt ends before this one opens.
	Coordinator.CloseAskModal("replaced")
	Coordinator.Reset()
	local startedAt = _G.GetTime and _G.GetTime() or 0
	local itemID = offer.itemID or item.id
	Agio.Log("info", LOG, "quote.start", "Commodity quote requested from the row click", {
		itemID = itemID, qty = qty, price = offer.price, mode = mode,
	})
	AddAttemptEnd(key, onEnd)
	SetState(key, State.IN_FLIGHT)
	local started, startReason = Agio.AH.Buy.StartCommodity(
		itemID,
		qty,
		offer.price,
		function(ok, _, totalPrice, reason)
			if not ok then
				SetState(key, State.IDLE)
				-- A quote above the ceiling or covering fewer units is a hard stop: the modal of an Ask confirmation that was
				-- already open closes as a cancel, so the new quote can never be confirmed. An offer that vanished
				-- keeps its own quote_gone close in the completion callback.
				if (reason == Refusal.PRICE_CHANGED or reason == Refusal.QUANTITY_CHANGED)
					and askModal and askModal.quote and askModal.quote.key == key then
					Coordinator.CloseAskModal(reason)
				end
				return
			end
			local decision = DecidePurchase(item, offer, radar, qty, totalPrice, ask)
			local q = {
				kind = "commodity", key = key, item = item, offer = offer, qty = qty, total = totalPrice, startedAt = startedAt,
				prompt = decision.prompt, warning = decision.warning, mode = mode, savedMode = SavedMode(), onDone = onDone,
				onEnd = onEnd,
			}
			quote = q
			Agio.Log("info", LOG, "quote.ready", "Commodity quote ready, waiting for the confirmation", {
				itemID = item and item.id, qty = qty, total = totalPrice,
				mode = mode, guard = decision.guard, duration = Elapsed(startedAt),
			})
			if ask then
				ShowAskPrompt(q)
				if quote == q then
					Agio.Log("info", LOG, "ask.modal.shown", "Ask Mode confirmation modal shown", {
						itemID = item and item.id, qty = qty, total = totalPrice, duration = Elapsed(startedAt),
					})
				end
				return
			end
			SetState(key, State.PENDING_CONFIRM)
			WarnWithoutBar(offer, decision)
			Agio.Log("info", LOG, "quote.row.shown", "Quick quote waiting for the row's Confirmar click", {
				itemID = item and item.id, qty = qty, total = totalPrice, warning = decision.warning == true,
			})
		end,
		function(ok, reason)
			if quote ~= nil and quote.key == key then
				quote = nil
			end
			if askModal and askModal.quote.key == key and not ok and reason == Refusal.OFFER_GONE then
				-- The offer vanished (COMMODITY_PRICE_UNAVAILABLE) while its confirmation waited: the modal closes at once.
				-- The service has already marked the list and shown the one toast.
				Coordinator.CloseAskModal("quote_gone")
			end
			SetState(key, State.IDLE)
			if presenter and presenter.AfterPurchase then presenter.AfterPurchase() end
			if ok and onDone then onDone() end
			if not ok and not IsDismissal(reason) then
				ShowRefusal(reason)
			end
			EndAttempt(key, ok == true, reason)
		end,
		offer.maxTotalCost,
		item and item.name or nil
	)
	if not started then
		SetState(key, State.IDLE)
		ShowRefusal(startReason)
		EndAttempt(key, false)
	end
end

--- The player clicked Comprar / Confirmar on an offer.
---@param item table the browse or bag item
---@param offer table
---@param radar table|nil Flip Radar state (safe-buy ceiling)
---@param onDone fun()|nil runs once the purchase is confirmed by the server
---@param requestedQty number|nil
---@param onEnd fun(purchased: boolean)|nil runs once when this purchase attempt ends for any reason (confirmed, refused,
---  failed, cancelled, dismissed, the Auction House closed, or the client dropped the purchase). A click that is ignored because
---  its button already buys starts no attempt and calls nothing. Every accepted click that passes one is ended exactly once, a
---  confirm click included (the confirmation ends the purchase it belongs to).
function Coordinator.Click(item, offer, radar, onDone, requestedQty, onEnd)
	local key = BV.OfferKey(offer)
	local state = Coordinator.GetButtonState(key)
	if state == State.IN_FLIGHT then
		return
	end
	-- The newest action replaces a parked search, unless a purchase is in flight (then that search waits and is sent when the
	-- purchase ends, see the gate).
	local keepQueries = Agio.AH.Gate.IsPurchaseHeld()
	if not keepQueries then
		Agio.AH.Gate.CancelUser(Refusal.REPLACED)
	end
	local qty = offer.isFlipSweep and (offer.qty or 1) or BV.ComputeBuyQty(offer, requestedQty, item)
	if BV.IsSingleAuctionRow(item, offer) then
		qty = 1
	end
	local mode = Coordinator.ReadMode(offer)
	local savedMode = SavedMode()
	local ask = AsksInModal(mode, savedMode)
	-- The row's waiting quote for the same quantity and the same mode: this click is its confirmation. Another quantity or
	-- mode replaces it below. A quote asked by another mode (a Sniper lot, for one) is never confirmed here.
	if state == State.PENDING_CONFIRM and quote and quote.key == key and quote.qty == qty and quote.mode == mode then
		ConfirmQuote(quote, { surface = "row", onEnd = onEnd })
		return
	end
	-- A purchase or request sent and still unanswered holds the gate: a new purchase is refused as busy, and nothing
	-- waiting is reset (a commodity sent and unanswered must keep its answer for itself).
	if Agio.AH.Gate.IsBusy() then
		local busyKind = Agio.AH.Gate.GetBusyKind()
		Agio.Log("warn", LOG, "buy.refused_busy", "Purchase not started: a purchase or request is still in flight", {
			itemID = item and item.id, qty = qty, busyKind = busyKind or "unknown",
		})
		ShowRefusal(Refusal.BUSY, busyKind)
		EndClick(onEnd, false)
		return
	end
	-- A new purchase replaces the waiting quote (its row goes idle and its attempts end), whatever it is.
	if quote then
		Coordinator.Reset()
	end

	local safe = SafeCheck(item, offer, radar)
	if offer.isCommodity then
		LogSafeCheck(item, offer, mode, savedMode, safe, "quote", qty)
		RequestCommodity(item, offer, radar, onDone, qty, onEnd, mode, ask)
		return
	end
	-- A Sniper lot under Quick is bought directly, unless the safe-buy ceiling applies (then it is confirmed like any Quick purchase).
	if mode == BuyMode.SNIPER and not ask and not safe.needsConfirm then
		LogSafeCheck(item, offer, mode, savedMode, safe, "direct", qty)
		BuyNow(item, offer, onDone, qty, onEnd)
		return
	end
	local decision = DecidePurchase(item, offer, radar, qty, nil, ask)
	if decision.confirm == Confirm.NONE then
		LogSafeCheck(item, offer, mode, savedMode, safe, "direct", qty)
		BuyNow(item, offer, onDone, qty, onEnd)
		return
	end
	LogSafeCheck(item, offer, mode, savedMode, safe, ask and "prompt" or "guard", qty)
	if ask then
		if not presenter then
			-- Fail-closed: without the confirmation component nothing is bought.
			Agio.Log("error", LOG, "confirm.unavailable", "No presenter: nothing bought", { mode = mode })
			EndClick(onEnd, false)
			return
		end
		local itemModal = {
			kind = "item", key = key, item = item, offer = offer, qty = qty,
			total = decision.totalPrice, mode = mode, savedMode = savedMode,
		}
		local function Decline(why)
			if askModal and askModal.quote == itemModal then
				askModal = nil
			end
			if itemModal.declined or itemModal.confirmed then
				return
			end
			itemModal.declined = true
			Agio.Log("info", LOG, "confirm.declined", "Purchase confirmation closed without confirming: nothing bought", {
				mode = mode, reason = why or "cancelled", itemID = item and item.id, qty = qty,
			})
			EndClick(onEnd, false)
		end
		-- `notice` is one line above the question, for a confirm refused for now (a purchase or request still in flight): the
		-- dialog stays and the next Confirmar sends it, as for a commodity quote.
		local function ShowItemPrompt(notice)
			local prompt = decision.prompt
			if notice then
				prompt = { severity = prompt.severity, title = prompt.title, message = notice .. "\n" .. prompt.message }
			end
			local handle = presenter.ConfirmPrompt(prompt, function()
				if askModal and askModal.quote == itemModal then
					askModal = nil
				end
				if itemModal.declined or itemModal.confirmed then
					return
				end
				if Agio.AH.Gate.IsBusy() then
					Agio.Log("info", LOG, "confirm.busy", "Confirm refused for now: the modal stays open, the next Confirmar sends it", {
						reason = Refusal.BUSY, itemID = item and item.id, qty = qty, total = decision.totalPrice,
					})
					ShowItemPrompt(BV.Text("confirm_busy"))
					return
				end
				itemModal.confirmed = true
				BuyNow(item, offer, onDone, qty, onEnd)
			end, Decline)
			if handle and not itemModal.confirmed and not itemModal.declined then
				askModal = { handle = handle, quote = itemModal, onDismiss = Decline }
			end
		end
		ShowItemPrompt(nil)
		return
	end
	-- Quick: the row's Confirmar click is the confirmation of every purchase, with or without a warning.
	Agio.Log("info", LOG, "guard.shown", "Quick confirmation shown on the row: the Confirmar click is the confirmation", {
		guard = decision.guard, warning = decision.warning == true, itemID = item and item.id, qty = qty, total = decision.totalPrice,
	})
	quote = {
		kind = "item", key = key, item = item, offer = offer, qty = qty, total = decision.totalPrice,
		startedAt = _G.GetTime and _G.GetTime() or 0, prompt = decision.prompt, warning = decision.warning,
		mode = mode, savedMode = savedMode, onDone = onDone,
	}
	AddAttemptEnd(key, onEnd)
	SetState(key, State.PENDING_CONFIRM)
	WarnWithoutBar(offer, decision)
end

-- A change of the saved mode (Ask or Goblin) resets a waiting quote or an open Ask confirmation that was asked under the other
-- mode: the modal closes as a cancel and the quote is dropped, so the next click starts again under the new mode. A re-emitted
-- unchanged value resets nothing.
local function OnSavedModeChanged(key)
	if key ~= "ahAskMode" and key ~= "ahGoblinMode" then
		return
	end
	local now = SavedMode()
	local stale = (quote ~= nil and quote.savedMode ~= now)
		or (askModal ~= nil and askModal.quote.savedMode ~= now)
	if not stale then
		return
	end
	Agio.Log("info", LOG, "mode.changed", "Purchase mode changed while a quote or confirmation was open: the flow is reset", {
		mode = now, quoteWaiting = quote ~= nil, askOpen = askModal ~= nil,
	})
	Coordinator.CloseAskModal("mode_changed")
	Coordinator.Reset()
end

-- The Auction House closing closes an open Ask modal and drops a waiting Quick quote (a commodity quote ends with its client
-- purchase, see Buy.OnAHClosed).
if Agio.Events and Agio.Events.On then
	Agio.Events.On("AH_CLOSED", function()
		Coordinator.CloseAskModal("ah_closed")
		if quote then
			Coordinator.Reset()
		end
	end)
	Agio.Events.On("CONFIG_CHANGED", OnSavedModeChanged)
end
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
		Coordinator.OnSearchResults(tonumber(itemID))
	end)
	Agio.Events.RegisterWoWEvent("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
		Coordinator.OnSearchResults(type(itemKey) == "table" and tonumber(itemKey.itemID) or nil)
	end)
end

--- Offline tests: forgets every state, the waiting quote, the open confirmation and the presenter.
--- Test seam: the safe-buy evaluation of one unit price (SafeCheckUnit).
Coordinator.SafeCheckUnitForTests = SafeCheckUnit

function Coordinator.ResetForTests()
	states = {}
	attemptEnds = {}
	quote = nil
	askModal = nil
	presenter = nil
end

return Coordinator
