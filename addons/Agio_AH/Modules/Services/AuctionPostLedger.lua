-- Agio.AH.PostLedger: records in the accounting the postings and the cancellations this addon sends, only when the server
-- confirms them. A posting is held from the call until AUCTION_HOUSE_AUCTION_CREATED; a cancellation until AUCTION_CANCELED
-- carries its auction id (the postings it matches lose their deposit then). A game error ends only the request the gate names
-- as in flight (AH_REQUEST_FAILED: a posting or a cancellation), never one waiting for an unrelated error; AUCTION_HOUSE_POST_ERROR
-- drops the held posting. The gate's busy timeout (AH_BUSY_TIMEOUT, 5 s) drops a held
-- cancellation only: a posting may be confirmed later (the Sell tab waits for it up to POST_HOLD_MAX_SEC), and past that
-- limit a held posting is too old to be the one a late AUCTION_HOUSE_AUCTION_CREATED confirms.
-- The service that sends them (AuctionPostService) only holds them here; a confirmed posting or cancellation is emitted
-- as an event (Contracts.EVENTS.AH_AUCTION_POSTED / AH_AUCTION_CANCELLED), and the accounting module records it.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.AH = Agio.AH or {}

local PostLedger = {}
Agio.AH.PostLedger = PostLedger

local LOG = "ah.post"
local POST_HOLD_MAX_SEC = 20 -- the Sell tab's post safety timeout (SellView POST_SAFETY_TIMEOUT_SEC)

local function Now()
	return (type(_G.GetTime) == "function" and _G.GetTime()) or 0
end

local pendingPost = nil -- { itemKey, name, qty, unitPrice, deposit }: the estimated deposit of the posting
local pendingCancel = nil -- { auctionID, itemKey, name, qty, unitPrice }
-- The deposit of each auction this session posted and the server confirmed: auctionID -> { deposit, qty }. Session only,
-- never saved: a confirmed cancellation forgets its entry. Agio knows the deposit of these auctions and of no other.
local knownDeposits = {}

--- The deposit a cancellation loses, when Agio knows it: the auction was posted by this addon in this session and the
--- server confirmed it, and the quantity asked is the posted one. A partly sold auction returns nil (nothing is guessed).
---@param auctionID number|string
---@param qty number|nil the units of the auction being cancelled
---@return number|nil copper
function PostLedger.GetKnownDeposit(auctionID, qty)
	local id = tonumber(auctionID)
	local known = id and knownDeposits[id]
	if not known or tonumber(qty) ~= known.qty then
		return nil
	end
	return known.deposit
end

--- Holds a posting that was just sent until the server confirms it.
---@param post table { itemKey, name, qty, unitPrice, deposit }
function PostLedger.HoldPost(post)
	if type(post) == "table" then
		post.heldAt = Now()
	end
	pendingPost = post
end

--- Holds a cancellation that was just sent until the server confirms it.
---@param cancel table { auctionID, itemKey, name, qty, unitPrice }
function PostLedger.HoldCancel(cancel)
	pendingCancel = cancel
end

--- Forgets the held posting: the server refused it (AUCTION_HOUSE_POST_ERROR), so it is never recorded.
---@param reason string
function PostLedger.DropHeldPost(reason)
	if pendingPost then
		Agio.Log("warn", LOG, "post.unrecorded", "Posting not confirmed by the server, not recorded", {
			reason = reason, itemKey = pendingPost.itemKey, qty = pendingPost.qty,
		})
		pendingPost = nil
	end
end

--- Forgets the held cancellation: the client blocked or refused it, so it is never recorded.
---@param reason string
function PostLedger.DropHeldCancel(reason)
	if pendingCancel then
		Agio.Log("warn", LOG, "auction.cancel_unrecorded", "Cancellation not confirmed by the server, not recorded", {
			reason = reason, auctionID = pendingCancel.auctionID,
		})
		pendingCancel = nil
	end
end

-- AUCTION_HOUSE_AUCTION_CREATED (event, auctionID): records the held posting (a posting made in Blizzard's own window is not
-- held here). The confirmed auction keeps its estimated deposit for this session, so its cancellation can show it.
local function OnAuctionCreated(_, auctionID)
	local posted = pendingPost
	pendingPost = nil
	if not posted then
		return
	end
	if posted.heldAt and Now() - posted.heldAt > POST_HOLD_MAX_SEC then
		Agio.Log("warn", LOG, "post.unrecorded", "Held posting too old for this confirmation, not recorded", {
			reason = "stale", itemKey = posted.itemKey, qty = posted.qty,
		})
		return
	end
	local id = tonumber(auctionID)
	-- Only a deposit the client calculated is known; the placeholder of a failed calculation is never shown.
	if id and posted.depositExact == true and type(posted.deposit) == "number" and posted.deposit > 0 then
		knownDeposits[id] = { deposit = posted.deposit, qty = tonumber(posted.qty) }
	end
	Agio.Events.Emit(Agio.Contracts.EVENTS.AH_AUCTION_POSTED, posted)
	Agio.Log("info", LOG, "post.recorded", "Posting confirmed by the server", {
		itemKey = posted.itemKey,
		qty = posted.qty,
		deposit = posted.deposit,
	})
end

-- AUCTION_CANCELED with the auction id: records the held cancellation only when it is the one sent.
local function OnAuctionCanceled(auctionID)
	local id = tonumber(auctionID)
	if id then
		knownDeposits[id] = nil
	end
	local waiting = pendingCancel
	if not waiting or tonumber(auctionID) ~= tonumber(waiting.auctionID) then
		return
	end
	pendingCancel = nil
	Agio.Events.Emit(Agio.Contracts.EVENTS.AH_AUCTION_CANCELLED, waiting)
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_AUCTION_CREATED", OnAuctionCreated)
	Agio.Events.RegisterWoWEvent("AUCTION_CANCELED", function(_, auctionID)
		OnAuctionCanceled(auctionID)
	end)
	-- A game error ends the request named by the gate's kind (AuctionBuyService emits AH_REQUEST_FAILED with it): only the
	-- posting or the cancellation that was in flight is dropped, never one waiting for an unrelated error.
	Agio.Events.On("AH_REQUEST_FAILED", function(kind)
		if kind == "post" then
			PostLedger.DropHeldPost("game_error")
		elseif kind == "cancel" and pendingCancel then
			Agio.Log("warn", LOG, "auction.cancel_unrecorded", "Cancellation not confirmed by the server, not recorded", {
				reason = "game_error", auctionID = pendingCancel.auctionID,
			})
			pendingCancel = nil
		end
	end)
end

if Agio.Events and Agio.Events.On then
	Agio.Events.On("AH_BUSY_TIMEOUT", function()
		if pendingCancel then
			Agio.Log("warn", LOG, "auction.cancel_unrecorded", "Cancellation not confirmed by the server, not recorded", {
				reason = "timeout", auctionID = pendingCancel.auctionID,
			})
			pendingCancel = nil
		end
		if pendingPost then
			Agio.Log("info", LOG, "post.held_past_busy", "Posting still held after the busy timeout: a late confirmation records it", {
				itemKey = pendingPost.itemKey, qty = pendingPost.qty,
			})
		end
	end)
end
