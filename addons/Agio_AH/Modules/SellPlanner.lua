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

--- Maximum number of cheapest offers of the item's variant considered for the far-below median (#221).
SellPlanner.FAR_BELOW_SAMPLE = 5
--- Minimum number of offers of the item's variant required to flag a far-below offer or step Sell up (#221).
SellPlanner.FAR_BELOW_MIN = 3

local function OfferUnit(o)
	local p = math.floor(tonumber(o.unitPrice) or tonumber(o.price) or 0)
	return p > 0 and p or 0
end

local function SameVariant(o, variant)
	return variant == nil or o.variant == nil or o.variant == variant
end

--- Median unit price of the first FAR_BELOW_SAMPLE offers of `variant`, sorted ascending by unit price (#221).
--- Returns nil when fewer than FAR_BELOW_MIN positive offers of that variant exist.
---@param offers table[]|nil
---@param variant string|nil
---@return number|nil median
function SellPlanner.FarBelowMedian(offers, variant)
	local items = type(offers) == "table" and offers or {}
	local prices = {}
	for i = 1, #items do
		local o = items[i]
		if SameVariant(o, variant) then
			local p = OfferUnit(o)
			if p > 0 then
				prices[#prices + 1] = p
			end
		end
	end
	if #prices < SellPlanner.FAR_BELOW_MIN then
		return nil
	end
	table.sort(prices)
	local n = math.min(#prices, SellPlanner.FAR_BELOW_SAMPLE)
	if n % 2 == 1 then
		return prices[(n + 1) / 2]
	end
	local mid = n / 2
	return (prices[mid] + prices[mid + 1]) / 2
end

--- True when `unitPrice` is strictly under 50 % of `median` (#221). Exactly 50 % is not far below.
---@param unitPrice number|nil
---@param median number|nil
---@return boolean
function SellPlanner.IsFarBelow(unitPrice, median)
	if median == nil or median <= 0 then
		return false
	end
	local p = math.floor(tonumber(unitPrice) or 0)
	return p > 0 and (p * 2) < median
end

--- The lowest offer of `variant` that is not far below the median of the first five offers (#221).
--- Returns `price, stepped` (true when a cheaper offer was skipped because it was far below). Nil with no offers.
---@param offers table[]|nil
---@param variant string|nil
---@return integer|nil price
---@return boolean stepped
function SellPlanner.SteppedPrice(offers, variant)
	local cheapest = SellPlanner.CheapestUnit(offers, variant)
	if not cheapest then
		return nil, false
	end
	local median = SellPlanner.FarBelowMedian(offers, variant)
	if not median or not SellPlanner.IsFarBelow(cheapest, median) then
		return cheapest, false
	end
	local items = type(offers) == "table" and offers or {}
	local best = nil
	for i = 1, #items do
		local o = items[i]
		if SameVariant(o, variant) then
			local p = OfferUnit(o)
			if p > 0 and not SellPlanner.IsFarBelow(p, median) and (best == nil or p < best) then
				best = p
			end
		end
	end
	if best then
		return best, best > cheapest
	end
	return cheapest, false
end

--- The lowest price for sale of an item (#160): the lowest unit price of its offers, the player's own included. An offer
--- of another variant (level and suffix, when both carry one) is not the item's, so it does not count. Nil with no offer.
---@param offers table[]|nil
---@param variant string|nil the variant of the selected item (Agio.AH.Query.VariantOf)
---@return integer|nil copper
function SellPlanner.CheapestUnit(offers, variant)
	local best = nil
	local items = type(offers) == "table" and offers or {}
	for i = 1, #items do
		local o = items[i]
		local price = math.floor(tonumber(o.unitPrice) or 0)
		if SameVariant(o, variant) and price > 0 and (best == nil or price < best) then
			best = price
		end
	end
	return best
end

--- The unit price the Sell box opens on (#160, #221): the lowest offer of the item's variant that is not far below the
--- median of the first five offers, at its exact price (no undercut, no rounding). With no offer far below, it opens on
--- the lowest price as before. With the answer in and no offer, the market price. Otherwise the last lowest price known
--- in this visit, then the market price, then `fallback`. `offers` is nil while the answer is not in.
---@param offers table[]|nil
---@param variant string|nil
---@param market number|nil the market price (0 when unknown)
---@param remembered number|nil the lowest price read in this visit (0 when none)
---@param fallback number|nil
---@return integer copper
function SellPlanner.OpeningPrice(offers, variant, market, remembered, fallback)
	local opening = SellPlanner.SteppedPrice(offers, variant)
	if opening then
		return opening
	end
	local m = math.floor(tonumber(market) or 0)
	if offers ~= nil and m > 0 then
		return m
	end
	local r = math.floor(tonumber(remembered) or 0)
	if r > 0 then
		return r
	end
	if m > 0 then
		return m
	end
	return math.floor(tonumber(fallback) or 0)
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

--- Height of drawn row `row` in the Sell competition list (#264): `hereH` for the thin "Tu precio" line, `rowH` for offers.
---@param hereAt integer|nil
---@param row integer
---@param rowH number
---@param hereH number
---@return number
function SellPlanner.CompSlotHeight(hereAt, row, rowH, hereH)
	if hereAt ~= nil and row == hereAt then
		return hereH
	end
	return rowH
end

--- Top offset (px, 0-based) of drawn row `row` from the start of the Sell competition list (#264).
--- Rows below the thin "Tu precio" slot move down only by `hereH`, never by a full `rowH`.
---@param hereAt integer|nil
---@param row integer
---@param rowH number
---@param hereH number
---@return number
function SellPlanner.CompRowTop(hereAt, row, rowH, hereH)
	if row <= 1 then
		return 0
	end
	if hereAt ~= nil and row > hereAt then
		return (row - 2) * rowH + hereH
	end
	return (row - 1) * rowH
end

--- Total content height (px) of the Sell competition list including the thin "Tu precio" slot when shown (#264).
---@param offerCount integer
---@param hereAt integer|nil
---@param rowH number
---@param hereH number
---@return number
function SellPlanner.CompTotalHeight(offerCount, hereAt, rowH, hereH)
	local total = math.max(0, offerCount) * rowH
	if hereAt ~= nil then
		total = total + hereH
	end
	return total
end

--- Largest 0-based scroll offset such that every row from `offset + 1` to the end fits in `boxH` (#264).
--- Keeps the last visible row whole at the end of the scroll.
---@param totalRows integer
---@param hereAt integer|nil
---@param boxH number
---@param rowH number
---@param hereH number
---@return integer
function SellPlanner.CompMaxScroll(totalRows, hereAt, boxH, rowH, hereH)
	if totalRows <= 0 then
		return 0
	end
	local h = math.max(rowH, boxH)
	local sum = 0
	local first = totalRows
	for r = totalRows, 1, -1 do
		local rh = SellPlanner.CompSlotHeight(hereAt, r, rowH, hereH)
		if sum + rh > h and r < totalRows then
			break
		end
		sum = sum + rh
		first = r
	end
	return math.max(0, first - 1)
end

--- Number of whole rows that fit inside `boxH` starting at 0-based `scrollOff` (#264).
---@param totalRows integer
---@param hereAt integer|nil
---@param scrollOff integer
---@param boxH number
---@param rowH number
---@param hereH number
---@return integer
function SellPlanner.CompVisibleCount(totalRows, hereAt, scrollOff, boxH, rowH, hereH)
	if totalRows <= 0 then
		return 0
	end
	local h = math.max(rowH, boxH)
	local sum = 0
	local count = 0
	for r = scrollOff + 1, totalRows do
		local rh = SellPlanner.CompSlotHeight(hereAt, r, rowH, hereH)
		if count > 0 and sum + rh > h then
			break
		end
		sum = sum + rh
		count = count + 1
	end
	return math.max(1, count)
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
