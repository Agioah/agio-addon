-- Agio.AH.Post: posting from the bags and cancelling the player's own auctions. The one door of each action, which is the
-- only thing the Auction House UI calls (tests/source_guard.lua enforces it):
--   Post.Submit(request)   posts from the bags: a fresh bag read, the units clamped, then PostFromBag.
--   Post.Confirm()         the Confirmar click of a posting the client holds: re-reads the bag slot first.
--   Post.Dismiss()         drops the posting the client holds (the Cancel of its confirmation, R, the window closing).
--   Post.Cancel(request)   cancels one of the player's own auctions: one click, or the Ask Mode confirmation first.
-- Client calls go through Agio.AH.Api, and bag reads too (Api.GetContainerItemInfo). Every request passes Agio.AH.Gate.
-- A posting the client holds for the player's confirmation waits in `pending`. A waiting posting does not hold the gate:
-- buy, search and refresh go on meanwhile; its confirmation is a gated request of its own, and a second posting replaces it.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Api = Agio.AH.Api
local Gate = Agio.AH.Gate
local PostLedger = Agio.AH.PostLedger
local Refusal = Agio.Enums.PostRefusal

---@class TWAHPost
local Post = {}
Agio.AH.Post = Post

local LOG = "ah.post"
local OWN_ADDONS = { Agio = true, Agio_AH = true }
local pendingCancelID = nil -- auctionID of the cancellation currently holding the busy lock
local pendingPost = nil -- the posting whose client call is in flight (until confirmed, failed or blocked)

--- Fallback cap of one posting, used only when the client does not report what it allows (Api.GetAvailablePostCount is
--- missing). The live count of the client is the limit: a posting above it is clamped, never split into several
--- messages. (Once 1000 units in one message disconnected the player; the client's own count is what decides now.)
Post.MAX_POST_QTY = 500

--- Result of PostFromBag when the client holds the posting for the player's confirmation: nothing was posted yet.
Post.NEEDS_CONFIRMATION = "needs_confirmation"

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ahcancel", {
		title = { es = "Cancelar subasta", en = "Cancel auction" },
		message = {
			es = "Se cancelará la subasta de %s (%s uds.). Confirma para cancelarla.",
			en = "The auction of %s (%s units) will be cancelled. Confirm to cancel it.",
		},
		-- Only when Agio knows the deposit of the auction (it posted it in this session): the client does not refund it.
		deposit = { es = "Perderás el depósito: %s", en = "You will lose the deposit: %s" },
		cancel_keep = { es = "No cancelar", en = "Keep auction" },
	})
end

--- Shows one refusal key of the `ahnotice` namespace as a toast (Kit.ShowRefusal).
---@param key string
---@param ... any
local function ShowRefusalKey(key, ...)
	if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
		Agio.Kit.ShowRefusal(key, ...)
	end
end

-- GetTime() when the last posting was sent: the confirmation logs how long the server took.
local postSentAt = nil

-- The posting the client holds until the player confirms it (one at a time). Its arguments are the ones the client
-- was called with, so Post.Confirm sends the same call.
local pending = nil

-- The window's modals (set by Post.SetPresenter): ConfirmPrompt and CloseConfirm, the same ones the purchase flow uses.
local presenter = nil
-- The Ask Mode cancellation the player has not answered yet: { handle, request }. One at a time.
local askModal = nil

-- The popups of the client that a posting can open: Agio hides Blizzard's frame, so their Accept would do nothing.
local POST_POPUPS = { "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_POST_ERROR" }

local function NowSeconds()
	return Api.Now() or 0
end

---@param itemID number|nil
---@return number|nil
local function MaxStackFor(itemID)
	local info = Agio.ItemInfo
	if info and type(info.Resolve) == "function" then
		return info.Resolve(itemID)
	end
	return nil
end

--- Whole units in [1, cap]. Anything that is not a number (or is NaN) posts one unit.
---@param value any
---@param cap number|nil
---@return integer
function Post.ClampPostUnits(value, cap)
	local n = tonumber(value) or 1
	if n ~= n then
		n = 1
	end
	n = math.max(1, math.floor(n))
	if cap and n > cap then
		n = cap
	end
	return n
end

--- The most units the client allows in one posting of the bag slot (Api.GetAvailablePostCount). nil when the client does not
--- report it: callers then use the fallback cap, Post.MAX_POST_QTY.
---@param bag number|nil
---@param slot number|nil
---@return number|nil
function Post.AvailableCap(bag, slot)
	if bag == nil or slot == nil or not Api.IsAvailable() then
		return nil
	end
	local loc = Api.ItemLocationFromBagSlot(bag, slot)
	if not loc then
		return nil
	end
	return Api.GetAvailablePostCount(loc)
end

--- A commodity's unit price is whole silver: the client drops a copper part silently and the posting fails without a
--- message. Rounds up to the next multiple of 100 copper, never below 100.
---@param copper number
---@return number copper whole silver
function Post.RoundCommodityPrice(copper)
	local n = tonumber(copper) or 0
	if n ~= n then
		n = 0
	end
	local rounded = math.ceil(n / 100) * 100
	if rounded < 100 then
		rounded = 100
	end
	return rounded
end

---@param itemLocation table|nil
---@param isCommodity boolean
---@param itemID number
---@param durationHours number
---@param qty number
---@return number copper deposit (100 when the client cannot tell)
---@return boolean known true when the client calculated the deposit
function Post.CalculateDeposit(itemLocation, isCommodity, itemID, durationHours, qty)
	local durIdx = Api.DurationToIndex(durationHours)
	if isCommodity then
		local dep = Api.CalculateCommodityDeposit(itemID, durIdx, qty)
		if dep then return dep, true end
	elseif itemLocation then
		local dep = Api.CalculateItemDeposit(itemLocation, durIdx, qty)
		if dep then return dep, true end
	end
	-- A placeholder when the client cannot calculate it: never shown to the player as a known deposit.
	return 100, false
end

--- Scans the bags for auctionable items (backpack, bags and the reagent bag).
---@return table[] entries one per item key: { id, key, itemKey, bag, slot, name, quality, icon, bagQty, slotQty, isCommodity, maxStack, link, offers }
function Post.ScanSellableBags()
	if not Api.CanReadBags() then
		return {}
	end
	local byKey = {}
	local order = {}
	local commodityStatus = Api.CommodityStatusValue()

	for bag = 0, Api.LastBagIndex() do
		for slot = 1, Api.GetContainerNumSlots(bag) do
			local info = Api.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isBound and not info.isLocked then
				local loc = Api.ItemLocationFromBagSlot(bag, slot)
				local valid = true
				if Api.Has("IsSellItemValid") then
					valid = Api.IsSellItemValid(loc)
				end
				if valid then
					local itemKey = Api.MakeItemKey(info.itemID)
					local keyStr = Api.KeyString(itemKey)
					local existing = byKey[keyStr]
					if existing then
						existing.bagQty = existing.bagQty + (tonumber(info.stackCount) or 1)
					else
						local name = info.itemName
						local quality = info.quality or 1
						if not name or name == "" then
							local n, q = Api.GetItemNameQuality(info.hyperlink or info.itemID)
							if n then
								name = n
								quality = q or quality
							end
						end
						local isComm = false
						if Api.Has("GetItemCommodityStatus") then
							isComm = Api.GetItemCommodityStatus(loc) == commodityStatus
						end
						local entry = {
							id = info.itemID,
							key = keyStr,
							itemKey = itemKey,
							bag = bag,
							slot = slot,
							name = name or ("Item #" .. tostring(info.itemID)),
							quality = quality,
							icon = info.iconFileID or "Interface\\Icons\\INV_Misc_QuestionMark",
							bagQty = tonumber(info.stackCount) or 1,
							-- The stack at the first slot found: a non-commodity posting takes only this slot.
							slotQty = tonumber(info.stackCount) or 1,
							isCommodity = isComm,
							maxStack = MaxStackFor(info.itemID),
							link = info.hyperlink or Api.GetItemLink(info.itemID),
							offers = {},
						}
						byKey[keyStr] = entry
						order[#order + 1] = entry
					end
				end
			end
		end
	end
	table.sort(order, function(a, b) return a.name < b.name end)
	return order
end

--- The current bag entry of an item, read from a fresh scan at the moment of posting. Returns nil (and logs) when the
--- item has no stack left in the bags.
---@param key string the item key of the Sell list (Api.KeyString)
---@return table|nil entry the scanned entry (bag, slot, bagQty, slotQty, isCommodity, ...)
function Post.FindSellableBag(key)
	local started = NowSeconds()
	local scanned = Post.ScanSellableBags()
	for i = 1, #scanned do
		if scanned[i].key == key then
			Agio.Log("debug", LOG, "bag.resolved", "Item resolved in the bags for posting",
				{ key = key, bag = scanned[i].bag, slot = scanned[i].slot, bagQty = scanned[i].bagQty,
					duration = NowSeconds() - started })
			return scanned[i]
		end
	end
	Agio.Log("warn", LOG, "bag.item_gone", "Item is no longer in the bags",
		{ key = key, scanned = #scanned, duration = NowSeconds() - started })
	return nil
end

--- Hides the client's posting popups. Agio hides Blizzard's frame, so an Accept in these popups would do nothing. Hidden
--- now and once more on the next frame: the client may open the popup right after its event.
local function HidePostPopups()
	for i = 1, #POST_POPUPS do
		Api.HideStaticPopup(POST_POPUPS[i])
	end
end

local function HidePostPopupsSoon()
	HidePostPopups()
	Api.After(0, HidePostPopups)
end

--- Records a posting the client accepted: held by Agio.AH.PostLedger until the server confirms it. The deposit is the
--- estimate made when it was posted (the client does not report the charged one).
---@param p table the posting (see PostFromBag)
local function Record(p)
	postSentAt = NowSeconds()
	if p.itemID > 0 then
		PostLedger.HoldPost({ itemKey = "i:" .. tostring(p.itemID), name = p.itemName, qty = p.qty, unitPrice = p.unitPrice, deposit = p.deposit,
			depositExact = p.depositExact })
	else
		Agio.Log("warn", LOG, "post.unkeyed", "Posting sent for an item without an id: it will not be recorded", { qty = p.qty })
	end
end

--- Drops the posting the client holds for the player's confirmation: nothing is posted, nothing is recorded, and the gate is
--- not touched (a waiting posting never holds it). The window closes its confirmation modal on AH_POST_CANCELLED.
---@param reason string why it is dropped ("cancelled", "replaced", "ah_closed")
---@return boolean dropped false when no posting was waiting
local function DropHeldPosting(reason)
	local p = pending
	if not p then
		return false
	end
	pending = nil
	Agio.Log("info", LOG, "post.cancelled", "Posting dropped before confirmation: nothing was posted", {
		reason = reason, qty = p.qty, unitPrice = p.unitPrice, isCommodity = p.isCommodity,
	})
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_POST_CANCELLED", reason)
	end
	return true
end

--- Logs one client call of a posting with its exact arguments and takes its outcome. A refusal releases the gate; a posting
--- the client holds for confirmation waits in `pending` and leaves the gate free; an accepted posting waits for
--- AUCTION_HOUSE_AUCTION_CREATED.
---@param call string "PostCommodity" | "PostItem"
---@param p table the posting (see PostFromBag)
---@param ok boolean the call went through
---@param needs boolean the client holds the posting for the player's confirmation
---@return boolean ok
---@return string|nil refusal Post.NEEDS_CONFIRMATION when the client holds it
local function Settle(call, p, ok, needs)
	Agio.Log("info", LOG, "post.attempt", "Posting call answered by the client", {
		call = call,
		qty = p.qty, qtyType = type(p.qty),
		unitPrice = p.unitPrice, unitPriceType = type(p.unitPrice),
		durIdx = p.durIdx, durIdxType = type(p.durIdx),
		duration = p.durationHours,
		isCommodity = p.isCommodity,
		availablePostCount = p.availablePostCount, availablePostCountType = type(p.availablePostCount),
		ok = ok,
		needsConfirmation = needs, needsConfirmationType = type(needs),
	})
	if not ok then
		pendingPost = nil
		Gate.SetBusy(false)
		Agio.Log("warn", LOG, "post.failed", "The client call failed; nothing was posted", {
			reason = p.isCommodity and "commodity_failed" or "item_failed", qty = p.qty, call = call,
		})
		return false
	end
	if needs then
		pendingPost = nil
		pending = p
		-- Nothing is in flight: the client waits for the player's click. The gate is free for buy, search and refresh.
		Gate.SetBusy(false)
		Agio.Log("info", LOG, "post.confirm_needed", "The client holds the posting for the player's confirmation: nothing posted yet", {
			call = call, qty = p.qty, unitPrice = p.unitPrice,
		})
		return false, Post.NEEDS_CONFIRMATION
	end
	Record(p)
	if p.isCommodity then
		Agio.Log("info", LOG, "post.commodity", "PostCommodity sent", { qty = p.qty, unitPrice = p.unitPrice, dur = p.durationHours })
	else
		Agio.Log("info", LOG, "post.item", "PostItem sent", { qty = p.qty, unitPrice = p.unitPrice, dur = p.durationHours })
	end
	return true
end

--- Posts an item or a commodity with the exact price (no automatic undercut). A commodity's unit price is rounded up to
--- whole silver first. When the client holds the posting for the player's confirmation, nothing is posted yet: the result is
--- false, Post.NEEDS_CONFIRMATION, and the player accepts it with Post.Confirm or drops it with Post.Dismiss.
---@param bag number
---@param slot number
---@param durationHours number
---@param qty number
---@param unitPrice number copper
---@param context table|nil { trigger = "click"|"other", clickAt = GetTime() of the physical click that started it }.
--- Only logged (post.context): the diagnostics of a posting the client refuses.
---@return boolean ok
---@return TWPurchaseRefusal|string|nil refusal THROTTLED | BUSY when the gate refused, Post.NEEDS_CONFIRMATION when the client holds it
function Post.PostFromBag(bag, slot, durationHours, qty, unitPrice, context)
	-- One request at a time, and never while the message system is throttled (see Gate.CanSend). A posting in flight holds
	-- the gate busy; a posting waiting for its confirmation does not.
	local gateOk, refusal = Gate.CanSend("post")
	if not gateOk then
		return false, refusal
	end
	if not Api.IsAvailable() or not Api.CanLocateBagItems() then
		Agio.Log("warn", LOG, "post.unavailable", "Posting refused: the auction API is not available", { reason = "no_api" })
		return false
	end
	local loc = Api.ItemLocationFromBagSlot(bag, slot)
	if not loc then
		Agio.Log("warn", LOG, "post.unavailable", "Posting refused: no item location for the slot",
			{ reason = "no_location", bag = bag, slot = slot })
		return false
	end
	local durIdx = Api.DurationToIndex(durationHours)
	local status = nil
	if Api.Has("GetItemCommodityStatus") then
		status = Api.GetItemCommodityStatus(loc)
	end

	local itemID, itemName, slotStack = 0, nil, nil
	local cInfo = Api.GetContainerItemInfo(bag, slot)
	if cInfo then
		itemID = tonumber(cInfo.itemID) or 0
		itemName = cInfo.itemName
		slotStack = tonumber(cInfo.stackCount)
	end
	if cInfo and cInfo.isLocked then
		Agio.Log("warn", LOG, "post.unavailable", "Posting refused: the bag slot is locked", {
			reason = "locked", bag = bag, slot = slot,
		})
		return false, Refusal.ITEM_GONE
	end

	local isCommodity = status == Api.CommodityStatusValue() and Api.Has("PostCommodity")
	-- The state the posting starts in: the client's throttle, a request in flight, a click that started it and how long ago.
	local ctx = type(context) == "table" and context or {}
	local clickAt = tonumber(ctx.clickAt)
	local now = NowSeconds()
	Agio.Log("info", LOG, "post.context", "Posting context", {
		inCombat = Api.InCombat(),
		sinceClick = clickAt and math.floor((now - clickAt) * 100 + 0.5) / 100 or nil,
		trigger = ctx.trigger or "other",
		isCommodity = isCommodity,
		throttled = not Gate.IsReadyToSend(),
		busy = Gate.IsBusy(),
	})

	-- Units this message may carry: what the client allows for this slot (the commodity total across the bags, or the item's
	-- count); the fallback cap only when the client does not say. A PostItem posting takes only the item at this slot, so it
	-- is also bounded by that stack.
	local liveCap = Api.GetAvailablePostCount(loc)
	local cap = liveCap or Post.MAX_POST_QTY
	if not isCommodity and slotStack and slotStack >= 1 then
		cap = math.min(cap, math.floor(slotStack))
	end
	if cap < 1 then
		Agio.Log("warn", LOG, "post.unavailable", "Posting refused: the client allows no units of this item here", {
			reason = "no_available", availablePostCount = liveCap, bag = bag, slot = slot,
		})
		return false
	end
	local wanted = Post.ClampPostUnits(qty, nil)
	local applied = math.min(wanted, cap)
	if applied < wanted then
		Agio.Log("warn", LOG, "post.qty.clamped", "Posting quantity clamped to the allowed units",
			{ requested = wanted, applied = applied, maxPost = cap, capSource = liveCap and "client" or "fallback",
				slotStack = slotStack, commodity = isCommodity })
	end

	-- A commodity's price is whole silver unless the client takes copper (C_AuctionHouse.SupportsCopperValues).
	local price = unitPrice
	if isCommodity and not Api.SupportsCopperValues() then
		price = Post.RoundCommodityPrice(unitPrice)
		if price ~= unitPrice then
			Agio.Log("info", LOG, "post.price.rounded", "Commodity unit price rounded up to whole silver", {
				requested = unitPrice, applied = price,
			})
		end
	end
	-- Last defence: a price above the copper limit (or not a number) never reaches the posting call.
	if type(price) ~= "number" or price > Agio.Money.MAX_COPPER then
		Agio.Log("warn", LOG, "post.price.invalid", "Posting refused: the unit price is above the copper limit", {
			unitPrice = price, limit = Agio.Money.MAX_COPPER,
		})
		return false
	end

	-- This posting replaces one still waiting for the player's confirmation: the waiting one is cancelled now, once the new
	-- one passed every check (its modal closes on AH_POST_CANCELLED). A refused posting leaves it waiting.
	DropHeldPosting("replaced")
	local posting = {
		isCommodity = isCommodity, loc = loc, durIdx = durIdx, durationHours = durationHours,
		qty = applied, unitPrice = price, itemID = itemID, itemName = itemName, availablePostCount = liveCap,
		-- The slot and the item the posting names: the confirmation re-reads them before it is sent.
		bag = bag, slot = slot, link = cInfo and cInfo.hyperlink or nil,
	}
	if isCommodity then
		posting.deposit, posting.depositExact = Post.CalculateDeposit(loc, true, itemID, durationHours, applied)
		pendingPost = posting
		Gate.SetBusy(true, "post")
		local ok, needs = Api.PostCommodity(loc, durIdx, applied, price)
		if pendingPost ~= posting then
			return false, Refusal.POST_BLOCKED
		end
		return Settle("PostCommodity", posting, ok, needs)
	end

	if Api.Has("PostItem") then
		posting.deposit, posting.depositExact = Post.CalculateDeposit(loc, false, itemID, durationHours, applied)
		pendingPost = posting
		Gate.SetBusy(true, "post")
		local ok, needs = Api.PostItem(loc, durIdx, applied, price)
		if pendingPost ~= posting then
			return false, Refusal.POST_BLOCKED
		end
		return Settle("PostItem", posting, ok, needs)
	end
	Agio.Log("warn", LOG, "post.unavailable", "Posting refused: no posting function in the client", { reason = "no_post_method" })
	return false
end

--- The one entry of a posting from the Sell tab: the UI posts only through it. It reads the bag at this moment (a posting
--- never trusts the slot kept when a row was selected), clamps the units to the bag and the client's cap (SellPlanner),
--- then posts with PostFromBag.
--- request = {
---   key            the item key of the Sell list (Api.KeyString)
---   qty            the units asked for (clamped here)
---   durationHours  the auction duration in hours
---   unitPrice      copper per unit
---   context        { trigger = "click", clickAt = GetTime() } for the logs
--- }
---@return boolean ok
---@return string|nil reason Refusal.ITEM_GONE when the item is no longer in the bags, or PostFromBag's refusal: the gate's
--- (THROTTLED, BUSY) or Post.NEEDS_CONFIRMATION when the client holds the posting for the player
---@return integer|nil applied the units the posting carries (nil when the item is gone)
function Post.Submit(request)
	local r = type(request) == "table" and request or {}
	local current = Post.FindSellableBag(r.key)
	if not current then
		return false, Refusal.ITEM_GONE, nil
	end
	local applied = Agio.MODULES.SellPlanner.ClampPostQty(current, r.qty)
	Agio.Log("info", LOG, "post.start", "Posting started", {
		key = r.key, qty = applied, unitPrice = r.unitPrice, durationHours = r.durationHours,
	})
	local ok, reason = Post.PostFromBag(current.bag, current.slot, r.durationHours, applied, r.unitPrice, r.context)
	if not ok and reason ~= Post.NEEDS_CONFIRMATION then
		Agio.Log("warn", LOG, "post.rejected", "The posting was not sent", {
			key = r.key, qty = applied, bag = current.bag, slot = current.slot, reason = reason,
		})
	end
	return ok, reason, applied
end

--- What the player is asked to confirm: the posting the client holds, nil when none.
---@return table|nil { name, qty, unitPrice, durationHours, isCommodity }
function Post.GetPending()
	local p = pending
	if not p then
		return nil
	end
	return { name = p.itemName, qty = p.qty, unitPrice = p.unitPrice, durationHours = p.durationHours, isCommodity = p.isCommodity }
end

--- Reads the bag slot of a held posting again (reads only: no client posting call). The item there must be the one posted, and
--- the client must still allow the units posted (the commodity total across the bags, or the slot's stack for an item).
---@param p table the held posting
---@return boolean stillThere
---@return string|nil detail "empty" | "other_item" | "fewer_units" when it is not
---@return table|nil info the live container info of the slot
local function HeldStillInSlot(p)
	local info = Api.GetContainerItemInfo(p.bag, p.slot)
	if not info then
		return false, "empty", nil
	end
	if tonumber(info.itemID) ~= p.itemID then
		return false, "other_item", info
	end
	if p.link and info.hyperlink and info.hyperlink ~= p.link then
		return false, "other_item", info
	end
	if info.isLocked then
		return false, "locked", info
	end
	local have = tonumber(info.stackCount) or 0
	if p.isCommodity then
		local loc = Api.ItemLocationFromBagSlot(p.bag, p.slot)
		have = (loc and Api.GetAvailablePostCount(loc)) or have
	end
	if have < p.qty then
		return false, "fewer_units", info
	end
	return true, nil, info
end

--- The player clicked Confirmar: the bag slot is read again first. When it no longer holds the item posted, or fewer units, the
--- held posting is dropped (nothing is sent, nothing is recorded, AH_POST_CANCELLED) and the player sees one toast. Otherwise the
--- posting goes out with the same arguments, and is recorded like any posting (the ledger holds it until
--- AUCTION_HOUSE_AUCTION_CREATED). It must run from that click: the client protects the call.
---@return boolean ok
---@return string|nil reason "no_pending" | "confirm_failed" | Refusal.SLOT_CHANGED | the gate's refusal (BUSY, THROTTLED) when the
--- confirmation is refused for now: the posting keeps waiting, and the player clicks Confirmar again.
function Post.Confirm()
	local p = pending
	if not p then
		Agio.Log("warn", LOG, "post.confirm_none", "Confirmation asked with no posting waiting", { reason = "no_pending" })
		return false, "no_pending"
	end
	-- The confirmation is a gated request like any other: a purchase in flight or the client's throttle refuses it now.
	local gateOk, refusal = Gate.CanSend("post")
	if not gateOk then
		Agio.Log("warn", LOG, "post.confirm_refused", "Confirmation refused by the gate: the posting keeps waiting", {
			reason = refusal, qty = p.qty, isCommodity = p.isCommodity,
		})
		return false, refusal
	end
	local stillThere, detail, live = HeldStillInSlot(p)
	if not stillThere then
		DropHeldPosting("slot_changed")
		local refusal = (detail == "fewer_units") and Refusal.POST_FEWER_UNITS or Refusal.SLOT_CHANGED
		Agio.Log("warn", LOG, "post.slot_changed", "The bag slot no longer holds the posted item: the posting is dropped, nothing was sent", {
			reason = detail, bag = p.bag, slot = p.slot, qty = p.qty, isCommodity = p.isCommodity,
			itemID = p.itemID, liveItemID = live and tonumber(live.itemID) or nil, liveStack = live and tonumber(live.stackCount) or nil,
		})
		ShowRefusalKey(refusal)
		return false, refusal
	end
	-- The posting leaves the pending state first: a second click finds nothing to confirm.
	pending = nil
	pendingPost = p
	Gate.SetBusy(true, "post")
	local call = p.isCommodity and "ConfirmPostCommodity" or "ConfirmPostItem"
	local ok
	if p.isCommodity then
		ok = Api.ConfirmPostCommodity(p.loc, p.durIdx, p.qty, p.unitPrice)
	else
		ok = Api.ConfirmPostItem(p.loc, p.durIdx, p.qty, p.unitPrice)
	end
	if pendingPost ~= p then
		return false, Refusal.POST_BLOCKED
	end
	Agio.Log("info", LOG, "post.confirm", "Confirmation answered by the client", {
		call = call, ok = ok,
		qty = p.qty, qtyType = type(p.qty),
		unitPrice = p.unitPrice, unitPriceType = type(p.unitPrice),
		durIdx = p.durIdx, durIdxType = type(p.durIdx),
		isCommodity = p.isCommodity,
	})
	if not ok then
		pendingPost = nil
		Gate.SetBusy(false)
		Agio.Log("warn", LOG, "post.confirm_failed", "Confirmation call failed; nothing was posted", {
			reason = "confirm_failed", qty = p.qty, isCommodity = p.isCommodity,
		})
		return false, "confirm_failed"
	end
	-- The server answers with AUCTION_HOUSE_AUCTION_CREATED, under the same timed safety timeout as any posting.
	Record(p)
	return true
end

--- Drops the posting the client holds, if any: nothing is posted and nothing is recorded (the Cancel of its confirmation, the
--- R refresh, the window closing). The gate was never held by it.
---@return boolean dropped false when no posting was waiting
function Post.Dismiss()
	return DropHeldPosting("cancelled")
end

--- Sets the window's modals (AHModals): the Ask Mode cancellation confirmation uses ConfirmPrompt and CloseConfirm.
---@param p table|nil
function Post.SetPresenter(p)
	presenter = p
end

--- Ask Mode is every mode but Quick: the same rule the purchase flow reads (BuyCoordinator, ahGoblinMode on = Quick).
---@return boolean
local function AskMode()
	local get = Agio.Config and Agio.Config.Get
	return not (type(get) == "function" and get("ahGoblinMode") == true)
end

--- The one client call of a cancellation. It runs from the Cancel door (one click outside Ask Mode) or from the click of the Ask
--- Mode confirmation, so the client accepts it. The cancellation is recorded in the accounting only when the server confirms it
--- (Agio.AH.PostLedger, on AUCTION_CANCELED with this auction id).
---@param r table the request of Post.Cancel
---@return boolean ok
---@return TWPurchaseRefusal|nil refusal THROTTLED | BUSY when the gate refused it
local function SendCancel(r)
	local auctionID = tonumber(r.auctionID)
	local gateOk, refusal = Gate.CanSend("cancel")
	if not gateOk then
		Agio.Log("warn", LOG, "auction.cancel_refused", "Cancellation refused by the gate: nothing was cancelled", {
			auctionID = auctionID, reason = refusal,
		})
		ShowRefusalKey(refusal, refusal == Agio.Enums.PurchaseRefusal.BUSY and Gate.GetBusyKind() or nil)
		return false, refusal
	end
	pendingCancelID = auctionID
	PostLedger.HoldCancel({ auctionID = auctionID, itemKey = r.itemKey, name = r.name, qty = r.qty or 1, unitPrice = r.unitPrice or 0 })
	Gate.SetBusy(true, "cancel")
	local ok = Api.CancelAuction(auctionID)
	if pendingCancelID ~= auctionID then
		return false, Refusal.CANCEL_BLOCKED
	end
	if ok then
		Agio.Log("info", LOG, "auction.cancel", "CancelAuction sent", { auctionID = auctionID, itemKey = r.itemKey, qty = r.qty })
	else
		pendingCancelID = nil
		PostLedger.DropHeldCancel("cancel_failed")
		Gate.SetBusy(false)
		Agio.Log("warn", LOG, "auction.cancel_failed", "CancelAuction call failed; nothing was cancelled", { auctionID = auctionID })
		ShowRefusalKey(Refusal.CANCEL_FAILED)
	end
	return ok, nil
end

--- Closes the Ask Mode cancellation the player has not answered: it counts as a cancel, nothing is cancelled. R closes it too
--- (the refresh stops what waits for the player).
---@param reason string
function Post.CloseCancelConfirm(reason)
	local ask = askModal
	if not ask then
		return
	end
	askModal = nil
	Agio.Log("info", LOG, "auction.cancel_closed", "Open cancellation confirmation closed: nothing was cancelled", {
		auctionID = ask.request.auctionID, reason = reason,
	})
	if presenter and type(presenter.CloseConfirm) == "function" then
		presenter.CloseConfirm(ask.handle)
	end
end

--- Cancels one of the player's own auctions. Outside Ask Mode it is one click: the cancellation is sent at once. In Ask Mode the
--- confirmation modal (the purchase's modal, AHModals.ConfirmPrompt) is shown first, and the cancellation goes out only from its
--- Confirmar click; Cancelar or closing sends nothing.
--- request = { auctionID, itemKey (accounting key "i:<id>"), name, qty, unitPrice (copper per unit) }
---@return boolean sent true when the cancellation was sent now (never in Ask Mode: it waits for the player)
---@return TWPurchaseRefusal|nil refusal THROTTLED | BUSY when the gate refused it now (outside Ask Mode)
function Post.Cancel(request)
	local r = type(request) == "table" and request or {}
	local auctionID = tonumber(r.auctionID)
	if not auctionID or not Api.Has("CancelAuction") then
		Agio.Log("warn", LOG, "auction.cancel_unavailable", "Cancellation refused: no auction id or no client cancel function", {
			auctionID = r.auctionID,
		})
		return false
	end
	if not AskMode() then
		return SendCancel(r)
	end
	local ui = presenter
	if not (ui and type(ui.ConfirmPrompt) == "function") then
		Agio.Log("error", LOG, "auction.cancel_unavailable", "Cancellation refused: the Ask Mode confirmation is not available", {
			auctionID = auctionID,
		})
		return false
	end
	local ask = { request = r }
	askModal = ask
	local message = Agio.Strings.T("ahcancel", "message", r.name or "", tostring(r.qty or 1))
	local deposit = PostLedger.GetKnownDeposit(auctionID, r.qty)
	local depositKnown = type(deposit) == "number" and deposit > 0
	if depositKnown then
		message = message .. "\n" .. Agio.Strings.T("ahcancel", "deposit", Agio.Money.Format(deposit))
	end
	Agio.Log("info", LOG, "auction.cancel_asked", "Cancellation asked in Ask Mode: the confirmation is shown", {
		auctionID = auctionID, qty = r.qty, depositKnown = depositKnown,
	})
	ask.handle = ui.ConfirmPrompt({
		severity = "warn",
		title = Agio.Strings.T("ahcancel", "title"),
		message = message,
		cancelText = Agio.Strings.T("ahcancel", "cancel_keep"),
	}, function()
		-- The modal's own click: the cancellation goes out inside it.
		if askModal == ask then
			askModal = nil
		end
		SendCancel(r)
	end, function(reason)
		if askModal == ask then
			askModal = nil
		end
		Agio.Log("info", LOG, "auction.cancel_dismissed", "Cancellation not confirmed: nothing was cancelled", {
			auctionID = auctionID, reason = reason,
		})
	end)
	return false, nil
end

if Agio.Events and Agio.Events.On then
	-- The Auction House closing, or the purchase mode changing, closes an open cancellation confirmation (as the purchase's).
	Agio.Events.On("AH_CLOSED", function()
		pendingCancelID = nil
		pendingPost = nil
		Post.CloseCancelConfirm("ah_closed")
	end)
	Agio.Events.On("AH_BUSY_TIMEOUT", function()
		pendingCancelID = nil
		pendingPost = nil
	end)
	Agio.Events.On("AH_REQUEST_FAILED", function(kind)
		if kind == "cancel" then
			pendingCancelID = nil
		elseif kind == "post" then
			pendingPost = nil
		end
	end)
	Agio.Events.On("CONFIG_CHANGED", function(key)
		if (key == "ahGoblinMode" or key == "ahAskMode") and not AskMode() then
			Post.CloseCancelConfirm("mode_changed")
		end
	end)
end

--- Handles ADDON_ACTION_BLOCKED / ADDON_ACTION_FORBIDDEN for a posting or cancellation in flight. A blocked own action
--- ends at once, frees the gate, drops the ledger hold and shows one error toast (same pattern as Buy.OnAddonActionBlocked).
---@param kind string "blocked" | "forbidden"
---@param addonName any
---@param funcName any
function Post.OnAddonActionBlocked(kind, addonName, funcName)
	if Agio.IsReloadRefusal and Agio.IsReloadRefusal(addonName, funcName) then
		return
	end
	local function Text(value)
		return (not Api.IsSecret(value) and type(value) == "string") and value or nil
	end
	local addon = Text(addonName)
	local busyKind = Gate.GetBusyKind()
	local postPending = pendingPost ~= nil or busyKind == "post"
	local cancelPending = pendingCancelID ~= nil or busyKind == "cancel"
	local lastKind, lastAgeSec = Gate.LastCall()
	if not (postPending or cancelPending) then
		return
	end
	Agio.Log("warn", LOG, "addon.action.blocked", "The client blocked a protected posting or cancel action", {
		kind = kind, addon = addon, func = Text(funcName), postPending = postPending, cancelPending = cancelPending,
		inCombat = Api.InCombat(),
		lastCallKind = lastKind, lastCallAgeSec = lastAgeSec,
	})
	if kind ~= "blocked" or not OWN_ADDONS[addon or ""] then
		return
	end
	if postPending then
		pendingPost = nil
		postSentAt = nil
		pending = nil
		PostLedger.DropHeldPost("blocked")
		if busyKind == "post" then
			Gate.SetBusy(false)
		end
		if Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("AH_POST_FAILED")
		end
		ShowRefusalKey(Refusal.POST_BLOCKED)
		return
	end
	pendingCancelID = nil
	PostLedger.DropHeldCancel("blocked")
	if busyKind == "cancel" then
		Gate.SetBusy(false)
	end
	ShowRefusalKey(Refusal.CANCEL_BLOCKED)
end

-- AUCTION_HOUSE_AUCTION_CREATED: the server confirmed a posting, so the busy flag is released (the posting itself is
-- recorded by Agio.AH.PostLedger).
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("ADDON_ACTION_FORBIDDEN", function(_, addonName, funcName)
		Post.OnAddonActionBlocked("forbidden", addonName, funcName)
	end)
	Agio.Events.RegisterWoWEvent("ADDON_ACTION_BLOCKED", function(_, addonName, funcName)
		Post.OnAddonActionBlocked("blocked", addonName, funcName)
	end)

	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_AUCTION_CREATED", function()
		local waiting = Gate.IsBusy()
		local sentAt = postSentAt
		postSentAt = nil
		pendingPost = nil
		Gate.SetBusy(false)
		Agio.Log("info", LOG, "auction.created", "Auction created confirmed by the server", {
			waiting = waiting,
			duration = (sentAt and NowSeconds() - sentAt) or nil,
		})
	end)

	-- AUCTION_CANCELED: only free the gate when a cancel request owns the busy lock (and matches its auction id).
	Agio.Events.RegisterWoWEvent("AUCTION_CANCELED", function(_, auctionID)
		if Gate.GetBusyKind() ~= "cancel" then
			return
		end
		local id = (not Api.IsSecret(auctionID)) and tonumber(auctionID) or nil
		if pendingCancelID ~= nil and id ~= nil and id ~= pendingCancelID then
			return
		end
		pendingCancelID = nil
		Gate.SetBusy(false)
	end)

	-- AUCTION_HOUSE_CLOSED: the session ends with a posting still waiting for its confirmation.
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
		DropHeldPosting("ah_closed")
	end)

	-- AUCTION_HOUSE_POST_WARNING: the client asks the player to confirm a posting. The confirmation modal is driven by the
	-- return value of PostFromBag, so this event only logs, and Blizzard's popup is hidden (its Accept would do nothing).
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_POST_WARNING", function()
		HidePostPopupsSoon()
		Agio.Log("info", LOG, "post.warning", "The client asked for a posting confirmation", { awaiting = pending ~= nil })
	end)

	-- AUCTION_HOUSE_POST_ERROR: the client refused the posting. Nothing is recorded, the gate is released and the player sees
	-- one toast (post_error). Blizzard's popup is hidden.
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_POST_ERROR", function()
		HidePostPopupsSoon()
		local held = pending
		local postBusy = Gate.GetBusyKind() == "post"
		pending = nil
		pendingPost = nil
		PostLedger.DropHeldPost("post_error")
		-- Only the posting's own busy flag is released: a posting waiting for its confirmation never held the gate.
		if postBusy then
			Gate.SetBusy(false)
		end
		Agio.Log("warn", LOG, "post.error", "The client refused the posting: nothing was recorded", {
			awaiting = held ~= nil, qty = held and held.qty or nil, isCommodity = held and held.isCommodity or nil,
			postBusy = postBusy,
		})
		if Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("AH_POST_FAILED")
		end
		if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
			Agio.Kit.ShowRefusal("post_error")
		end
	end)
end

--- Forgets the pending posting timestamp (a game error ended the request that was waiting).
function Post.ClearPostSentAt()
	postSentAt = nil
end

-- The R refresh (core, AuctionRefreshService) drops the posting waiting for its confirmation through this canceller: the
-- core never names this module. The lookup happens at call time, as the core always read Agio.AH.Post.
Agio.AH.Refresh.BindPostingCancel(function()
	Agio.AH.Post.CloseCancelConfirm("refresh")
	return Agio.AH.Post.Dismiss()
end)
