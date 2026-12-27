-- Pure validation shared by the purchase modes (Ask, Quick, Sniper) and by the buy service: the identity of an offer, the
-- quantity a purchase may carry, the strict buyout check that runs before PlaceBid, the cheapest-first plan (the same for
-- every mode) and the visible texts of the buy flow. No frame or WoW API dependencies.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local Validation = Agio.Enums.BuyValidation
local BuyMode = Agio.Enums.BuyMode

---@class AHBuyValidationModule
local BuyValidation = {}
Agio.MODULES.BuyValidation = BuyValidation

local function Trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

---@param n any
---@return integer
local function Units(n)
	return math.max(0, math.floor(tonumber(n) or 0))
end
BuyValidation.Units = Units
BuyValidation.Trim = Trim

-- ---------------------------------------------------------------------------
-- Identity
-- ---------------------------------------------------------------------------

--- Stable identity of an offer for pending-state bookkeeping. Never an array index, which rotates on every list refresh.
---@param offer table|nil
---@return string
function BuyValidation.OfferKey(offer)
	if type(offer) ~= "table" then
		return ""
	end
	-- A synthetic offer (a Flip sweep or a row plan) stands for the row the player clicked: it reports that row's key.
	if offer.stateKey then
		return offer.stateKey
	end
	if offer.auctionID then
		return "a:" .. tostring(offer.auctionID)
	end
	return "o:" .. tostring(offer.itemID or "") .. ":"
		.. tostring(math.floor(tonumber(offer.price) or 0)) .. ":"
		.. tostring(math.floor(tonumber(offer.qty) or 0))
end

-- ---------------------------------------------------------------------------
-- Quantities
-- ---------------------------------------------------------------------------

--- Resolves the quantity a buy action must use. Every mode reads the same field: an empty field (or 0) buys nothing and
--- asks for a quantity; a typed number is exact.
--- typed: the number in the quantity field.
--- avail: units on sale for the selected item.
---@param typed any
---@param avail any
---@return integer qty
---@return TWBuyValidation reason OK | EMPTY | OVER | UNAVAILABLE
function BuyValidation.ResolveQty(typed, avail)
	local n = Units(typed)
	local total = Units(avail)
	if n <= 0 then
		return 0, Validation.EMPTY
	end
	if total <= 0 then
		return n, Validation.UNAVAILABLE
	end
	if n > total then
		return n, Validation.OVER
	end
	return n, Validation.OK
end

--- Checks that a purchase of qty units is allowed for an offer. A commodity offer can be bought in part. A
--- non-commodity auction is one indivisible stack: it is allowed only when the whole stack fits in qty, so no path buys
--- more than the number the player asked for.
---@param offer table
---@param qty number
---@return integer units to buy
---@return TWBuyValidation reason OK | STACK_EXCEEDS
function BuyValidation.CheckBuyUnits(offer, qty)
	local stack = math.max(1, Units(offer and offer.qty) or 1)
	if offer and offer.isCommodity then
		return math.min(stack, Units(qty)), Validation.OK
	end
	if stack > Units(qty) then
		return 0, Validation.STACK_EXCEEDS
	end
	return stack, Validation.OK
end

--- Effective buy quantity for an offer given an optional quick-buy cap. A single-auction row (non-stackable item or
--- item auction of an unknown stack size) always buys one piece. Otherwise the default (cap nil or <= 0) buys the full
--- row quantity; non-commodities always buy the full auction.
---@param offer table
---@param maxLimit number|nil
---@param item table|nil
---@return integer
function BuyValidation.ComputeBuyQty(offer, maxLimit, item)
	local offerQty = math.max(1, math.floor(tonumber(offer and offer.qty) or 1))
	if type(offer) == "table" and tonumber(offer.maxStack) == 1 then
		return 1
	end
	if item and BuyValidation.IsSingleAuctionRow(item, offer) then
		return 1
	end
	if not offer or not offer.isCommodity then
		return offerQty
	end
	local cap = tonumber(maxLimit)
	if not cap or cap <= 0 then
		return offerQty
	end
	return math.min(math.floor(cap), offerQty)
end

--- True when the item is proven non-stackable (`maxStack == 1`): weapons, armor, trinkets, recipes, pets, mounts and
--- bags. The stack size is read in one place (StackSize: the saved catalog, then the client), so an item the catalog knows
--- is non-stackable before the client answers. An item whose stack size is still unknown is not proven non-stackable.
---@param item table|nil
---@return boolean
function BuyValidation.IsNonStackable(item)
	if type(item) ~= "table" then
		return false
	end
	local explicit = tonumber(item.maxStack)
	if explicit then
		return explicit == 1
	end
	return BuyValidation.StackSize(item) == 1
end

--- True when one of the offers is a commodity (`isCommodity == true`): the only proof of a stackable item while its stack size
--- is still unknown.
---@param offers table[]|nil
---@return boolean
local function HasCommodityOffer(offers)
	if type(offers) ~= "table" then
		return false
	end
	for i = 1, #offers do
		if offers[i] and offers[i].isCommodity == true then
			return true
		end
	end
	return false
end

--- Whether a row is bought one auction per click (owner rule, #57): a non-stackable item (stack size 1), or an item whose stack
--- size is not known yet and whose offer is an individual auction. Such a row has no quantity: its Comprar buys exactly its own
--- auction (inside an active single-auction batch, the cheapest green one: docs/spec/03), one piece, never a plan of more.
---@param item table|nil
---@param offer table|nil
---@return boolean
function BuyValidation.IsSingleAuctionRow(item, offer)
	if type(item) ~= "table" or type(offer) ~= "table" then
		return false
	end
	if BuyValidation.IsNonStackable(item) or tonumber(offer.maxStack) == 1 then
		return true
	end
	return offer.isCommodity == false and BuyValidation.StackSize(item) == nil
end

--- The guard of a purchase request (owner rule, #57), checked by Purchase.Execute before any client call. A single-auction row
--- (see IsSingleAuctionRow) is bought one piece per click: an item auction is sent as its own auction (BuyCoordinator ignores
--- the quantity of an item auction), and a commodity offer of a non-stackable item is sent for one unit only. A commodity
--- request of more than one unit on such a row is refused. Returns the reason for the log, or nil when the request may go on.
---@param item table|nil
---@param offer table|nil
---@param qty number|nil the request's quantity
---@return string|nil reason "commodity_over_one"
function BuyValidation.SingleAuctionRefusal(item, offer, qty)
	if type(offer) == "table" and BuyValidation.IsSingleAuctionRow(item, offer) and offer.isCommodity == true
		and (tonumber(qty) or 1) > 1 then
		return "commodity_over_one"
	end
	return nil
end

--- Whether the quantity selector (Cantidad | Max | Stack pills) and the quantity field are shown. Only a stackable commodity has
--- a market-wide quantity to buy: a non-stackable item (stack size 1, or proven non-stackable) and an item whose offers are
--- item auctions (`isCommodity == false`) have no quantity, one row is one atomic lot. While the stack size is unknown, the
--- pills stay hidden (a non-stackable item must never show them) until the item or its offers prove a commodity
--- (`isCommodity == true`). No item selected: shown, as before.
---@param item table|nil
---@return boolean
function BuyValidation.ShowQuantity(item)
	if type(item) ~= "table" then
		return true
	end
	if BuyValidation.IsNonStackable(item) then
		return false
	end
	if item.isCommodity == false then
		return false
	end
	if BuyValidation.StackSize(item) == nil then
		return item.isCommodity == true or HasCommodityOffer(item.offers)
	end
	return true
end

--- The saved unit of the Buy tab's quantity (the ahQtyUnit preference): "units" (the default), "max" (everything from the
--- cheapest offer up to the clicked row) or "stacks". Any other saved value reads as "units".
---@return string "units" | "max" | "stacks"
function BuyValidation.SavedQtyUnit()
	local get = Agio.Config and Agio.Config.Get
	local saved = get and get("ahQtyUnit")
	if saved == "max" or saved == "stacks" then
		return saved
	end
	return "units"
end

--- The unit a purchase of an item counts: the saved unit, except that an item without the selector (see ShowQuantity) always
--- counts units. Max and Stack are only ever the unit of a stackable commodity.
---@param item table|nil
---@return string "units" | "max" | "stacks"
function BuyValidation.QtyUnit(item)
	local unit = BuyValidation.SavedQtyUnit()
	if unit == "units" or not BuyValidation.ShowQuantity(item) then
		return "units"
	end
	return unit
end

--- The stack size (maxStack) of an item, through the core (ItemInfo.MaxStack: the saved catalog, then the client). nil while
--- the item is not known yet; a stacks-mode purchase never guesses it.
---@param item table|nil
---@return number|nil
function BuyValidation.StackSize(item)
	if type(item) ~= "table" then
		return nil
	end
	local info = Agio.ItemInfo
	if not (info and type(info.MaxStack) == "function") then
		return nil
	end
	return info.MaxStack(item.id or item.itemID or item.itemKey, item.maxStack)
end

--- A copy of a listing offer that carries the stacks of its purchase (`stackCount`, `stackSize`) for the confirmation text.
--- The offer itself is never changed: it is the row's own cache entry.
---@param offer table
---@param count integer
---@param size integer|nil the size of a stack; nil for an item that does not stack (the confirmation text shows no stack size)
---@return table
function BuyValidation.WithStacks(offer, count, size)
	local out = {}
	for k, v in pairs(offer) do
		out[k] = v
	end
	out.stackCount = count
	out.stackSize = size
	return out
end

--- Total price of a purchase of qty units from an offer.
---@param offer table|nil
---@param qty number
---@return number
function BuyValidation.TotalCost(offer, qty)
	local sweep = offer and offer.isFlipSweep and tonumber(offer.maxTotalCost)
	if sweep then
		return sweep
	end
	if offer and offer.isCommodity then
		return (tonumber(offer.price) or 0) * Units(qty)
	end
	return tonumber(offer and offer.price) or 0
end

-- ---------------------------------------------------------------------------
-- Strict buyout (runs before PlaceBid)
-- ---------------------------------------------------------------------------

--- `expected`: { auctionID, itemID, qty, buyout } (buyout = whole-stack amount the player saw).
--- `live`:     { auctionID, itemID, quantity, buyoutAmount } read at click time.
--- A bid is never acceptable: a missing buyout, a changed auction/item/quantity or a different amount all abort the
--- purchase before PlaceBid is called.
---@param expected table|nil
---@param live table|nil
---@return boolean ok
---@return string|nil reason
---@return number|nil amount
function BuyValidation.ValidateBuyout(expected, live)
	if type(expected) ~= "table" then
		return false, "no_offer", nil
	end
	if type(live) ~= "table" then
		return false, "no_live_row", nil
	end
	local amount = math.floor(tonumber(live.buyoutAmount) or 0)
	if amount <= 0 then
		return false, "no_buyout", nil
	end
	local expItem = tonumber(expected.itemID)
	local liveItem = tonumber(live.itemID)
	if expItem and liveItem and expItem ~= liveItem then
		return false, "item_mismatch", nil
	end
	local expAuction = tonumber(expected.auctionID)
	local liveAuction = tonumber(live.auctionID)
	if expAuction and liveAuction and expAuction ~= liveAuction then
		return false, "auction_mismatch", nil
	end
	local expQty = math.floor(tonumber(expected.qty) or 0)
	local liveQty = math.floor(tonumber(live.quantity) or 0)
	if expQty > 0 and liveQty > 0 and expQty ~= liveQty then
		return false, "qty_mismatch", nil
	end
	local expBuyout = math.floor(tonumber(expected.buyout) or 0)
	if expBuyout > 0 and amount ~= expBuyout then
		return false, "buyout_changed", nil
	end
	return true, "ok", amount
end

-- The buy service (an adapter) runs this check before PlaceBid; it is injected so the adapter never depends on the
-- domain layer.
Agio.AH.Buy.SetBuyoutValidator(BuyValidation.ValidateBuyout)

-- ---------------------------------------------------------------------------
-- Cumulative walk (rows 1..N)
-- ---------------------------------------------------------------------------

--- Walks rows 1..last of an offer list (row 1 first, the list is sorted from the cheapest) and sums the rows that keep(unitPrice,
--- qty) accepts: their units, their count and their cost. `lines` lists the counted rows with their index, unit price and
--- quantity. One walk for the Buy tab's cumulative quantities: the middle-click profit batch (BuyLot.ProfitBatch) keeps the
--- profitable rows, Max keeps every row.
---@param offers table[]|nil
---@param last any the last row walked (inclusive)
---@param keep fun(unitPrice: number, qty: number): boolean
---@return { units: integer, stacks: integer, cost: number, lines: table[] }
function BuyValidation.WalkRows(offers, last, keep)
	local list = type(offers) == "table" and offers or {}
	local walk = { units = 0, stacks = 0, cost = 0, lines = {} }
	local upTo = math.min(#list, math.max(0, math.floor(tonumber(last) or 0)))
	for i = 1, upTo do
		local offer = list[i]
		local unitPrice = math.floor(tonumber(offer and (offer.unitPrice or offer.price)) or 0)
		local qty = math.max(0, math.floor(tonumber(offer and offer.qty) or 0))
		if unitPrice > 0 and qty > 0 and keep(unitPrice, qty) then
			walk.units = walk.units + qty
			walk.stacks = walk.stacks + 1
			walk.cost = walk.cost + (unitPrice * qty)
			walk.lines[#walk.lines + 1] = { index = i, unitPrice = unitPrice, qty = qty }
		end
	end
	return walk
end

--- Max: the units from the cheapest offer up to and including the clicked row, every row counted (the same walk the
--- middle-click lot uses, without its profit filter). 0 when the row is not in the list.
---@param offers table[]|nil
---@param offer table
---@return integer units
function BuyValidation.MaxUnits(offers, offer)
	local list = type(offers) == "table" and offers or {}
	local clicked = 0
	for i = 1, #list do
		if list[i] == offer then
			clicked = i
			break
		end
	end
	if clicked <= 0 then
		return 0
	end
	return BuyValidation.WalkRows(list, clicked, function() return true end).units
end

-- ---------------------------------------------------------------------------
-- Cheapest-first plan
-- ---------------------------------------------------------------------------

-- Stable order for a cheapest-first purchase: cheapest first, and within the same price the smaller lots first. The
-- original row index breaks ties, so the walk follows "fila 1 hacia abajo".
local function PlanOrder(offers)
	local order = {}
	for i = 1, #offers do
		order[i] = i
	end
	table.sort(order, function(a, b)
		local oa, ob = offers[a], offers[b]
		local pa = tonumber(oa and (oa.unitPrice or oa.price)) or math.huge
		local pb = tonumber(ob and (ob.unitPrice or ob.price)) or math.huge
		if pa ~= pb then
			return pa < pb
		end
		local qa = math.max(1, math.floor(tonumber(oa and oa.qty) or 1))
		local qb = math.max(1, math.floor(tonumber(ob and ob.qty) or 1))
		if qa ~= qb then
			return qa < qb
		end
		return a < b
	end)
	return order
end

-- The listings plan (stacks mode, item auctions): every listing is one stack, bought whole, so the wanted number counts
-- listings. Commodity rows are not listings and are skipped; a listing is never split, and a listing that is not taken
-- stays in the Auction House. A listing whose unit price is above the ceiling is never taken.
local function PlanListings(list, want, maxUnitPrice)
	local order = PlanOrder(list)
	local ceiling = tonumber(maxUnitPrice)
	if ceiling and ceiling <= 0 then
		ceiling = nil
	end
	local count, units, cost, maxUnit = 0, 0, 0, 0
	local lots = {}
	for k = 1, #order do
		if count >= want then
			break
		end
		local offer = list[order[k]]
		if offer and not offer.isCommodity then
			local price = math.max(0, math.floor(tonumber(offer.price) or 0))
			local avail = math.max(0, math.floor(tonumber(offer.qty) or 0))
			local unitPrice = tonumber(offer.unitPrice or offer.price) or price
			if price > 0 and avail > 0 and (ceiling == nil or unitPrice <= ceiling) then
				count = count + 1
				units = units + avail
				cost = cost + price
				if unitPrice > maxUnit then
					maxUnit = unitPrice
				end
				lots[#lots + 1] = { offer = offer, take = avail }
			end
		end
	end
	if count <= 0 then
		return nil, Validation.UNAVAILABLE
	end
	return {
		units = units,
		stacks = count,
		cost = cost,
		maxUnitPrice = maxUnit,
		lots = lots,
		partial = count < want,
		wanted = want,
		listings = true,
	}, Validation.OK
end

--- Plans a purchase that walks the offers from the cheapest row down until the wanted units are covered. Commodity
--- rows can be taken in part; a non-commodity auction is atomic and is skipped when the remaining units do not fit it.
--- With `listings` the wanted number counts listings instead of units (stacks mode, see PlanListings). With
--- `maxUnitPrice` no row above that unit price is taken, so the plan never pays more than the ceiling: the quantity is
--- reduced instead (partial), never the price.
--- Returns the units that will be bought, the exact cost, the highest unit price used (the safe-buy guard is checked
--- against it) and the lots.
---@param offers table[]|nil
---@param wanted any
---@param listings boolean|nil count listings, not units
---@param maxUnitPrice number|nil highest unit price the plan may use
---@return table|nil plan { units, cost, maxUnitPrice, lots, partial, wanted }
---@return TWBuyValidation reason OK | EMPTY | UNAVAILABLE
function BuyValidation.PlanCheapestPurchase(offers, wanted, listings, maxUnitPrice)
	local list = type(offers) == "table" and offers or {}
	local want = Units(wanted)
	if want <= 0 then
		return nil, Validation.EMPTY
	end
	if listings == true then
		return PlanListings(list, want, maxUnitPrice)
	end
	local ceiling = tonumber(maxUnitPrice)
	if ceiling and ceiling <= 0 then
		ceiling = nil
	end
	local order = PlanOrder(list)
	local units, cost, maxUnit = 0, 0, 0
	local lots = {}
	for k = 1, #order do
		local offer = list[order[k]]
		local price = tonumber(offer and offer.price) or 0
		local unitPrice = tonumber(offer and (offer.unitPrice or offer.price)) or price
		local avail = math.max(0, math.floor(tonumber(offer and offer.qty) or 0))
		local remaining = want - units
		if price > 0 and avail > 0 and remaining > 0 and (ceiling == nil or unitPrice <= ceiling) then
			local take = avail
			if offer.isCommodity then
				take = math.min(avail, remaining)
			elseif avail > remaining then
				-- One auction cannot be split: skip it and keep looking for lots that fit.
				take = 0
			end
			if take > 0 then
				units = units + take
				cost = cost + (price * take)
				if unitPrice > maxUnit then
					maxUnit = unitPrice
				end
				lots[#lots + 1] = { offer = offer, take = take }
			end
		end
	end
	if units <= 0 then
		return nil, Validation.UNAVAILABLE
	end
	return {
		units = units,
		cost = cost,
		maxUnitPrice = maxUnit,
		lots = lots,
		partial = units < want,
		wanted = want,
	}, Validation.OK
end

--- The plan of a stacks-mode purchase: the typed number is whole stacks of the item's stack size. A commodity buys
--- stacks x maxStack units in one purchase (cheapest first, the last stack may be partial). An item listing buys that many
--- listings, one listing per stack, cheapest first, never split. An unknown stack size buys nothing (STACK_UNKNOWN).
--- The `maxUnitPrice` ceiling reduces the quantity, never the price.
---@param item table|nil the item (nil reads as an unknown stack size)
---@param offer table
---@param offers table[]|nil
---@param stacks integer the typed number of stacks (0 buys nothing)
---@param maxUnitPrice number|nil highest unit price the plan may use
---@return table|nil plan { units, stacks, wantedStacks, stackSize, ... }
---@return TWBuyValidation reason
local function PlanStackPurchase(item, offer, offers, stacks, maxUnitPrice)
	local size = BuyValidation.StackSize(item)
	if not size then
		return nil, Validation.STACK_UNKNOWN
	end
	if stacks <= 0 then
		return nil, Validation.EMPTY
	end
	if not offer.isCommodity then
		local plan, reason = BuyValidation.PlanCheapestPurchase(offers, stacks, true, maxUnitPrice)
		if plan then
			plan.wantedStacks = stacks
		end
		return plan, reason
	end
	local plan, reason = BuyValidation.PlanCheapestPurchase(offers, stacks * size, nil, maxUnitPrice)
	if plan then
		plan.stackSize = size
		plan.stacks = math.floor(plan.units / size)
		plan.remainderUnits = plan.units % size
		plan.wantedStacks = stacks
	end
	return plan, reason
end

--- The plan of a non-stackable row: exactly that row's single piece, never replaced by a cheaper row. It has no quantity field,
--- so it never asks for one.
---@param offer table
---@return table|nil plan
---@return TWBuyValidation reason
function BuyValidation.PlanSinglePiece(offer)
	local price = math.max(0, math.floor(tonumber(offer.price) or 0))
	local unitPrice = tonumber(offer.unitPrice) or price
	if price <= 0 then
		return nil, Validation.UNAVAILABLE
	end
	return {
		units = 1,
		cost = price,
		maxUnitPrice = unitPrice,
		lots = { { offer = offer, take = 1 } },
		partial = false,
		exact = true,
	}, Validation.OK
end

--- Plans the purchase triggered by a row's `Comprar` button, the same in every mode. `unit` is the unit the purchase counts
--- (QtyUnit by default; the Buy view passes the unit of a middle-click lot, which is always units or stacks).
--- - non-stackable items (no quantity): exactly that row's single piece, whatever the saved unit and the field say.
--- - max: every unit from the cheapest offer up to and including the clicked row (MaxUnits). The field is never read, so an
---   empty field is no refusal here.
--- - units: the typed number from the cheapest row upward, never above the clicked row's unit price.
--- - stacks: the typed number of whole stacks (PlanStackPurchase), never above the clicked row's unit price.
--- The unit price of the clicked row is the hard ceiling of the plan: when fewer units are on sale at or below it, the plan
--- buys those and reports a partial fill; it never raises the price. `maxUnitPrice` overrides that ceiling (the middle-click
--- lot passes its own target price). An empty field buys nothing and asks for a quantity (QTY_REQUIRED) in units and stacks;
--- 0 buys nothing (EMPTY).
---@param item table|nil
---@param offer table|nil
---@param offers table[]|nil
---@param qtyText any
---@param unit string|nil "units" | "max" | "stacks"; nil reads the item's QtyUnit
---@param maxUnitPrice number|nil highest unit price the plan may use (defaults to the clicked row's unit price)
---@return table|nil plan
---@return TWBuyValidation reason
function BuyValidation.PlanRowPurchase(item, offer, offers, qtyText, unit, maxUnitPrice)
	if type(offer) ~= "table" then
		return nil, Validation.UNAVAILABLE
	end
	if BuyValidation.IsSingleAuctionRow(item, offer) then
		-- One piece per click (#57): a plan of this row is its own piece, whatever the field says.
		return BuyValidation.PlanSinglePiece(offer)
	end
	local ceiling = tonumber(maxUnitPrice)
	if not ceiling or ceiling <= 0 then
		ceiling = math.floor(tonumber(offer.unitPrice or offer.price) or 0)
	end
	if ceiling <= 0 then
		ceiling = nil
	end
	unit = unit or BuyValidation.QtyUnit(item)
	if unit == "max" then
		local units = BuyValidation.MaxUnits(offers, offer)
		if units <= 0 then
			return nil, Validation.UNAVAILABLE
		end
		return BuyValidation.PlanCheapestPurchase(offers, units, nil, ceiling)
	end
	if BuyValidation.Trim(tostring(qtyText or "")) == "" then
		return nil, Validation.QTY_REQUIRED
	end
	if unit == "stacks" then
		return PlanStackPurchase(item, offer, offers, BuyValidation.Units(qtyText), ceiling)
	end
	return BuyValidation.PlanCheapestPurchase(offers, BuyValidation.Units(qtyText), nil, ceiling)
end

--- What one Comprar click of a row buys, for the pre-quote: its quantity and its cost, from the same rules the click follows.
--- A single-auction row buys its own auction. Stacks of item listings buy one listing per click (the cheapest of the plan), so
--- the quote is that listing, never the total of the plan. nil when the click buys nothing.
---@param item table|nil
---@param offer table
---@param offers table[]|nil
---@param qtyText any
---@param unit string|nil "units" | "max" | "stacks"
---@param maxUnitPrice number|nil
---@return integer|nil qty
---@return number|nil cost
function BuyValidation.ClickQuote(item, offer, offers, qtyText, unit, maxUnitPrice)
	if BuyValidation.IsSingleAuctionRow(item, offer) then
		return 1, offer.price or (offer.unitPrice or 0)
	end
	if offer.isCommodity == false and unit ~= "stacks" then
		local qty = offer.qty or 1
		return qty, offer.price or ((offer.unitPrice or 0) * qty)
	end
	local plan = BuyValidation.PlanRowPurchase(item, offer, offers, qtyText, unit, maxUnitPrice)
	if not plan or (plan.units or 0) <= 0 then
		return nil, nil
	end
	if plan.listings then
		local lot = plan.lots[1]
		return lot.take, lot.offer.price or 0
	end
	return plan.units, plan.cost or 0
end

-- ---------------------------------------------------------------------------
-- Texts (es neutral / en)
-- ---------------------------------------------------------------------------

local STRINGS = {
	wallet_warning = {
		es = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:14:14|t El gasto supera el %d%% de tu oro",
		en = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:14:14|t Spend is over %d%% of your gold",
	},
	toast_no_auction_id = {
		es = "Esta subasta no se puede comprar directamente.",
		en = "This auction cannot be bought directly.",
	},
	-- The quantity field is the same in every mode: an empty field buys nothing and asks for a quantity.
	qty_placeholder = { es = "Cant.", en = "Qty" },
	qty_tip_buy = {
		es = "Indica cuántas unidades quieres comprar. Se compran desde la oferta más barata.",
		en = "Enter how many units to buy. They are bought from the cheapest offer.",
	},
	qty_tip_zero = {
		es = "Vacío o 0 no compran nada: indica una cantidad.",
		en = "Empty or 0 buys nothing: enter a quantity.",
	},
	guard_cancel = { es = "Cancelar", en = "Cancel" },
	toast_partial = {
		es = "Solo hay %d de %d unidades en venta.",
		en = "Only %d of %d units are on sale.",
	},
	toast_partial_stacks = {
		es = "Solo hay %d de %d pilas en venta.",
		en = "Only %d of %d stacks are on sale.",
	},
	toast_partial_stacks_rem = {
		es = "Solo hay %d pilas y %d uds. de %d pilas.",
		en = "Only %d stacks and %d units of %d stacks.",
	},
	-- A single-auction batch with no green auction left: nothing is bought.
	toast_batch_no_green = {
		es = "No queda ninguna subasta rentable en el lote.",
		en = "No profitable auction is left in the batch.",
	},
	-- Stacks mode, the stack size is not known yet: nothing is bought; the client answers in a moment.
	toast_stack_unknown = {
		es = "Leyendo el tamaño de la pila. Inténtalo de nuevo.",
		en = "Reading the stack size. Try again.",
	},
	-- A request the single-auction guard refused (#57): nothing is sent; the row buys one auction per click.
	single_auction_refused = {
		es = "Este objeto se compra de uno en uno. No se envió nada.",
		en = "This item is bought one at a time. Nothing was sent.",
	},
	-- The quantity unit selector of the Buy header (Cantidad | Max | Stack) and the stack size beside the field.
	qty_unit_units = { es = "Cantidad", en = "Quantity" },
	qty_unit_max = { es = "Max", en = "Max" },
	qty_unit_stacks = { es = "Stack", en = "Stack" },
	stack_size_mult = { es = "× %d", en = "× %d" },
	qty_tip_buy_stacks = {
		es = "Indica cuántas pilas quieres comprar. Se compran desde la oferta más barata.",
		en = "Enter how many stacks to buy. They are bought from the cheapest offer.",
	},
	-- Confirmation of a stacks purchase: the stacks, the units they make and the item.
	ask_question_stacks = {
		es = "¿Comprar %d pilas (%d uds.) de %s por %s?",
		en = "Buy %d stacks (%d units) of %s for %s?",
	},
	ask_question_stack = {
		es = "¿Comprar %d pila (%d uds.) de %s por %s?",
		en = "Buy %d stack (%d units) of %s for %s?",
	},
	-- Ask Mode confirmation prompt
	ask_title = { es = "Confirmar compra", en = "Confirm purchase" },
	ask_question = { es = "¿Comprar %s x%d por %s?", en = "Buy %s x%d for %s?" },
	-- The titles name the warning in a few words; the quote's red bar carries its limit (bar_ceiling, bar_market).
	ask_ceiling_title = { es = "Precio sobre el límite rentable", en = "Price above the profitable limit" },
	ask_market_title = { es = "Precio al %d%% del mercado", en = "Price at %d%% of the market" },
	ask_wallet_title = { es = "Gastas el %d%% de tu oro", en = "You spend %d%% of your gold" },
	bar_ceiling = {
		es = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:14:14|t Límite rentable: %s/u",
		en = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:14:14|t Profitable limit: %s/u",
	},
	bar_market = {
		es = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:14:14|t %d%% del mercado (tope %d%%)",
		en = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:14:14|t %d%% of the market (limit %d%%)",
	},
	confirm_unavailable = {
		es = "No se pudo confirmar: no se compró nada.",
		en = "Could not confirm: nothing was bought.",
	},
	-- A confirm the client refused for now: the quote stays and the next Confirmar click sends it (never by a timer).
	confirm_busy = {
		es = "La subasta está ocupada, vuelve a pulsar Confirmar.",
		en = "The Auction House is busy, press Confirm again.",
	},
	-- Row buttons: always plain text, never a count (AGENTS.md: Auction House action buttons).
	btn_buy = { es = "Comprar", en = "Buy" },
	btn_confirm = { es = "Confirmar", en = "Confirm" },
}
Agio.Strings.Register("ahbuy", STRINGS)
BuyValidation.TEXT = STRINGS

--- Localized string (es neutral / en) formatted with the given arguments; the key itself when unknown.
---@param key string
---@return string
function BuyValidation.Text(key, ...)
	return Agio.Strings.T("ahbuy", key, ...)
end

return BuyValidation
