-- Agio.AH.Buy: the two purchase paths of the Auction House and their outcomes.
--   Non-commodity (BuySingle): verify the live row, PlaceBid with the exact buyout, wait for
--     AUCTION_HOUSE_PURCHASE_COMPLETED.
--   Commodity (StartCommodity -> COMMODITY_PRICE_UPDATED -> ConfirmCommodity): the quote is held by the server until
--     the player confirms, which is a hardware event of its own.
-- Each purchase ends in exactly one outcome and every outcome is logged:
--   buy.item.completed / buy.commodity.completed  success
--   buy.failed                                    a game error or a refused call, with its stage
--   buy.refused                                   the player does not carry the total: nothing was sent (no busy flag)
--   buy.unconfirmed                               the safety timeout of a bid or of a quote, with its kind and stage
--   buy.timeout                                   the safety timeout of a confirm: no result came, the gate is released
--   buy.cancelled                                 the flow was dropped (the AH closed, a reset, an index desync, the client's DROPPED)
--   confirm.no_quote                              a confirm with no ready quote for its item and quantity: refused before the gate,
--                                                 the busy flag or the client call, and the pending quote is kept (warn)
-- The client's throttle queues a purchase request and drops it only when its queue is full (throttle.queued, info;
-- throttle.dropped, warn: the purchase in flight ends as failed with refusal DROPPED).
-- The outcome handlers are named so the offline tests drive them without the client. Client calls go through
-- Agio.AH.Api, every request passes Agio.AH.Gate.CanSend.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Api = Agio.AH.Api
local Gate = Agio.AH.Gate
local Refusal = Agio.Enums.PurchaseRefusal
local Strings = Agio.Strings

---@class TWAHBuy
local Buy = {}
Agio.AH.Buy = Buy

local LOG = "ah.buy"

--- A commodity purchase waiting for its quote, then its confirm (Buy.StartCommodity): the quote and its stage.
---@class AHCommodityBuy
---@field itemID number
---@field itemKey table|string|nil
---@field name string|nil
---@field qty number
---@field unitPrice number|nil
---@field totalPrice number|nil
---@field maxTotalCost number|nil
---@field ready boolean|nil
---@field readyAt number|nil
---@field stage string|nil
---@field sentAt number|nil
---@field onReady function|nil
---@field onComplete function|nil

local pendingCommodityBuy = nil ---@type AHCommodityBuy|nil -- { itemID, itemKey, name, qty, unitPrice, totalPrice, maxTotalCost, ready, readyAt, stage, sentAt, onReady, onComplete }
-- The bought auction waiting for AUCTION_HOUSE_PURCHASE_COMPLETED: { auctionID, accountKey, name, qty, amount,
-- itemID, sentAt, onComplete }. Only one purchase is in flight at a time (the busy flag).
local pendingItemBuy = nil
-- A purchase sent whose safety timeout ran out before its answer: the server may still answer it, and the gold may be spent.
-- It is kept for LATE_PURCHASE_SEC so that a late answer is recorded once. Its UI callback already ran (UNCONFIRMED) and is never
-- called again. The server answers the commodity confirms in order, so a commodity result answers the oldest late one first.
local LATE_PURCHASE_SEC = 60
local lateItemBuys = {} -- list of { auctionID, accountKey, name, qty, amount, itemID, timedOutAt, expiresAt }
local lateCommodityBuys = {} -- list, oldest first, of { itemID, itemKey, name, qty, totalCopper, timedOutAt, expiresAt }
local recentAuctionWinAt = 0
-- Client time of the last INDEX_DESYNC notice (its 5-second burst window: one toast per burst).
local lastIndexNoticeAt = 0
local buyoutValidator = nil
-- True while the auction list on screen is known to be out of date: a purchase met a changed or gone offer, or no answer
-- came. The Buy tab's R button blinks until the results of the selected item arrive (ClearListStale) or the window closes.
local listStale = false

local function NowSeconds()
	return Api.Now() or 0
end

---@param sentAt number|nil
---@return number|nil seconds since the request was sent
local function SinceSent(sentAt)
	local now = NowSeconds()
	if now and sentAt then
		return now - sentAt
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Client messages that explain a stale list
-- ---------------------------------------------------------------------------

-- The client's "you won an auction" system message, built once from its own global (nil when the global is missing:
-- then nothing matches).
local WON_PATTERN = Strings.ClientPattern("ERR_AUCTION_WON_S")
-- The client's "this item is no longer available" alert (nil when the global is missing: then nothing matches).
local DESYNC_PATTERN = Strings.ClientPattern("AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE")

--- True for the client's "You won an auction for %s" system message, in the client's language.
---@param msg any
---@return boolean
function Buy.IsAuctionWonMessage(msg)
	if not WON_PATTERN or Api.IsSecret(msg) or type(msg) ~= "string" then
		return false
	end
	return msg:find(WON_PATTERN) ~= nil
end

--- True for the client's alert that the auction is no longer on offer (AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE): the
--- search result list shifted after a won auction, so the stored index no longer points at the same auction.
---@param msg any
---@return boolean
function Buy.IsIndexDesyncMessage(msg)
	if not DESYNC_PATTERN or Api.IsSecret(msg) or type(msg) ~= "string" then
		return false
	end
	return msg:find(DESYNC_PATTERN) ~= nil
end

--- True while the auction list on screen is out of date (the R button blinks).
---@return boolean
function Buy.IsListStale()
	return listStale
end

-- The tab whose list was marked out of date ("buy", "sell"...), told by the window; nil when unknown.
local staleTab = nil

--- Marks the auction list on screen as out of date and tells the window (AH_LIST_STALE, once per stale period).
---@param reason TWPurchaseRefusal|string the refusal, or "unknown" when there is none
function Buy.MarkListStale(reason)
	if listStale then
		return
	end
	listStale = true
	-- A new mark belongs to no tab until the window tells which one is on screen (AH_LIST_STALE below).
	staleTab = nil
	Agio.Log("warn", LOG, "list.stale", "Auction list marked out of date", { reason = reason })
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_LIST_STALE", reason)
	end
end

--- The window tells which tab's list the current mark belongs to.
---@param tab string|nil
function Buy.SetStaleTab(tab)
	staleTab = tab
end

--- Clears the out-of-date mark (AH_LIST_FRESH): the results of the selected item arrived, or the window closed. With a
--- tab, the mark is cleared only when it belongs to that tab (the results of another tab's list say nothing about it).
---@param reason string
---@param tab string|nil
function Buy.ClearListStale(reason, tab)
	if not listStale then
		return
	end
	if tab and staleTab and tab ~= staleTab then
		return
	end
	staleTab = nil
	listStale = false
	Agio.Log("info", LOG, "list.fresh", "Auction list is current again", { reason = reason })
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_LIST_FRESH", reason)
	end
end

--- The results changed under a purchase: the list on screen is out of date. PRICE_CHANGED, OFFER_GONE, FAILED and
--- INDEX_DESYNC mark it; the refused purchase is shown as a toast by its caller, and nothing is sent again by itself. An
--- INDEX_DESYNC with no purchase pending is also told to the player in a toast, once per burst (5 seconds).
---@param reason TWPurchaseRefusal|nil
function Buy.NotifyReloadHint(reason)
	local key = reason or "unknown"
	Agio.Log("warn", LOG, "list.desync", "Auction results changed under the addon", { reason = key })
	Buy.MarkListStale(key)
	if reason ~= Refusal.INDEX_DESYNC then
		return
	end
	local now = NowSeconds()
	if now > 0 and lastIndexNoticeAt > 0 and (now - lastIndexNoticeAt) < 5 then
		return
	end
	lastIndexNoticeAt = now
	if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
		Agio.Kit.ShowRefusal(Refusal.INDEX_DESYNC)
	end
end

---@param value number
function Buy.SetRecentAuctionWinForTests(value)
	recentAuctionWinAt = tonumber(value) or 0
	lastIndexNoticeAt = 0
end

-- ---------------------------------------------------------------------------
-- Pending flows: cancel
-- ---------------------------------------------------------------------------

-- Ends the pending commodity purchase with a reason: logs buy.cancelled (warn) and calls its callbacks once with
-- ok = false and that reason (the Buy view resets its button from them). Returns true when one was pending.
---@param reason TWPurchaseRefusal
---@return boolean
local function CancelCommodityFlow(reason)
	local p = pendingCommodityBuy
	if not p then
		return false
	end
	pendingCommodityBuy = nil
	Gate.EndPurchaseHold(reason or Refusal.CANCELLED)
	Gate.SetBusy(false)
	Agio.Log("warn", LOG, "buy.cancelled", "Commodity purchase cancelled before its result", {
		stage = p.stage or "unknown", itemID = p.itemID, qty = p.qty, reason = reason,
	})
	if not p.ready and p.onReady then
		Agio.SafeCall(LOG, "commodity.cancelReady", p.onReady, false, nil, nil, reason)
	end
	if p.onComplete then
		Agio.SafeCall(LOG, "commodity.cancelDone", p.onComplete, false, reason)
	end
	return true
end

--- The item id of an item key (a key table, a "i:<id>" string, a link or a number), nil when it has none.
---@param raw any
---@return number|nil
local function ItemIdOf(raw)
	return (Agio.ItemKey and Agio.ItemKey.ToID(raw)) or nil
end

--- A purchase was confirmed by the client: the list views that show this item reload it once (see
--- Buy.NewPurchaseReloader). Emitted after the outcome, only on success; a failure never emits it.
---@param itemID number|nil
local function EmitPurchaseSucceeded(itemID)
	if not itemID or not (Agio.Events and Agio.Events.Emit) then
		return
	end
	Agio.Events.Emit("AH_PURCHASE_SUCCEEDED", { itemKey = "i:" .. tostring(itemID), itemID = itemID })
end

---@param p table pending item purchase
---@param ok boolean
---@param reason TWPurchaseRefusal|nil
local function FinishSingle(p, ok, reason)
	if p.onComplete then
		Agio.SafeCall(LOG, "buy.item.onComplete", p.onComplete, ok, reason)
	end
end

local function PushLateItem(p)
	local now = NowSeconds()
	lateItemBuys[#lateItemBuys + 1] = {
		auctionID = p.auctionID, accountKey = p.accountKey, name = p.name, qty = p.qty, amount = p.amount, itemID = p.itemID,
		timedOutAt = now, expiresAt = now + LATE_PURCHASE_SEC,
	}
end

local function PushLateCommodity(p)
	local now = NowSeconds()
	lateCommodityBuys[#lateCommodityBuys + 1] = {
		itemID = p.itemID, itemKey = p.itemKey or ("i:" .. tostring(p.itemID)), name = p.name, qty = p.qty,
		totalCopper = p.totalPrice or ((tonumber(p.unitPrice) or 0) * (tonumber(p.qty) or 1)),
		timedOutAt = now, expiresAt = now + LATE_PURCHASE_SEC,
	}
end

-- Drops the late purchase records whose time ran out (logged): a late answer after that is not recorded.
local function PruneLate()
	local now = NowSeconds()
	for i = #lateItemBuys, 1, -1 do
		local l = lateItemBuys[i]
		if now > l.expiresAt then
			Agio.Log("warn", LOG, "buy.late_expired", "Auction purchase still unanswered: its late answer is not recorded", {
				auctionID = l.auctionID, itemID = l.itemID, amount = l.amount,
			})
			table.remove(lateItemBuys, i)
		end
	end
	for i = #lateCommodityBuys, 1, -1 do
		local l = lateCommodityBuys[i]
		if now > l.expiresAt then
			Agio.Log("warn", LOG, "buy.late_expired", "Commodity confirm still unanswered: its late answer is not recorded", {
				itemID = l.itemID, qty = l.qty, totalCopper = l.totalCopper,
			})
			table.remove(lateCommodityBuys, i)
		end
	end
end

-- Records a late answer: the purchase the server confirmed after its safety timeout. Emits AH_BUY_COMPLETED (and the list reload)
-- only; the UI callback already ran with UNCONFIRMED and is not called again.
---@param late table one late record
local function RecordLate(late)
	Agio.Log("info", LOG, "buy.late_completion", "Purchase confirmed after its safety timeout: recorded, its callback is not called again", {
		itemID = late.itemID, qty = late.qty, totalCopper = late.totalCopper or late.amount,
		sinceTimeoutSec = SinceSent(late.timedOutAt),
	})
	Agio.Events.Emit(Agio.Contracts.EVENTS.AH_BUY_COMPLETED, {
		itemKey = late.accountKey or late.itemKey, name = late.name, qty = late.qty, totalCopper = late.totalCopper or late.amount,
	})
	EmitPurchaseSucceeded(late.itemID)
end

--- Drops the pending auction purchase, logged, and tells its caller it was cancelled.
---@param reason TWPurchaseRefusal|nil
---@return boolean hadPending
function Buy.CancelPendingSingle(reason)
	local p = pendingItemBuy
	if not p then
		return false
	end
	pendingItemBuy = nil
	Gate.EndPurchaseHold(reason or Refusal.CANCELLED)
	Gate.SetBusy(false)
	Agio.Log("warn", LOG, "buy.cancelled", "Auction purchase cancelled before its result", {
		auctionID = p.auctionID, stage = "bid", reason = reason or "unknown", duration = SinceSent(p.sentAt),
	})
	FinishSingle(p, false, reason or Refusal.CANCELLED)
	return true
end

--- True while a commodity purchase waits for the player on the client: started, quoted or priced, and not confirmed yet.
--- A confirmed purchase (stage "confirm") is already sent and answered by the server, so it is not one of those.
---@return boolean
function Buy.HasUnconfirmedCommodity()
	return pendingCommodityBuy ~= nil and pendingCommodityBuy.stage == "start"
end

--- Drops the commodity purchase flow the UI is showing (price, confirm or reset). A flow that was still waiting is logged.
--- The only place that cancels a commodity on the client: with `opts.client` (the R refresh, Coordinator.StopAll) and while the
--- purchase is still unconfirmed, it also asks the client to drop the quote it holds (Api.CancelCommoditiesPurchase, once).
---@param opts { client: boolean|nil }|nil
---@return boolean cancelledOnClient true when the client accepted the cancel
function Buy.CancelPendingCommodity(opts)
	local cancelledOnClient = false
	-- A confirmed commodity (stage "confirm") is never cancelled here: it is sent and answered by the server, and its busy flag
	-- and its result belong to it. Only a quote or a start still unconfirmed is dropped.
	if pendingCommodityBuy and not Buy.HasUnconfirmedCommodity() then
		return false
	end
	if opts and opts.client == true and Buy.HasUnconfirmedCommodity() then
		cancelledOnClient = Api.CancelCommoditiesPurchase() == true
		Agio.Log(cancelledOnClient and "info" or "warn", LOG, "commodity.client_cancel",
			"Commodity quote cancelled on the client", { accepted = cancelledOnClient })
	end
	-- reason CANCELLED: the callbacks run once with ok = false (the caller shows no toast for a cancel).
	if not CancelCommodityFlow(Refusal.CANCELLED) and Gate.GetBusyKind() == "commodity" then
		Gate.SetBusy(false)
	end
	return cancelledOnClient
end

--- Drops the pending commodity buy and any queued item-info refresh so a stale index cannot trigger the same price
--- alert again. Returns true when something was actually pending.
---@param reason TWPurchaseRefusal|nil
---@return boolean
function Buy.ClearPendingBuyQueue(reason)
	local why = reason or Refusal.INDEX_DESYNC
	local had = CancelCommodityFlow(why)
	if Buy.CancelPendingSingle(why) then
		had = true
	end
	Agio.AH.Query.ClearPendingItemInfo()
	Gate.SetBusy(false)
	if had then
		Agio.Log("warn", LOG, "pending.cleared", "Pending buy queue cleared", { reason = reason or "unknown" })
	end
	return had
end

-- ---------------------------------------------------------------------------
-- Gold check: a purchase the player cannot pay is never sent
-- ---------------------------------------------------------------------------

local goldShortage = nil

--- The amounts of the last purchase refused with NOT_ENOUGH_GOLD, for its message.
---@return number|nil total copper the purchase would take
---@return number|nil have copper the player carries
function Buy.GetGoldShortage()
	if not goldShortage then
		return nil, nil
	end
	return goldShortage.total, goldShortage.have
end

--- Refuses a purchase whose total the player does not carry, before anything is sent: logs buy.refused (warn) and
--- returns the refusal, so no busy flag is raised. Returns nil when the player can pay it (or the balance cannot be read).
---@param stage string "start" | "confirm" | "bid"
---@param total number copper the purchase would take
---@param info table { itemID, qty, auctionID } what the log names
---@return TWPurchaseRefusal|nil
local function RefuseUnaffordable(stage, total, info)
	local enough, have = Agio.Money.CanAfford(total)
	-- A total above the copper limit cannot be carried by any character, whatever the client reports.
	if enough and (type(total) ~= "number" or total <= Agio.Money.MAX_COPPER) then
		return nil
	end
	goldShortage = { total = total, have = have }
	Agio.Log("warn", LOG, "buy.refused", "Purchase not sent: the player does not carry its total", {
		stage = stage, reason = Refusal.NOT_ENOUGH_GOLD, total = total, have = have,
		itemID = info.itemID, qty = info.qty, auctionID = info.auctionID,
	})
	return Refusal.NOT_ENOUGH_GOLD
end

-- ---------------------------------------------------------------------------
-- Non-commodity purchase
-- ---------------------------------------------------------------------------

--- Registers the strict buyout check that runs before PlaceBid (it lives in the domain layer, which registers itself
--- here so this adapter never depends on it).
---@param fn fun(expected: table, live: table|nil): boolean, string|nil, number|nil
function Buy.SetBuyoutValidator(fn)
	buyoutValidator = fn
end

--- Non-commodity one-click buy (hardware event). Buyout only: the live whole-stack buyout is verified before PlaceBid
--- and sent as the exact amount. A missing buyout, a rotated index or a changed auction/item/quantity aborts with a
--- WARN log and never turns into a bid.
---@param auctionID number
---@param buyout number
---@param itemKey string|number|nil
---@param name string|nil
---@param qty number|nil
---@param offer table|nil
---@param onComplete fun(ok: boolean, reason: TWPurchaseRefusal|nil)|nil called once: on AUCTION_HOUSE_PURCHASE_COMPLETED,
---  or on a game error, a safety timeout or a cancel. Not called when BuySingle returns false.
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal BUSY | ABORTED | CALL_FAILED | NOT_ENOUGH_GOLD when ok is false
function Buy.BuySingle(auctionID, buyout, itemKey, name, qty, offer, onComplete)
	local id = tonumber(auctionID)
	-- One auction purchase at a time: a bid still waiting for its answer is never overwritten by another one, even when the
	-- busy flag was released (the answer of the first would then be matched to the wrong purchase).
	if pendingItemBuy then
		Agio.Log("warn", LOG, "buy.refused_busy", "Auction purchase not sent: another auction purchase still waits for its answer", {
			auctionID = id, pendingAuctionID = pendingItemBuy.auctionID,
		})
		return false, Refusal.BUSY
	end
	-- Both early exits are errors, and they name the reason.
	if not Api.Has("PlaceBid") then
		Agio.Log("error", LOG, "buy.item.unavailable",
			"Non-commodity purchase unavailable: C_AuctionHouse.PlaceBid is missing", {
				auctionID = id,
				itemID = tonumber(offer and offer.itemID),
			})
		return false, Refusal.API_MISSING
	end
	if not id or id <= 0 then
		Agio.Log("error", LOG, "buy.item.no_auction_id",
			"Non-commodity purchase aborted: the offer has no auctionID", {
				itemID = tonumber(offer and offer.itemID),
				price = tonumber(offer and offer.price),
				qty = tonumber(qty),
				searchIndex = tonumber(offer and offer.searchIndex),
			})
		return false, Refusal.ABORTED
	end
	local expected = {
		auctionID = id,
		itemID = tonumber(offer and offer.itemID),
		-- The quantity the row shows (the live check compares it with the client's row). A non-stackable row shows its own
		-- quantity, which can be more than the one piece bought, so the purchase's `qty` is only the fallback for an offer
		-- without one. The pieces bought are `qty` (pendingItemBuy.qty, accounting).
		qty = tonumber(offer and offer.qty) or tonumber(qty),
		-- `price` is the whole-stack buyout for every offer the AH builds; a captured Sniper lot keeps its own
		-- `buyout` while `price` stays the unit price for its thresholds.
		buyout = tonumber(offer and (offer.buyout or offer.price)) or tonumber(buyout),
	}
	local live, liveComplete = Agio.AH.Query.GetLiveAuctionRow(offer, itemKey)
	-- `itemKey` may arrive as the client's key table (live read); accounting wants the string key.
	local accountKey = type(itemKey) == "string" and itemKey
		or (type(offer) == "table" and offer.key)
		or (expected.itemID and ("i:" .. tostring(expected.itemID)))
		or nil
	local okV, reason, amount = false, "no_rules", nil
	if buyoutValidator then
		okV, reason, amount = buyoutValidator(expected, live)
	end
	if not okV then
		Agio.Log("warn", LOG, "buyout.abort", "Purchase aborted before PlaceBid", {
			reason = reason,
			auctionID = expected.auctionID,
			itemID = expected.itemID,
			expectedBuyout = expected.buyout,
			liveBuyout = live and live.buyoutAmount or nil,
			liveQuantity = live and live.quantity or nil,
			complete = liveComplete,
		})
		-- A lot missing from complete results is OFFER_GONE; when results are incomplete it could not be confirmed
		-- (ROW_UNCONFIRMED). Both mark the list stale and show exactly one toast (AHModals.ShowRefusal skips both).
		if reason == "no_live_row" then
			local refusal = (liveComplete == false) and Refusal.ROW_UNCONFIRMED or Refusal.OFFER_GONE
			Buy.MarkListStale(refusal)
			if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
				Agio.Kit.ShowRefusal(refusal)
			end
			return false, refusal
		end
		return false, Refusal.ABORTED
	end
	local gateOk, refusal = Gate.CanSend("bid")
	if not gateOk then
		return false, refusal
	end
	local unaffordable = RefuseUnaffordable("bid", amount or expected.buyout or 0, {
		itemID = expected.itemID, qty = tonumber(qty) or 1, auctionID = expected.auctionID,
	})
	if unaffordable then
		return false, unaffordable
	end
	-- A whole-gold amount is the documented form of a bid; copper is sent as typed but made visible in the log,
	-- because a copper amount the server refuses gives no answer at all.
	if type(amount) == "number" and amount % 10000 ~= 0 then
		Agio.Log("warn", LOG, "buy.item.copper_amount", "Buyout has a copper part; the server may refuse it silently", {
			auctionID = expected.auctionID,
			amount = amount,
			copper = amount % 10000,
		})
	end
	Gate.SetBusy(true, "bid")
	local started = Api.Now()
	-- Stored before the call: the client reports a blocked call (ADDON_ACTION_BLOCKED) inside it, and that report ends this
	-- purchase (OnAddonActionBlocked). The purchase is complete only when AUCTION_HOUSE_PURCHASE_COMPLETED names this auction
	-- (OnItemPurchaseCompleted).
	local pending = {
		auctionID = expected.auctionID,
		accountKey = accountKey or ("a:" .. tostring(expected.auctionID)),
		name = name or Strings.T("auction_adapter", "default_auction_name"),
		qty = qty or 1,
		amount = amount,
		itemID = expected.itemID or ItemIdOf(itemKey),
		sentAt = started,
		onComplete = onComplete,
	}
	pendingItemBuy = pending
	if not Api.PlaceBid(expected.auctionID, amount) then
		if pendingItemBuy ~= pending then
			return true, nil -- already ended inside the call, its caller was told
		end
		pendingItemBuy = nil
		Gate.SetBusy(false)
		Agio.Log("warn", LOG, "buy.failed", "PlaceBid call failed; nothing was bought", {
			stage = "bid", reason = Refusal.CALL_FAILED, auctionID = expected.auctionID, amount = amount,
		})
		return false, Refusal.CALL_FAILED
	end
	if pendingItemBuy ~= pending then
		return true, nil -- blocked inside the call: the purchase already ended and its caller was told
	end
	Gate.BeginPurchaseHold("bid")
	Agio.Log("info", LOG, "buy.item", "PlaceBid sent, waiting for the purchase result", {
		auctionID = expected.auctionID,
		buyout = amount,
		itemID = expected.itemID,
		stage = "bid",
	})
	return true, nil
end

-- ---------------------------------------------------------------------------
-- Commodity purchase (2 steps)
-- ---------------------------------------------------------------------------

--- Step 1: asks the server for the live quote. COMMODITY_PRICE_UPDATED answers it (HandleCommodityPrice). The ceiling is
--- hard: a quote above the list's total or unit price, or for another quantity, cancels the purchase and nothing is bought.
---@param itemID number
---@param qty number
---@param unitPrice number ceiling per unit, copper
---@param onReady fun(ok: boolean, unitPrice: number|nil, totalPrice: number|nil, reason: TWPurchaseRefusal|nil)|nil
---@param onComplete fun(ok: boolean, reason: TWPurchaseRefusal|nil)|nil
---@param maxTotalCost number|nil
---@param itemName string|nil
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal
function Buy.StartCommodity(itemID, qty, unitPrice, onReady, onComplete, maxTotalCost, itemName)
	if not Api.Has("StartCommoditiesPurchase") then
		return false, Refusal.API_MISSING
	end
	local gateOk, refusal = Gate.CanSend("commodity")
	if not gateOk then
		return false, refusal
	end
	-- The most the purchase can take: the list's total (its ceiling), checked before the quote is asked for.
	local ceilingTotal = (type(maxTotalCost) == "number" and maxTotalCost > 0) and maxTotalCost
		or ((tonumber(unitPrice) or 0) * (tonumber(qty) or 1))
	local unaffordable = RefuseUnaffordable("start", ceilingTotal, { itemID = itemID, qty = qty })
	if unaffordable then
		return false, unaffordable
	end
	Gate.SetBusy(true, "commodity")
	local pending = {
		itemID = itemID,
		itemKey = "i:" .. tostring(itemID),
		name = itemName or ("Item #" .. tostring(itemID)),
		qty = qty,
		unitPrice = unitPrice,
		totalPrice = (tonumber(unitPrice) or 0) * (tonumber(qty) or 1),
		maxTotalCost = (type(maxTotalCost) == "number" and maxTotalCost > 0) and maxTotalCost or nil,
		ready = false,
		stage = "start",
		sentAt = Api.Now(),
		onReady = onReady,
		onComplete = onComplete,
	}
	pendingCommodityBuy = pending
	if not Api.StartCommoditiesPurchase(itemID, qty) then
		if pendingCommodityBuy ~= pending then
			return true, nil -- already ended inside the call, its caller was told
		end
		pendingCommodityBuy = nil
		Gate.SetBusy(false)
		Agio.Log("warn", LOG, "buy.failed", "StartCommoditiesPurchase call failed; nothing was bought", {
			stage = "start", reason = Refusal.CALL_FAILED, itemID = itemID, qty = qty,
		})
		return false, Refusal.CALL_FAILED
	end
	if pendingCommodityBuy ~= pending then
		return true, nil -- blocked inside the call: the purchase already ended and its caller was told
	end
	-- The purchase holds the auction throttle from its first request (its busy flag bounds it until the quote).
	Gate.BeginPurchaseHold("commodity")
	Agio.Log("info", LOG, "commodity.start", "StartCommoditiesPurchase sent, waiting for the quote", {
		itemID = itemID, qty = qty, stage = "start",
	})
	return true, nil
end

-- Why a confirm for itemID and qty has no quote to send, nil when the pending quote is the one it asks for. The conditions are
-- checked in order: no pending quote, a quote the server has not answered yet (not ready), a quote already confirmed (its
-- stage is no longer "start"), a quote for another item, a quote for another quantity.
---@param itemID number
---@param qty number
---@return string|nil condition
local function NoMatchingQuote(itemID, qty)
	local p = pendingCommodityBuy
	if not p then
		return "no_pending_quote"
	end
	if not p.ready then
		return "not_ready"
	end
	if p.stage ~= "start" then
		return "not_in_start_stage"
	end
	if tonumber(p.itemID) ~= tonumber(itemID) then
		return "item_mismatch"
	end
	if tonumber(p.qty) ~= tonumber(qty) then
		return "qty_mismatch"
	end
	return nil
end

--- Step 2: the player confirmed the quote (a hardware event). Sent only for the ready quote of this item and quantity:
--- otherwise refused with NO_QUOTE before the busy flag or the client call, and a pending quote is left as it is.
---@param itemID number
---@param qty number
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal
function Buy.ConfirmCommodity(itemID, qty)
	if not Api.Has("ConfirmCommoditiesPurchase") then
		return false, Refusal.API_MISSING
	end
	local condition = NoMatchingQuote(itemID, qty)
	if condition then
		local p = pendingCommodityBuy
		Agio.Log("warn", LOG, "confirm.no_quote", "Commodity confirm refused: no ready quote matches it, nothing sent", {
			itemID = itemID, qty = qty, condition = condition,
			pendingItemID = p and p.itemID or nil, pendingQty = p and p.qty or nil,
			pendingReady = p ~= nil and p.ready == true, pendingStage = p and p.stage or nil,
		})
		return false, Refusal.NO_QUOTE
	end
	local gateOk, refusal = Gate.CanSend("commodity")
	if not gateOk then
		return false, refusal
	end
	-- The quote is held by the server: a confirm the player cannot pay drops it here, before the busy flag is raised.
	local quoted = pendingCommodityBuy
	if not quoted then
		return false, Refusal.NO_QUOTE
	end
	local unaffordable = RefuseUnaffordable("confirm", quoted.totalPrice or 0, { itemID = itemID, qty = qty })
	if unaffordable then
		pendingCommodityBuy = nil
		Gate.EndPurchaseHold("unaffordable")
		return false, unaffordable
	end
	Gate.SetBusy(true, "commodity")
	-- The confirm is in flight: it holds the throttle until its result, or until its busy timeout clears it.
	Gate.BeginPurchaseHold("confirm")
	quoted.stage = "confirm"
	quoted.sentAt = Api.Now() or quoted.sentAt
	local sent = Api.ConfirmCommoditiesPurchase(itemID, qty)
	if pendingCommodityBuy ~= quoted then
		return true, nil -- blocked inside the call: the purchase already ended and its caller was told
	end
	if not sent then
		pendingCommodityBuy = nil
		Gate.EndPurchaseHold("call_failed")
		Gate.SetBusy(false)
		Agio.Log("warn", LOG, "buy.failed", "ConfirmCommoditiesPurchase call failed; nothing was bought", {
			stage = "confirm", reason = Refusal.CALL_FAILED, itemID = itemID, qty = qty,
		})
		-- Same as COMMODITY_PURCHASE_FAILED: the list on screen may be out of date, so R blinks until it is refreshed.
		Buy.MarkListStale(Refusal.CALL_FAILED)
		return false, Refusal.CALL_FAILED
	end
	Agio.Log("info", LOG, "commodity.confirm", "ConfirmCommoditiesPurchase sent, waiting for the result", {
		itemID = itemID, qty = qty, stage = "confirm",
	})
	return true, nil
end

-- COMMODITY_PRICE_UPDATED: the server answered StartCommoditiesPurchase with the live quote. The ceiling is hard: the
-- quote must cover exactly the requested quantity and must not cost more in total or per unit than the plan on screen.
-- Anything else is a price change: the pending buy is cleared, nothing is confirmed and the list is marked stale.
-- `quotedQty` is the quantity the quote covers (the event's first argument); nil skips that check for callers that only
-- pass the prices.
---@param unitPrice any
---@param totalPrice any
---@param quotedQty any|nil
function Buy.HandleCommodityPrice(unitPrice, totalPrice, quotedQty)
	local p = pendingCommodityBuy
	if not p then return end
	local totalKnown = not Api.IsSecret(totalPrice) and type(totalPrice) == "number"
	local unitKnown = not Api.IsSecret(unitPrice) and type(unitPrice) == "number"
	local qtyQuoted = (not Api.IsSecret(quotedQty)) and tonumber(quotedQty) or nil
	local withinBudget = Api.IsSecret(unitPrice)
	if not withinBudget then
		if totalKnown and p.maxTotalCost then
			withinBudget = (totalPrice <= p.maxTotalCost)
		elseif unitKnown then
			withinBudget = (unitPrice <= p.unitPrice)
		else
			withinBudget = false
		end
		-- Both ceilings when the quote exposes both: the total is the exact plan cost and the unit the plan's maximum.
		if withinBudget and totalKnown and unitKnown and p.maxTotalCost then
			withinBudget = (unitPrice <= p.unitPrice)
		end
	end
	local quantityOk = (qtyQuoted == nil) or (qtyQuoted == tonumber(p.qty))
	-- Every quote is logged with the total the list said it would cost, so a quote that differs from the list stays visible.
	local expectedTotal = p.maxTotalCost or ((tonumber(p.unitPrice) or 0) * (tonumber(p.qty) or 1))
	local quotedTotal = (totalKnown and totalPrice > 0) and totalPrice or nil
	local quotedUnit = unitKnown and unitPrice or nil
	Agio.Log("info", LOG, "buy.quote", "Commodity quote received", {
		itemID = p.itemID,
		qty = p.qty,
		quotedQty = qtyQuoted,
		expectedTotal = expectedTotal,
		quotedTotal = quotedTotal,
		quotedUnitPrice = quotedUnit,
		accepted = withinBudget == true and quantityOk,
	})
	if withinBudget and quantityOk then
		p.ready = true
		p.readyAt = NowSeconds()
		-- The quote is held by the server until the player confirms: waiting for that click is not a stuck request.
		-- Release the busy flag so its safety timeout cannot cancel the pending purchase; ConfirmCommodity raises it
		-- again for the real request. The purchase keeps the auction throttle while the quote waits for its click, for
		-- Gate.PURCHASE_QUOTE_HOLD_SECONDS at most (the browsing queries then go on as before).
		Gate.SetBusy(false)
		Gate.BeginPurchaseHold("quote", Gate.PURCHASE_QUOTE_HOLD_SECONDS)
		if totalKnown and totalPrice > 0 then
			p.totalPrice = totalPrice
		end
		Agio.Log("info", LOG, "commodity.ready", "Commodity quote ready, waiting for the confirm click", {
			itemID = p.itemID,
			qty = p.qty,
			totalPrice = p.totalPrice,
		})
		if p.onReady then
			Agio.SafeCall(LOG, "commodity.onReady", p.onReady, true, unitPrice, p.totalPrice, nil)
		end
	else
		local onReady = p.onReady
		local onComplete = p.onComplete
		pendingCommodityBuy = nil
		Gate.EndPurchaseHold("price_exceeded")
		Gate.SetBusy(false)
		local refusal = (not quantityOk) and Refusal.QUANTITY_CHANGED or Refusal.PRICE_CHANGED
		Agio.Log("warn", LOG, "buy.failed", "Commodity quote exceeded the hard price or quantity ceiling before confirm", {
			stage = "start",
			reason = refusal,
			itemID = p.itemID,
			qty = p.qty,
			quotedQty = qtyQuoted,
			quantityOk = quantityOk,
			unitPrice = unitPrice,
			totalPrice = totalPrice,
			maxUnitPrice = p.unitPrice,
			maxTotalCost = p.maxTotalCost,
		})
		if onReady then
			Agio.SafeCall(LOG, "commodity.onReadyFail", onReady, false, unitPrice, totalPrice, refusal)
		end
		if onComplete then
			Agio.SafeCall(LOG, "commodity.onCompleteFail", onComplete, false, refusal)
		end
		-- A won auction can shift the result list under a stale index and fire this alert. The pending buy is already
		-- cleared above; tell the user the remedy once.
		Buy.NotifyReloadHint(refusal)
	end
end

-- ---------------------------------------------------------------------------
-- Outcomes (driven by client events; named so the offline tests call them)
-- ---------------------------------------------------------------------------

--- AUCTION_HOUSE_PURCHASE_COMPLETED: the server finished a purchase (payload: the auction id).
---@param auctionID any
function Buy.OnItemPurchaseCompleted(auctionID)
	local p = pendingItemBuy
	local id = (not Api.IsSecret(auctionID)) and tonumber(auctionID) or nil
	PruneLate()
	if not (p and id == p.auctionID) then
		for i = 1, #lateItemBuys do
			if lateItemBuys[i].auctionID == id then
				local late = table.remove(lateItemBuys, i)
				RecordLate(late)
				return
			end
		end
	end
	if not p then
		Agio.Log("debug", LOG, "buy.item.idle", "Purchase completed with no purchase of the addon pending", { auctionID = id })
		return
	end
	if id ~= p.auctionID then
		Agio.Log("warn", LOG, "buy.item.unmatched", "Purchase completed for another auction; the pending purchase keeps waiting", {
			pendingAuctionID = p.auctionID, auctionID = id, stage = "bid",
		})
		return
	end
	pendingItemBuy = nil
	Gate.EndPurchaseHold("result")
	Gate.SetBusy(false)
	Agio.Log("info", LOG, "buy.item.completed", "Auction purchase completed", {
		auctionID = p.auctionID, itemID = p.itemID, qty = p.qty, amount = p.amount, duration = SinceSent(p.sentAt),
	})
	Agio.Events.Emit(Agio.Contracts.EVENTS.AH_BUY_COMPLETED, {
		itemKey = p.accountKey, name = p.name, qty = p.qty, totalCopper = p.amount,
	})
	FinishSingle(p, true, nil)
	EmitPurchaseSucceeded(p.itemID)
end

--- AUCTION_HOUSE_CLOSED: the session ends, so a commodity flow and a bought auction end with it.
function Buy.OnAHClosed()
	Gate.SetAHOpen(false)
	CancelCommodityFlow(Refusal.AH_CLOSED)
	Buy.CancelPendingSingle(Refusal.AH_CLOSED)
	-- The gate's waiting requests, purchase hold and busy flag end with the session: the same reset as the R refresh.
	Gate.StopAll(Refusal.AH_CLOSED)
	Buy.ClearListStale("ah_closed")
	-- The views drop their parked browsing and undercut queries on this event (they never resend after a close).
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_CLOSED")
	end
end

--- AUCTION_HOUSE_THROTTLED_SYSTEM_READY: the client's message system can take requests again. The views retry the
--- one request they parked; this event is the only trigger of that retry (no timer).
function Buy.OnThrottleReady()
	Agio.Log("debug", LOG, "throttle.ready", "Auction message system ready")
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_THROTTLE_READY")
	end
end

--- AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED: the client holds one of our requests until its message system is ready. A
--- purchase is queued, not refused, so nothing changes here: its busy flag stays until its answer. Logged only.
function Buy.OnThrottleQueued()
	Agio.Log("info", LOG, "throttle.queued", "Auction request queued by the client until its message system is ready", {
		busyKind = Gate.GetBusyKind() or "none",
	})
end

--- AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED: the client dropped one of our requests because its queue is full. When a
--- purchase is in flight (busy kind "bid" or "commodity"), it ends as failed with refusal DROPPED through the same
--- callbacks as a cancel: its row goes idle and the caller shows the toast. Otherwise it is only logged.
function Buy.OnThrottleDropped()
	local busyKind = Gate.GetBusyKind()
	local inFlight = busyKind == "bid" or busyKind == "commodity"
	Agio.Log("warn", LOG, "throttle.dropped", inFlight and "Client dropped the purchase in flight: its queue is full" or
		"Client dropped an auction request: its queue is full, no purchase was in flight", {
		busyKind = busyKind or "none", purchaseInFlight = inFlight,
	})
	if not inFlight then
		return
	end
	if not CancelCommodityFlow(Refusal.DROPPED) then
		Buy.CancelPendingSingle(Refusal.DROPPED)
	end
	Gate.SetBusy(false)
end

-- The addons whose purchase calls are ours: a blocked call of one while a purchase waits is that purchase's failure. The
-- client names the module that made the call (Agio_AH), or the core.
local OWN_ADDONS = { Agio = true, Agio_AH = true }

--- ADDON_ACTION_FORBIDDEN / ADDON_ACTION_BLOCKED: the client refused a protected call of an addon. The names come as
--- the event's arguments (guarded: they may be secret values). Always logged, so a blocked purchase is never silent.
--- A "blocked" call of Agio while a purchase waits ends that purchase at once (nothing was bought): the same path as a
--- dropped purchase, with refusal BLOCKED, instead of waiting for the safety timeout.
---@param kind string "forbidden" | "blocked"
---@param addonName any
---@param funcName any
function Buy.OnAddonActionBlocked(kind, addonName, funcName)
	-- A refused reload of Agio is the core's (Agio.RequestReload logs and reports it): it is no purchase and is not logged here.
	if Agio.IsReloadRefusal(addonName, funcName) then
		return
	end
	local function Text(value)
		return (not Api.IsSecret(value) and type(value) == "string") and value or nil
	end
	local stage = (pendingCommodityBuy and pendingCommodityBuy.stage) or (pendingItemBuy and "bid") or nil
	-- The last request the gate let through (kind and age): the call the client refused is usually that one.
	local lastKind, lastAgeSec = Gate.LastCall()
	local addon = Text(addonName)
	local purchasePending = pendingCommodityBuy ~= nil or pendingItemBuy ~= nil
	Agio.Log("warn", LOG, "addon.action.blocked", "The client blocked a protected addon action", {
		kind = kind, addon = addon, func = Text(funcName), pendingStage = stage, purchasePending = purchasePending,
		inCombat = Api.InCombat(),
		lastCallKind = lastKind, lastCallAgeSec = lastAgeSec,
	})
	if kind ~= "blocked" or not OWN_ADDONS[addon or ""] or not purchasePending then
		return
	end
	-- Nothing was bought: the pending purchase ends now. CancelCommodityFlow / CancelPendingSingle log it as buy.cancelled with
	-- reason blocked, release the purchase hold and call the caller once, which shows the one toast.
	if not CancelCommodityFlow(Refusal.BLOCKED) then
		Buy.CancelPendingSingle(Refusal.BLOCKED)
	end
end

--- A game error arrived while a purchase was waiting (UI_ERROR_MESSAGE). The busy state is already released.
--- An already-sent bid or commodity confirm is kept as a late record (unless the error is an index desync), so an
--- unrelated UI_ERROR_MESSAGE during RTT never drops its accounting record if the server still completes it.
---@param msg any
function Buy.OnGameError(msg)
	local text = (not Api.IsSecret(msg) and type(msg) == "string") and msg or nil
	local isDesync = Buy.IsIndexDesyncMessage(msg)
	local item = pendingItemBuy
	if item or pendingCommodityBuy then
		Buy.MarkListStale(Refusal.GAME_ERROR)
	end
	if item then
		pendingItemBuy = nil
		if not isDesync then
			PushLateItem(item)
		end
		Agio.Log("warn", LOG, "buy.failed", "Auction purchase refused by the game", {
			auctionID = item.auctionID, stage = "bid", reason = Refusal.GAME_ERROR, msg = text, duration = SinceSent(item.sentAt),
		})
		FinishSingle(item, false, Refusal.GAME_ERROR)
	end
	local comm = pendingCommodityBuy
	if comm then
		pendingCommodityBuy = nil
		if comm.stage == "confirm" and not isDesync then
			PushLateCommodity(comm)
		end
		Agio.Log("warn", LOG, "buy.failed", "Commodity purchase refused by the game", {
			itemID = comm.itemID, qty = comm.qty, stage = comm.stage or "unknown", reason = Refusal.GAME_ERROR, msg = text,
		})
		if comm.onComplete then
			Agio.SafeCall(LOG, "commodity.gameError", comm.onComplete, false, Refusal.GAME_ERROR)
		end
	end
	if item or comm then
		Gate.EndPurchaseHold("game_error")
	end
end

--- The safety timeout fired for a request. Names it (kind and stage) and clears its pending record. The commodity
--- button is reset by the UI through AH_BUSY_TIMEOUT.
---@param kind string|nil
function Buy.OnBusyTimeout(kind)
	if kind == "bid" and pendingItemBuy then
		local p = pendingItemBuy
		pendingItemBuy = nil
		Gate.EndPurchaseHold("busy_timeout")
		Buy.MarkListStale(Refusal.UNCONFIRMED)
		Agio.Log("warn", LOG, "buy.unconfirmed", "Auction purchase not confirmed before the safety timeout", {
			kind = "bid", stage = "bid", auctionID = p.auctionID, itemID = p.itemID, qty = p.qty, amount = p.amount,
			timeout = Gate.AH_BUSY_TIMEOUT, duration = SinceSent(p.sentAt),
		})
		-- The server may still answer this bid (the gold is spent then): kept as a late record, its callback is not called again.
		PushLateItem(p)
		FinishSingle(p, false, Refusal.UNCONFIRMED)
	elseif kind == "commodity" and pendingCommodityBuy then
		local p = pendingCommodityBuy
		pendingCommodityBuy = nil
		Gate.EndPurchaseHold("busy_timeout")
		Buy.MarkListStale(Refusal.UNCONFIRMED)
		-- A confirm with no result is buy.timeout (the player waited for it); a quote with no answer is buy.unconfirmed.
		local event, text = "buy.unconfirmed", "Commodity purchase not confirmed before the safety timeout"
		if p.stage == "confirm" then
			event, text = "buy.timeout", "Commodity confirm got no result before the safety timeout: the gate is released"
		end
		Agio.Log("warn", LOG, event, text, {
			kind = "commodity", stage = p.stage or "unknown", itemID = p.itemID, qty = p.qty,
			timeout = Gate.AH_BUSY_TIMEOUT, duration = SinceSent(p.sentAt),
		})
		-- A confirm sent with no answer may still be answered by the server (the gold is spent then): kept as a late record.
		if p.stage == "confirm" then
			PushLateCommodity(p)
		end
		-- The caller shows the refusal in a modal and resets its button; nothing is sent again.
		if p.onComplete then
			Agio.SafeCall(LOG, "commodity.unconfirmedDone", p.onComplete, false, Refusal.UNCONFIRMED)
		end
	end
end

--- COMMODITY_PRICE_UNAVAILABLE: the offer is gone before the quote or the confirm.
function Buy.OnCommodityPriceUnavailable()
	local p = pendingCommodityBuy
	if not p then
		return
	end
	pendingCommodityBuy = nil
	Gate.EndPurchaseHold(Refusal.OFFER_GONE)
	Gate.SetBusy(false)
	Agio.Log("warn", LOG, "buy.failed", "Commodity offer no longer available", {
		itemID = p.itemID, qty = p.qty, stage = p.stage or "start", reason = Refusal.OFFER_GONE,
	})
	-- The list on screen is marked out of date first, then exactly one toast (its text is in the ahnotice namespace). The
	-- callers that hold the quote (an Ask Mode confirmation) close themselves on the completion, without a second toast.
	Buy.NotifyReloadHint(Refusal.OFFER_GONE)
	if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
		Agio.Kit.ShowRefusal(Refusal.OFFER_GONE)
	end
	if p.onReady then
		Agio.SafeCall(LOG, "commodity.unavailReady", p.onReady, false, nil, nil, Refusal.OFFER_GONE)
	end
	if p.onComplete then
		Agio.SafeCall(LOG, "commodity.unavailDone", p.onComplete, false, Refusal.OFFER_GONE)
	end
end

--- COMMODITY_PURCHASE_SUCCEEDED: the confirmed commodity purchase went through.
function Buy.OnCommodityPurchaseSucceeded()
	PruneLate()
	local p = pendingCommodityBuy
	if not (p and p.stage == "confirm") then
		if #lateCommodityBuys > 0 then
			RecordLate(table.remove(lateCommodityBuys, 1))
			return
		end
		Agio.Log("warn", LOG, "buy.commodity.unmatched", "Commodity success with no confirm waiting: not recorded", {
			stage = p and p.stage or "none",
		})
		return
	end
	if #lateCommodityBuys > 0 then
		Agio.Log("warn", LOG, "buy.commodity.late_deferred",
			"Commodity success settled the active confirm instead of an older late record", {
				itemID = p.itemID, qty = p.qty, lateCount = #lateCommodityBuys,
			})
	end
	Gate.SetBusy(false)
	pendingCommodityBuy = nil
	Gate.EndPurchaseHold("result")
	Agio.Log("info", LOG, "buy.commodity.completed", "Commodity purchase completed", {
		itemID = p.itemID, qty = p.qty, duration = SinceSent(p.sentAt),
	})
	Agio.Events.Emit(Agio.Contracts.EVENTS.AH_BUY_COMPLETED, {
		itemKey = p.itemKey or ("i:" .. tostring(p.itemID)), name = p.name, qty = p.qty,
		totalCopper = p.totalPrice or (p.unitPrice * p.qty),
	})
	if p.onComplete then
		Agio.SafeCall(LOG, "commodity.succeeded", p.onComplete, true, nil)
	end
	EmitPurchaseSucceeded(p.itemID)
end

--- COMMODITY_PURCHASE_FAILED: the confirmed commodity purchase was refused.
function Buy.OnCommodityPurchaseFailed()
	PruneLate()
	local p = pendingCommodityBuy
	if not (p and p.stage == "confirm") and #lateCommodityBuys > 0 then
		local late = table.remove(lateCommodityBuys, 1)
		Agio.Log("warn", LOG, "buy.late_failed", "Commodity confirm refused after its safety timeout: nothing recorded", {
			itemID = late.itemID, qty = late.qty, reason = Refusal.FAILED, sinceTimeoutSec = SinceSent(late.timedOutAt),
		})
		return
	end
	if p and p.stage == "confirm" and #lateCommodityBuys > 0 then
		Agio.Log("warn", LOG, "buy.commodity.late_deferred",
			"Commodity failure settled the active confirm instead of an older late record", {
				itemID = p.itemID, qty = p.qty, lateCount = #lateCommodityBuys,
			})
	end
	Gate.SetBusy(false)
	if not p then
		return
	end
	pendingCommodityBuy = nil
	Gate.EndPurchaseHold("result")
	Agio.Log("warn", LOG, "buy.failed", "Commodity purchase failed", {
		itemID = p.itemID, qty = p.qty, stage = p.stage or "confirm", reason = Refusal.FAILED, duration = SinceSent(p.sentAt),
	})
	-- Another buyer or a price move took the offer, so the list on screen is stale (R blinks). It is marked before the
	-- caller shows its toast. The purchase is never sent again; the player presses R and then Comprar on the refreshed row.
	Buy.NotifyReloadHint(Refusal.FAILED)
	if p.onComplete then
		Agio.SafeCall(LOG, "commodity.failed", p.onComplete, false, Refusal.FAILED)
	end
end

--- CHAT_MSG_SYSTEM. A won auction is remembered (it explains a stale list on the next game error). It does not
--- cancel a pending purchase.
---@param msg any
function Buy.OnSystemMessage(msg)
	if Buy.IsAuctionWonMessage(msg) then
		recentAuctionWinAt = NowSeconds()
	end
end

-- ---------------------------------------------------------------------------
-- Purchase reload (AH_PURCHASE_SUCCEEDED)
-- ---------------------------------------------------------------------------

--- Seconds a purchase reload waits after the first confirmed success, so successes that arrive together make one reload.
Buy.RELOAD_DELAY_SEC = 0.5

--- A reloader for one list view. Request(itemID) asks for one reload after a confirmed purchase. Requests that arrive
--- while a reload is pending coalesce into it, and the latest itemID wins. Cancel() drops the pending reload (the Auction
--- House closed). `run(itemID)` does the reload and returns true when the list was reloaded (sent or parked); the
--- purchase.reload line is logged only for such a reload.
---@param tab string "buy" | "sell": the list, as the log names it
---@param run fun(itemID: number): boolean
---@return { Request: fun(itemID: number), Cancel: fun() }
function Buy.NewPurchaseReloader(tab, run)
	local pendingID = nil
	local armed = false
	local token = 0

	local function Flush(t)
		-- A flush scheduled before a Cancel (or before the previous flush) is stale and does nothing.
		if t ~= token or not armed then
			return
		end
		armed = false
		local id = pendingID
		pendingID = nil
		if not id then
			return
		end
		local called, reloaded = Agio.SafeCall(LOG, "purchase.reload." .. tab, run, id)
		if called and reloaded then
			Agio.Log("info", LOG, "purchase.reload", "List reloaded after a confirmed purchase", {
				tab = tab, itemKey = "i:" .. tostring(id), reason = "success",
			})
		end
	end

	local reloader = {}

	function reloader.Request(itemID)
		pendingID = itemID
		if armed then
			return
		end
		armed = true
		token = token + 1
		local t = token
		if not Api.After(Buy.RELOAD_DELAY_SEC, function()
			Flush(t)
		end) then
			Flush(t)
		end
	end

	function reloader.Cancel()
		pendingID = nil
		armed = false
		token = token + 1
	end

	return reloader
end

-- The busy flag that times out names the request that never answered; its pending record is cleared here.
Gate.SetTimeoutHandler(function(kind)
	Buy.OnBusyTimeout(kind)
end)

-- Event wiring: AH close, purchase completion, commodity quote and result, game errors and system messages.
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
		Buy.OnAHClosed()
	end)

	-- The server finished a bought auction (payload: auctionID). It is the only success signal of a non-commodity purchase.
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
		Buy.OnItemPurchaseCompleted(auctionID)
	end)

	-- The client's message system is ready again: the views resend the one browsing or undercut request they parked.
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function()
		Buy.OnThrottleReady()
	end)

	-- The client queues a request it cannot send yet (a purchase too) and drops one only when its queue is full.
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", function()
		Buy.OnThrottleQueued()
	end)

	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
		Buy.OnThrottleDropped()
	end)

	-- The client sends the unit price and the total, not the quantity.
	Agio.Events.RegisterWoWEvent("COMMODITY_PRICE_UPDATED", function(_, unitPrice, totalPrice)
		Buy.HandleCommodityPrice(unitPrice, totalPrice)
	end)

	Agio.Events.RegisterWoWEvent("COMMODITY_PRICE_UNAVAILABLE", function()
		Buy.OnCommodityPriceUnavailable()
	end)

	Agio.Events.RegisterWoWEvent("COMMODITY_PURCHASE_SUCCEEDED", function()
		Buy.OnCommodityPurchaseSucceeded()
	end)

	Agio.Events.RegisterWoWEvent("COMMODITY_PURCHASE_FAILED", function()
		Buy.OnCommodityPurchaseFailed()
	end)

	-- The client refused a protected addon call: logged as a warning (a blocked purchase of Agio ends at once, see above).
	Agio.Events.RegisterWoWEvent("ADDON_ACTION_FORBIDDEN", function(_, addonName, funcName)
		Buy.OnAddonActionBlocked("forbidden", addonName, funcName)
	end)

	Agio.Events.RegisterWoWEvent("ADDON_ACTION_BLOCKED", function(_, addonName, funcName)
		Buy.OnAddonActionBlocked("blocked", addonName, funcName)
	end)

	-- WoW Forever delivers UI_ERROR_MESSAGE text at arg 2 (guarded with issecretvalue).
	Agio.Events.RegisterWoWEvent("UI_ERROR_MESSAGE", function(_, _, msg)
		if Gate.IsBusy() then
			-- The kind is read before the release: it names the request the game error ended ("post", "bid", ...).
			local busyKind = Gate.GetBusyKind()
			Gate.SetBusy(false)
			Agio.AH.Post.ClearPostSentAt()
			Buy.OnGameError(msg)
			-- The request that was waiting is over: listeners (the Sell tab) drop what they held for it, and only a posting's
			-- own error ends a posting (kind "post").
			Agio.Log("warn", LOG, "request.failed", "Game error while an auction request was waiting", {
				msg = (not Api.IsSecret(msg) and type(msg) == "string") and msg or nil,
				kind = busyKind,
			})
			if Agio.Events and Agio.Events.Emit then
				Agio.Events.Emit("AH_REQUEST_FAILED", busyKind)
			end
		end
		if Api.IsSecret(msg) or type(msg) ~= "string" then
			return
		end
		if Buy.IsIndexDesyncMessage(msg) then
			-- The result list shifted under a stale index (typically after winning an auction): drop the pending
			-- queue so the same alert cannot repeat.
			local hadPending = Buy.ClearPendingBuyQueue(Refusal.INDEX_DESYNC)
			-- A pending purchase reports INDEX_DESYNC itself (its modal); this notice covers the stale list after a win.
			if not hadPending and (NowSeconds() - recentAuctionWinAt) < 15 then
				Buy.NotifyReloadHint(Refusal.INDEX_DESYNC)
			end
		elseif pendingCommodityBuy then
			Agio.Log("warn", LOG, "ui.error", msg)
		end
	end)

	-- Winning an auction can invalidate the index of the cached search list; remember it.
	Agio.Events.RegisterWoWEvent("CHAT_MSG_SYSTEM", function(_, msg)
		Buy.OnSystemMessage(msg)
	end)
end
