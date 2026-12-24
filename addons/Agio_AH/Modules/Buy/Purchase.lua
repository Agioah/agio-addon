-- Agio.AH.Purchase: the one door of every purchase of the Auction House. Every UI path (the Buy tab, the Sell tab's Flip sweep
-- and rows, the Sniper) calls Purchase.Execute, and the confirmation of a waiting quote goes through Purchase.ConfirmQuote.
-- Nothing in Agio_AH/UI calls the buy service or the coordinator's click directly (tests/source_guard.lua enforces it), and only
-- the buy service calls the client's purchase functions (Agio.AH.Api, tests/source_guard.lua).
--
-- Where each guard lives today, in the order a click meets them (every mode runs the same chain, except that a Sniper lot
-- skips the wallet share, step 3: only the safe-buy ceiling stops it):
--   0. single auction (#57): a non-stackable row (or an item auction of an unknown stack size) is bought one piece per click;
--      a commodity request of more than one unit on it is refused before any call (BuyValidation.SingleAuctionRefusal).
--   1. busy and double click: Coordinator.Click ignores a click on a row whose purchase is in flight (no attempt, no call);
--      Agio.AH.Gate.CanSend refuses a second request while the busy flag of a purchase is up.
--   2. safe-buy ceiling (the Flip ceiling, the market ceiling): Coordinator SafeCheck -> FlipRadar.CheckSafeBuy.
--   3. wallet share (25 % of the player's money): BuyPolicy.Decide -> BuyLot.ExceedsWalletShare.
--   4. confirmation: BuyPolicy.Decide and the mode (Ask Mode asks in one modal; Quick waits for the row's Confirmar). A
--      commodity quote above the list price asks in Ask Mode and only warns in Quick (the row still waits for its Confirmar).
--   5. affordability: Agio.AH.Buy (AuctionBuyService, RefuseUnaffordable) before every send: start, confirm and bid.
--   6. buyout and quote checks: BuyValidation.ValidateBuyout before PlaceBid; a confirm needs the ready quote of its item and
--      quantity (Buy.ConfirmCommodity, refusal NO_QUOTE).
--   7. the client path by kind: a commodity offer goes StartCommoditiesPurchase -> ConfirmCommoditiesPurchase; any other offer
--      is one PlaceBid for its whole-stack buyout.
-- The Buy tab plans its quantity (BuyValidation.PlanRowPurchase, and its refusals) in BuyView before it calls this door: that
-- plan is still a UI step, not yet behind the door.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.AH = Agio.AH or {}

local LOG = "ah.purchase"

---@class TWAHPurchase
local Purchase = {}
Agio.AH.Purchase = Purchase

--- The tabs a purchase can come from. The source is logged; the purchase itself does not depend on it.
Purchase.SOURCES = { buy = true, sell_flip = true, sniper = true }

local function Coordinator()
	return Agio.MODULES.BuyCoordinator
end

-- Ends a request that was refused before it reached the coordinator: its onEnd runs once with purchased = false.
local function EndRefused(onEnd)
	if onEnd then
		Agio.SafeCall(LOG, "purchase.refused.onEnd", onEnd, false)
	end
end

--- The one entry of a purchase.
--- request = {
---   source  "buy" | "sell_flip" | "sniper": the tab whose button was clicked
---   item    the browse, bag or Sniper item (it names the purchase: id, name, key)
---   offer   the offer the row shows; its route is offer.isCommodity (two steps) or an item auction (one step)
---   radar   the Sell tab's Flip Radar (its ceiling is the safe-buy check); nil on the Buy tab and the Sniper
---   qty     the quantity the row planned; nil lets the coordinator read it from the offer
---   kind    optional, "item" | "commodity": when given it must name the route of the offer, or nothing is sent
---   onDone  runs once, when the server confirmed the purchase
---   onEnd   runs once when this click's attempt ends, for any reason (a refused request included)
--- }
--- The confirmation (Ask Mode or Quick) is read from the configuration, never from the request.
---@param request table
---@return boolean accepted false when the request is malformed or names another route: nothing is sent, and it is logged
function Purchase.Execute(request)
	local r = type(request) == "table" and request or {}
	local item, offer = r.item, r.offer
	local kind = nil
	if type(offer) == "table" then
		kind = offer.isCommodity and "commodity" or "item"
	end
	if type(item) ~= "table" or type(offer) ~= "table" or not Purchase.SOURCES[r.source] then
		Agio.Log("error", LOG, "purchase.invalid", "Purchase refused: the request names no item or no offer, or an unknown source", {
			source = r.source, hasItem = type(item) == "table", hasOffer = type(offer) == "table",
		})
		EndRefused(r.onEnd)
		return false
	end
	if r.kind ~= nil and r.kind ~= kind then
		Agio.Log("error", LOG, "purchase.kind_mismatch", "Purchase refused: the request names another route than its offer", {
			source = r.source, kind = r.kind, offerKind = kind, itemID = item.id,
		})
		EndRefused(r.onEnd)
		return false
	end
	-- The single-auction guard (#57): a non-stackable row (or an item auction of an item whose stack size is unknown) is bought one
	-- piece per click; a commodity request of more than one unit on it is refused before any client call.
	local BV = Agio.MODULES.BuyValidation
	local refusal = BV.SingleAuctionRefusal(item, offer, r.qty)
	if refusal then
		Agio.Log("error", LOG, "purchase.single_auction_refused", "Purchase refused: a single-auction row names the commodity route", {
			source = r.source, reason = refusal, itemID = item.id, maxStack = item.maxStack, unit = BV.QtyUnit(item),
			isCommodity = offer.isCommodity == true, auctionID = offer.auctionID, offerQty = offer.qty, qty = r.qty,
		})
		Agio.Kit.Notify(BV.Text("single_auction_refused"), "error")
		EndRefused(r.onEnd)
		return false
	end
	Agio.Log("info", LOG, "purchase.request", "Purchase requested", {
		source = r.source, kind = kind, itemID = item.id, qty = r.qty,
	})
	Coordinator().Click(item, offer, r.radar, r.onDone, r.qty, r.onEnd)
	return true
end

--- The one confirm path of a waiting quote, for both surfaces. feedback = { surface = "modal" | "row", onEnd = fn|nil }:
--- "modal" is the Ask Mode confirmation (its click), "row" the Quick row's Confirmar click (onEnd ends that click). The rules
--- are the same on both: a quote that is no longer the live one sends nothing, a busy refusal keeps the quote, any other
--- refusal drops it. See BuyCoordinator.ConfirmQuote.
---@param quote table the live quote the coordinator holds
---@param feedback { surface: "modal"|"row", onEnd: fun(purchased: boolean)|nil }
function Purchase.ConfirmQuote(quote, feedback)
	return Coordinator().ConfirmQuote(quote, feedback)
end

--- Stops the purchases the window holds for the player, before a refresh (R): see BuyCoordinator.StopAll.
---@param reason TWPurchaseRefusal
---@return { askModal: boolean, commodityCancelled: boolean, rowReset: boolean }
function Purchase.StopAll(reason)
	return Coordinator().StopAll(reason)
end

return Purchase
