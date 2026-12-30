-- BuyLot: the profitable lot of a commodity row (the middle-click batch) and the wallet-share advisor. Both modes use
-- it the same way: the batch only fills the quantity field and the purchase, it never decides how the purchase is
-- confirmed (see BuyPolicy). Pure: no frames, no client calls except the core AH cut helper.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local BV = Agio.MODULES.BuyValidation

---@class TWBuyLot
local BuyLot = {}
Agio.MODULES.BuyLot = BuyLot

-- Share of the player's money above which the advisor warns about the batch spend.
local WALLET_SPEND_WARN_RATIO = 0.25
BuyLot.WALLET_SPEND_WARN_RATIO = WALLET_SPEND_WARN_RATIO

--- True when the spend is more than 25 % of the player's money. A zero cost or an unreadable wallet (0 copper) never
--- warns: the advisor only warns when both numbers are known.
---@param cost number|nil the exact `cost` of the batch
---@param money number|nil the player's money from Agio.Money.PlayerCopper
---@return boolean
function BuyLot.ExceedsWalletShare(cost, money)
	local spend = tonumber(cost) or 0
	local wallet = tonumber(money) or 0
	if spend <= 0 or wallet <= 0 then
		return false
	end
	return spend > (wallet * WALLET_SPEND_WARN_RATIO)
end

--- Percentage of the player's gold that a spend is, rounded to the nearest integer (0 when the money is unknown).
---@param cost number
---@param money number
---@return integer
function BuyLot.SpendPct(cost, money)
	local wallet = tonumber(money) or 0
	if wallet <= 0 then
		return 0
	end
	return math.floor(((tonumber(cost) or 0) / wallet) * 100 + 0.5)
end

--- Red wallet-share warning line, with the percentage derived from WALLET_SPEND_WARN_RATIO.
---@return string
function BuyLot.WalletWarningText()
	local pct = math.floor(WALLET_SPEND_WARN_RATIO * 100 + 0.5)
	return "  |cffFF4D4D" .. BV.Text("wallet_warning", pct) .. "|r"
end

--- Core-owned Auction House cut of the house that is open now (15 % at the neutral house, 5 % otherwise): the addon never
--- re-implements the formula; it only calls the core helper.
---@param copper number
---@return number
function BuyLot.NetAfterCut(copper)
	local price = math.floor(tonumber(copper) or 0)
	if price <= 0 then
		return 0
	end
	return Agio.CalcAHNet(price)
end

--- A row a single-auction batch may green or buy (owner rule, see docs/spec/03): not the player's own auction, with a buyout,
--- and of the same variant as the target when both name one.
---@param row table|nil
---@param target table|nil
---@return boolean
function BuyLot.IsBatchEligible(row, target)
	if type(row) ~= "table" or row.isMine == true or row.hasBuyout == false then
		return false
	end
	if (tonumber(row.price) or 0) <= 0 then
		return false
	end
	if type(target) == "table" and row.variant ~= nil and target.variant ~= nil and row.variant ~= target.variant then
		return false
	end
	return true
end

--- The target rows of a single-auction batch (owner rule, see docs/spec/03): every auction at the target's unit price and of
--- its variant, not only the clicked one. Returns the index of the last one, 0 when none is left.
---@param offers table[]|nil
---@param targetPrice number the unit price of the target
---@param variant any the variant of the clicked row, nil when it was not read
---@return integer last
---@return table<integer, boolean> group the indexes of the target rows
function BuyLot.TargetGroup(offers, targetPrice, variant)
	local last, group = 0, {}
	for index, row in ipairs(type(offers) == "table" and offers or {}) do
		local unit = math.floor(tonumber(row.unitPrice or row.price) or 0)
		if unit > 0 and unit == targetPrice and row.hasBuyout ~= false
			and (variant == nil or row.variant == nil or row.variant == variant) then
			last = index
			group[index] = true
		end
	end
	return last, group
end

--- Profit-only Max batch for the middle click. The clicked row `N` sets the resale target `P`; its net return is the core
--- AH cut helper. A row inside 1..N is profitable only when its unit price is strictly below that net return. Only those
--- rows are painted and summed; rows with `unitPrice >= P_net` are ignored by the batch.
---@param offers table[]|nil
---@param lastIndex any
---@param include? fun(index: integer): boolean keeps a row out of the batch when it returns false
---@return table batch { last, targetPrice, netTarget, units, stacks, cost, profit, roiPct, rows }
function BuyLot.ProfitBatch(offers, lastIndex, include)
	local list = type(offers) == "table" and offers or {}
	local last = math.min(#list, math.max(0, math.floor(tonumber(lastIndex) or 0)))
	local batch = { last = last, targetPrice = 0, netTarget = 0, units = 0, stacks = 0, cost = 0, profit = 0, roiPct = 0, rows = {} }
	local target = list[last]
	-- The target is always a UNIT price: non-commodity offers carry the whole-stack buyout in `price` and the per-unit
	-- value in `unitPrice`.
	local targetPrice = math.floor(tonumber(target and (target.unitPrice or target.price)) or 0)
	if last <= 0 or targetPrice <= 0 then
		return batch
	end
	local netTarget = BuyLot.NetAfterCut(targetPrice)
	batch.targetPrice = targetPrice
	batch.netTarget = netTarget
	-- The walk of rows 1..N (BuyValidation.WalkRows) keeps only the profitable rows: unit price strictly below P_net.
	local walk = BV.WalkRows(list, last, function(unitPrice) return unitPrice < netTarget end)
	-- `include(index)` (optional) keeps a row out of the batch, for a single-auction batch (see IsBatchEligible).
	for _, line in ipairs(walk.lines) do
		if include == nil or include(line.index) then
			local unitProfit = netTarget - line.unitPrice
			batch.profit = batch.profit + (unitProfit * line.qty)
			batch.rows[line.index] = unitProfit
			batch.units = batch.units + line.qty
			batch.stacks = batch.stacks + 1
			batch.cost = batch.cost + (line.unitPrice * line.qty)
		end
	end
	if batch.cost > 0 then
		batch.roiPct = (batch.profit / batch.cost) * 100
	end
	return batch
end

---- The auction a click inside an active single-auction batch buys (owner rule, see docs/spec/03): the cheapest GREEN row of
--- 1..last that still has a piece to buy. `bought` counts the pieces bought per auctionID since the last answer of the search.
---@param offers table[]
---@param last integer the target index of the batch
---@param bought table<number, integer>|nil
---@return table|nil row the auction (the list's own row), nil when no green auction is left
---@return integer remaining the pieces of it still to buy (its quantity less the pieces bought since the answer)
function BuyLot.PickBatchRow(offers, last, bought)
	local list = type(offers) == "table" and offers or {}
	local target = list[last]
	local batch = BuyLot.ProfitBatch(list, last, function(index)
		return BuyLot.IsBatchEligible(list[index], target)
	end)
	for i = 1, math.min(#list, math.max(0, math.floor(tonumber(last) or 0))) do
		if batch.rows[i] ~= nil then
			local row = list[i]
			local remaining = (tonumber(row.qty) or 0) - ((bought and row.auctionID and bought[row.auctionID]) or 0)
			if remaining > 0 then
				return row, remaining
			end
		end
	end
	return nil, 0
end

--- The offers without the auctions in `gone` (auctionID -> true): auctions whose last piece the player bought.
---@param offers table[]|nil
---@param gone table<number, boolean>
---@return table[] left a new list, in the same order
function BuyLot.WithoutBought(offers, gone)
	local left = {}
	for _, row in ipairs(type(offers) == "table" and offers or {}) do
		if not (row.auctionID and gone[row.auctionID]) then
			left[#left + 1] = row
		end
	end
	return left
end

--- True when the auction is listed as exactly one piece, so buying it takes the whole row. A row of several pieces is a group of
--- equal auctions under one auctionID: only the server knows the id of its next piece.
---@param offers table[]|nil
---@param auctionID number|nil
---@return boolean
function BuyLot.IsWholeAuction(offers, auctionID)
	for _, row in ipairs(type(offers) == "table" and offers or {}) do
		if auctionID ~= nil and row.auctionID == auctionID then
			return tonumber(row.qty) == 1
		end
	end
	return false
end

--- A count with its unit, in the singular or the plural. Both texts carry the %d of the count.
---@param one string the singular text
---@param many string the plural text
---@param count number
---@return string
function BuyLot.CountText(one, many, count)
	return string.format(count == 1 and one or many, count)
end

--- Profit of one offer row when its units are resold at `targetPrice` (the unit price of the highlighted row or the
--- middle-click target), after the house cut: the same rule as ProfitBatch (netTarget - unitPrice per unit, times the
--- row's units). A non-commodity offer's whole-stack buyout is its cost. nil when the target price is not positive.
---@param offer table|nil
---@param targetPrice number|nil
---@return number|nil profit copper
function BuyLot.RowProfitAtTarget(offer, targetPrice)
	local target = math.floor(tonumber(targetPrice) or 0)
	if target <= 0 or type(offer) ~= "table" then
		return nil
	end
	local netTarget = BuyLot.NetAfterCut(target)
	local qty = math.max(1, tonumber(offer.qty) or 1)
	local price = tonumber(offer.price) or 0
	local cost
	if offer.isCommodity == false then
		cost = price
	else
		local unit = tonumber(offer.unitPrice) or price
		cost = unit * qty
	end
	return netTarget * qty - cost
end

--- The stacks a lot fills in stacks mode: its profitable units counted in whole stacks of `stackSize` (a part of a stack is
--- not bought, so the field never asks for a stack the lot does not cover). 0 when the stack size is unknown or the lot is
--- smaller than one stack.
---@param units any the profitable units of the lot (ProfitBatch().units)
---@param stackSize any the item's stack size
---@return integer
function BuyLot.StacksOf(units, stackSize)
	local size = math.floor(tonumber(stackSize) or 0)
	if size <= 0 then
		return 0
	end
	return math.floor((tonumber(units) or 0) / size)
end

local function RowSelectionModule()
	return Agio.MODULES and Agio.MODULES.RowSelection or nil
end

--- The row of an offer in the list, 0 when it is not there.
---@param offers table[]|nil
---@param offer table|nil
---@return integer
function BuyLot.OfferIndex(offers, offer)
	local list = offers or {}
	local RS = RowSelectionModule()
	if RS and type(RS.IndexOf) == "function" then
		return RS.IndexOf(list, offer)
	end
	for i = 1, #list do
		if list[i] == offer then
			return i
		end
	end
	return 0
end

--- Last row of the GANANCIA column: the middle-click target row of the active profit batch. Rows below it, and every row
--- without a batch, leave the profit cell empty (the primary click only highlights).
---@param offers table[]|nil
---@param targetIndex integer|nil
---@return integer
function BuyLot.ProfitLastRow(offers, targetIndex)
	local RS = RowSelectionModule()
	if RS and type(RS.ProfitLimit) == "function" then
		return RS.ProfitLimit(offers, targetIndex, nil)
	end
	return 0
end

--- The marked batch of the Buy tab (`last`, `targetPrice`, `itemKey`, and `single` with its `group` and `variant` for a
--- single-auction row) counted against the offers the selected item has now. The core AH cut helper (BuyLot.NetAfterCut ->
--- Agio.CalcAHNet) owns P_net: 5 % faction, 15 % neutral. nil when no batch is marked on that item.
---@param lotBatch table|nil
---@param selectedItem table|nil
---@return table|nil batch ProfitBatch
function BuyLot.CurrentBatch(lotBatch, selectedItem)
	if not lotBatch or not selectedItem then
		return nil
	end
	if lotBatch.itemKey ~= selectedItem.key then
		return nil
	end
	local offers = selectedItem.offers or {}
	local include = nil
	if lotBatch.single then
		-- A single-auction batch greens only the rows a purchase may pick (owner rule, docs/spec/03).
		local target = offers[lotBatch.last]
		include = function(index)
			return BuyLot.IsBatchEligible(offers[index], target)
		end
	end
	return BuyLot.ProfitBatch(offers, lotBatch.last, include)
end

--- Checks the marked batch against a fresh list: prices change between searches, so the target is found again by its UNIT
--- price anywhere in the list and `last` (and `group`) follow it. nil when the target is gone or the batch is another item's.
---@param lotBatch table
---@param selectedItem table with its offers
---@return table|nil lotBatch
function BuyLot.Revalidate(lotBatch, selectedItem)
	if lotBatch.itemKey ~= selectedItem.key then
		return nil
	end
	if lotBatch.single then
		local last, group = BuyLot.TargetGroup(selectedItem.offers, lotBatch.targetPrice, lotBatch.variant)
		lotBatch.last, lotBatch.group = last, group
		return last > 0 and lotBatch or nil
	end
	for i = 1, #selectedItem.offers do
		local unit = math.floor(tonumber(selectedItem.offers[i].unitPrice or selectedItem.offers[i].price) or 0)
		if unit == lotBatch.targetPrice then
			lotBatch.last = i
			return lotBatch
		end
	end
	return nil
end

return BuyLot
