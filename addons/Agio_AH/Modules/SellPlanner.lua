-- Pure rules of the Sell tab: how many units one posting carries, the default quantity of a selected bag item and the
-- row that is selected after a posting. No frame or WoW API dependencies. (The view extraction of the Sell tab adds
-- its hidden-items and pending-post rules here.)
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local BV = Agio.MODULES.BuyValidation

---@class TWSellPlanner
local SellPlanner = {}
Agio.MODULES.SellPlanner = SellPlanner

--- Largest quantity one posting of `item` may carry: what the client allows for its bag slot (Agio.AH.Post.AvailableCap). The
--- fallback is `Agio.AH.Post.MAX_POST_QTY`, used only when the client does not report the count; 500 if that is not set.
---@param item table|nil { bag, slot } of the bag item (nil: the fallback)
---@return integer
function SellPlanner.MaxPostQty(item)
	local live = nil
	if type(item) == "table" then
		live = Agio.AH.Post.AvailableCap(item.bag, item.slot)
	end
	if live then
		return math.max(1, live)
	end
	local cap = tonumber(Agio.AH.Post.MAX_POST_QTY)
	if not cap or cap < 1 then
		return 500
	end
	return math.floor(cap)
end

--- Default quantity of one posting when a bag item is selected in the Sell tab: the maximum the item allows in one
--- posting (see `ClampPostQty`). A non-stackable item posts one piece. Every selection opens on this maximum; the Sell
--- view does not remember an earlier typed value.
---@param item table|nil
---@return integer
function SellPlanner.PostDefaultQty(item)
	return SellPlanner.ClampPostQty(item, math.huge)
end

--- Quantity that one posting of `item` actually carries for the typed value `typed`:
--- - a non-stackable item always posts one piece;
--- - otherwise the typed value, whole units, at least 1, never more than the bag holds nor `MaxPostQty(item)`;
--- - an item auction (`isCommodity == false`) with a known `slotQty` also stops at that slot's stack, because PostItem
---   only takes the item at that slot.
--- The Sell view posts exactly this value and shows it in the box.
---@param item table|nil
---@param typed number|nil
---@return integer
function SellPlanner.ClampPostQty(item, typed)
	if type(item) ~= "table" then
		return 1
	end
	if BV.IsNonStackable(item) then
		return 1
	end
	local n = tonumber(typed) or 1
	if n ~= n then
		n = 1
	end
	n = math.max(1, math.floor(n))
	local bag = math.max(1, math.floor(tonumber(item.bagQty) or 1))
	n = math.min(n, bag, SellPlanner.MaxPostQty(item))
	local slotQty = tonumber(item.slotQty)
	if item.isCommodity == false and slotQty then
		n = math.min(n, math.max(1, math.floor(slotQty)))
	end
	return n
end

--- Row of the refreshed Sell list that becomes selected after a posting or when the selected item leaves the list. `list`
--- is the refreshed list, `postedKey` the key of the selected (posted) item and `postedIndex` its row before. While the
--- item is still listed (units left in the bags) it keeps its row. Once it is gone, the row now at the same position is
--- selected, the last row when that position is past the end. Returns nil for an empty list.
---@param list table[]
---@param postedKey string|nil
---@param postedIndex number|nil
---@return integer|nil
function SellPlanner.NextSellIndex(list, postedKey, postedIndex)
	local n = #list
	if n == 0 then
		return nil
	end
	for i = 1, n do
		if list[i].key == postedKey then
			return i
		end
	end
	local at = math.floor(tonumber(postedIndex) or 1)
	return math.min(math.max(1, at), n)
end

--- Whether the NPC pays more for this bag item than the auction would net. The Sell view sets the mark when it builds
--- its list (`npcPaysMore`); an unmarked or unknown item is not an NPC item.
---@param item table|nil
---@return boolean
function SellPlanner.NpcMarked(item)
	return type(item) == "table" and item.npcPaysMore == true
end

--- Stable partition of the sell list: unmarked items first, NPC-marked items last, preserving the order within each
--- group (their place in the current sort). The input list is not changed. A new list is returned.
---@param list table[]|nil
---@return table[]
function SellPlanner.MarkedLast(list)
	local items = type(list) == "table" and list or {}
	local out = {}
	for i = 1, #items do
		if not items[i].bagLocked and not SellPlanner.NpcMarked(items[i]) then
			out[#out + 1] = items[i]
		end
	end
	for i = 1, #items do
		if not items[i].bagLocked and SellPlanner.NpcMarked(items[i]) then
			out[#out + 1] = items[i]
		end
	end
	for i = 1, #items do
		if items[i].bagLocked then
			out[#out + 1] = items[i]
		end
	end
	return out
end

--- The row an automatic selection lands on, from its first choice `index` (see NextSellIndex). That row when it is not
--- marked; otherwise the next unmarked row after it, else the nearest unmarked row before it. A marked row is returned
--- only when every row is marked. nil for an empty list or a nil index.
---@param list table[]
---@param index number|nil
---@return integer|nil
function SellPlanner.SkipNpcMarked(list, index)
	local n = #list
	if n == 0 or index == nil then
		return nil
	end
	local at = math.min(math.max(1, math.floor(tonumber(index) or 1)), n)
	if not list[at].bagLocked and not SellPlanner.NpcMarked(list[at]) then
		return at
	end
	for i = at + 1, n do
		if not list[i].bagLocked and not SellPlanner.NpcMarked(list[i]) then
			return i
		end
	end
	for i = at - 1, 1, -1 do
		if not list[i].bagLocked and not SellPlanner.NpcMarked(list[i]) then
			return i
		end
	end
	for i = at, n do
		if not list[i].bagLocked then
			return i
		end
	end
	for i = at - 1, 1, -1 do
		if not list[i].bagLocked then
			return i
		end
	end
	return nil
end

-- The recommended price (#245, design/prototype/windows/ah-sell.js recommend()). Integer copper throughout. The limits are
-- percentages of the market price M, compared with integer arithmetic so no rounding can move a tie.
SellPlanner.SILVER = 100
--- An offer under this share of M (90 %) means it is better to wait: the cheapest offer is too far below the market.
SellPlanner.REC_NEAR_PCT = 90
--- Never recommend over this share of M (99 %), rounded down to the silver.
SellPlanner.REC_TOP_PCT = 99
--- Offers up to this share of M (150 %) are the ones the recommended price can undercut (the stack with most units).
SellPlanner.REC_WALL_PCT = 150

--- Rounds a copper amount down to whole silver (the price rounding of the Sell view).
---@param copper number
---@return integer
function SellPlanner.FloorSilver(copper)
	local v = math.floor(tonumber(copper) or 0)
	if v <= 0 then
		return 0
	end
	return v - (v % SellPlanner.SILVER)
end

--- The recommended unit price of an item (the rule of the prototype, #245). `market` is the market price M (copper, nil or 0
--- when unknown), `offers` the competition, one row per lot with `unitPrice` (or `price`), `qty` and `isMine`; the player's
--- own lots never count, nor a lot without a price. `vendorPaysMore` is true when the NPC pays more than the auction would
--- net. Returns one of:
--- - { kind = "none" }: no market price, so no recommendation;
--- - { kind = "wait", reference = L, cause = "vendor" | "cheapest" }: better not to post now. `reference` is the cheapest
---   other offer L (nil without offers), where the price box opens;
--- - { kind = "price", price, cause, wall, wallQty }: the price to post at. `cause` is "nobody" (no other offer: 99 % of M),
---   "same" (L from 90 % to 100 % of M: L itself), "under_market" (L at or under M but over 99 % of M: 99 % of M), "wall"
--- (L over M: one silver below the price of the lot with the most units among the lots up to 150 % of M; `wall` is that
--- offer, `wallQty` its units; the first cheapest one wins a tie) or "all_dearer" (no lot up to 150 % of M: 150 % of M).
---@param market number|nil
---@param offers table[]|nil
---@param vendorPaysMore boolean|nil
---@return table
function SellPlanner.RecommendPrice(market, offers, vendorPaysMore)
	local m = math.floor(tonumber(market) or 0)
	if m <= 0 then
		return { kind = "none" }
	end
	local list = {}
	local items = type(offers) == "table" and offers or {}
	for i = 1, #items do
		local o = items[i]
		local price = math.floor(tonumber(o.unitPrice) or tonumber(o.price) or 0)
		if o.isMine ~= true and price > 0 then
			list[#list + 1] = { price = price, qty = math.max(1, math.floor(tonumber(o.qty) or 1)), offer = o, order = i }
		end
	end
	table.sort(list, function(a, b)
		if a.price ~= b.price then
			return a.price < b.price
		end
		return a.order < b.order
	end)
	local cheapest = list[1] and list[1].price or nil
	if vendorPaysMore == true then
		return { kind = "wait", reference = cheapest, cause = "vendor" }
	end
	local top = SellPlanner.FloorSilver(m * SellPlanner.REC_TOP_PCT / 100)
	if #list == 0 then
		return SellPlanner.Positive({ kind = "price", price = top, cause = "nobody" })
	end
	local low = cheapest
	if low * 100 < m * SellPlanner.REC_NEAR_PCT then
		return { kind = "wait", reference = low, cause = "cheapest" }
	end
	if low <= m then
		if low <= top then
			return SellPlanner.Positive({ kind = "price", price = low, cause = "same" })
		end
		return SellPlanner.Positive({ kind = "price", price = top, cause = "under_market" })
	end
	local wall = nil
	for i = 1, #list do
		local e = list[i]
		if e.price * 100 <= m * SellPlanner.REC_WALL_PCT then
			if not wall or e.qty > wall.qty then
				wall = e
			end
		end
	end
	if not wall then
		return SellPlanner.Positive({ kind = "price", price = SellPlanner.FloorSilver(m * SellPlanner.REC_WALL_PCT / 100), cause = "all_dearer" })
	end
	return SellPlanner.Positive({
		kind = "price", price = wall.price - SellPlanner.SILVER, cause = "wall", wall = wall.offer, wallQty = wall.qty,
	})
end

--- A recommendation that posts nothing (a price under one copper) is no recommendation.
---@param rec table
---@return table
function SellPlanner.Positive(rec)
	if rec.kind == "price" and (rec.price or 0) < 1 then
		return { kind = "none" }
	end
	return rec
end

--- Where the player's own price line ("Tu precio") lands in the competition list: before the first offer at its price or
--- over it (the last one in at a price sells first, so an equal price goes above the others). `offers` are the lots in
--- their list order (cheapest first); `unit` the price box. Returns the list position of the line (1 to #offers + 1), or nil
--- when there is no line: no price, or no offers.
---@param offers table[]|nil
---@param unit number|nil
---@return integer|nil
function SellPlanner.HereIndex(offers, unit)
	local pc = math.floor(tonumber(unit) or 0)
	local items = type(offers) == "table" and offers or {}
	if pc <= 0 or #items == 0 then
		return nil
	end
	for i = 1, #items do
		local o = items[i]
		local price = math.floor(tonumber(o.unitPrice) or tonumber(o.price) or 0)
		if price >= pc then
			return i
		end
	end
	return #items + 1
end

--- The competition list is drawn with the line as one more row: this maps a row of the drawn list to the offer it shows
--- (nil for the line itself). `hereAt` is HereIndex's result (nil: no line).
---@param hereAt integer|nil
---@param row integer
---@return integer|nil offerIndex
function SellPlanner.OfferRowAt(hereAt, row)
	if hereAt == nil then
		return row
	end
	if row == hereAt then
		return nil
	end
	if row > hereAt then
		return row - 1
	end
	return row
end

--- The line shows only while the competition list keeps its price order (the prototype shows it with the price sort, or with
--- none). `sortKey` nil or "price" with `descending` not true keeps it; any other column sort removes it.
---@param sortKey string|nil
---@param descending boolean|nil
---@return boolean
function SellPlanner.ShowsHereLine(sortKey, descending)
	if sortKey == nil or sortKey == "" then
		return true
	end
	return sortKey == "price" and descending ~= true
end

return SellPlanner
