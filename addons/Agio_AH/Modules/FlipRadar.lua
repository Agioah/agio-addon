local Agio = _G.Agio or {}
_G.Agio = Agio

local FlipRadar = {}
Agio.MODULES.FlipRadar = FlipRadar

---@class FlipRadarInstance
---@field itemId number|nil
---@field targetPrice number|nil

---@return FlipRadarInstance
function FlipRadar.New()
	return {
		itemId = nil,
		targetPrice = nil,
	}
end

---@param price number
---@return number
function FlipRadar.NetTarget(price)
	local p = math.floor(tonumber(price) or 0)
	if p <= 0 then
		return 0
	end
	return Agio.Money.NetAfterCut(p)
end

---@param radar FlipRadarInstance
---@param itemId number
---@param targetPrice number
function FlipRadar.Toggle(radar, itemId, targetPrice)
	if radar.itemId == itemId and radar.targetPrice == targetPrice then
		radar.targetPrice = nil
		return
	end
	radar.itemId = itemId
	radar.targetPrice = math.floor(tonumber(targetPrice) or 0)
end

---@param radar FlipRadarInstance
function FlipRadar.Clear(radar)
	radar.targetPrice = nil
end

-- Keeps target persistent across R refreshes and individual purchases while on the same item;
-- clears automatically only when switching to a different item.
---@param radar FlipRadarInstance
---@param itemId number
function FlipRadar.SyncItem(radar, itemId)
	if radar.itemId ~= itemId then
		radar.itemId = itemId
		radar.targetPrice = nil
	end
end

---@param radar FlipRadarInstance
---@param offers table[]
---@return table|nil
function FlipRadar.Evaluate(radar, offers)
	if not radar or not radar.targetPrice or radar.targetPrice <= 0 then
		return nil
	end
	local netTarget = FlipRadar.NetTarget(radar.targetPrice)
	local units = 0
	local investment = 0
	local profit = 0
	local byOfferId = {}
	local profitOffers = {}

	for i = 1, #offers do
		local o = offers[i]
		local price = o.unitPrice or o.price or 0
		local qty = o.qty or 1
		if price == radar.targetPrice then
			byOfferId[o.id] = { role = "target", unitProfit = 0 }
		elseif price < netTarget then
			local unitProfit = netTarget - price
			units = units + qty
			investment = investment + (price * qty)
			profit = profit + (unitProfit * qty)
			byOfferId[o.id] = { role = "profit", unitProfit = unitProfit }
			profitOffers[#profitOffers + 1] = o
		end
	end

	local roiPct = (investment > 0) and ((profit / investment) * 100) or 0
	return {
		targetPrice = radar.targetPrice,
		netTarget = netTarget,
		units = units,
		investment = investment,
		cost = investment,
		profit = profit,
		roiPct = roiPct,
		byOfferId = byOfferId,
		offers = profitOffers,
	}
end

-- Builds a sweep offer for the green Flip Radar bar buttons.
-- Commodities: sweeps up to maxUnits (or ALL eval.units when maxUnits is nil / <= 0 / >= eval.units).
-- Non-commodities: returns the cheapest profitable auction (WoW requires 1 click per auctionID).
---@param eval table|nil
---@param item table|nil
---@param maxUnits number|nil
---@return table|nil
function FlipRadar.BuildSweepOffer(eval, item, maxUnits)
	if type(eval) ~= "table" or (eval.units or 0) <= 0 then
		return nil
	end
	local list = eval.offers
	if type(list) ~= "table" or #list == 0 then
		return nil
	end
	local first = list[1]
	if not first.isCommodity then
		return first
	end

	local cap = math.floor(tonumber(maxUnits) or 0)
	local targetQty = (cap > 0 and cap < eval.units) and cap or eval.units
	local taken = 0
	local totalCost = 0
	local maxUnitPrice = tonumber(first.price) or 0

	for i = 1, #list do
		local o = list[i]
		local oQty = math.max(1, math.floor(tonumber(o.qty) or 1))
		local oPrice = tonumber(o.price) or 0
		local need = targetQty - taken
		if need <= 0 then
			break
		end
		local take = (oQty < need) and oQty or need
		taken = taken + take
		totalCost = totalCost + (take * oPrice)
		if oPrice > maxUnitPrice then
			maxUnitPrice = oPrice
		end
	end

	if taken <= 0 then
		return nil
	end

	local itemID = first.itemID or (item and item.id) or 0
	return {
		id = "flip:" .. tostring(itemID) .. ":" .. tostring(taken),
		itemID = itemID,
		isCommodity = true,
		qty = taken,
		price = maxUnitPrice,
		maxTotalCost = totalCost,
		isFlipSweep = true,
	}
end

-- 2-layer safe-buy guard:
--   Layer 1 (highest priority): active Flip Radar ceiling (unitPrice >= netTarget).
--   Layer 2: market threshold (unitPrice > marketPrice * maxPctMarket / 100).
---@param radar FlipRadarInstance|nil
---@param unitPrice number
---@param marketPrice number|nil
---@param maxPctMarket number|nil
---@return boolean, string|nil, table|nil
function FlipRadar.CheckSafeBuy(radar, unitPrice, marketPrice, maxPctMarket)
	local price = math.floor(tonumber(unitPrice) or 0)
	if radar and radar.targetPrice and radar.targetPrice > 0 then
		local netTarget = FlipRadar.NetTarget(radar.targetPrice)
		if price >= netTarget then
			return true, "flip_ceiling", {
				unitPrice = price,
				netTarget = netTarget,
				targetPrice = radar.targetPrice,
			}
		end
		return false, nil, nil
	end

	local mkt = tonumber(marketPrice) or 0
	local limitPct = tonumber(maxPctMarket) or 120
	if mkt > 0 and limitPct > 0 then
		local pct = (price / mkt) * 100
		if pct > limitPct then
			return true, "market_ceiling", {
				unitPrice = price,
				marketPrice = mkt,
				pct = math.floor(pct + 0.5),
				limitPct = limitPct,
			}
		end
	end

	return false, nil, nil
end
