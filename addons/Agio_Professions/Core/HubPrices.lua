-- Professions Hub price rules: the one place that decides which price a craft uses, from the
-- Professions preferences (max data age, AH cut). Pure Lua on top of Agio.PriceEngine, the single
-- price entry point: it never reads the price providers, History365 or the client itself (tested offline).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local HubPrices = {}
Agio.MODULES.HubPrices = HubPrices

---@param n any
---@return number 0 when the value is not a positive number
local function Positive(n)
	local v = tonumber(n)
	if v and v > 0 then
		return v
	end
	return 0
end

--- Normalizes the preferences the caller passes in. Missing fields keep the defaults:
--- the cut of the open house (Agio.Money.CurrentCutPct), no data-age limit, and market price mode.
---@param prefs table|nil { maxAgeDays, cutPct, nowDay, priceMode }
---@return table { maxAgeDays, cutPct, nowDay, priceMode }
function HubPrices.Prefs(prefs)
	local p = type(prefs) == "table" and prefs or {}
	local maxAge = tonumber(p.maxAgeDays)
	if maxAge and maxAge < 0 then
		maxAge = 0
	end
	local cut = tonumber(p.cutPct)
	if cut == nil then
		cut = Agio.Money.CurrentCutPct()
	end
	return {
		maxAgeDays = maxAge,
		cutPct = math.max(0, math.min(100, cut)),
		nowDay = tonumber(p.nowDay),
		priceMode = p.priceMode == "min" and "min" or "market",
	}
end

--- Current reference price of an item: the engine's reference (the latest lowest, or the market when there is none).
--- A sample older than prefs.maxAgeDays is excluded: copper is 0 and stale is true.
---@param itemKey string
---@param prefs table|nil
---@return table { copper, ageDays, stale }
function HubPrices.Auction(itemKey, prefs)
	local p = HubPrices.Prefs(prefs)
	local raw, age = 0, nil
	if Agio.PriceEngine and Agio.PriceEngine.GetReference then
		local ref, refAge = Agio.PriceEngine.GetReference(itemKey, { nowDay = p.nowDay, market = p.priceMode == "market" })
		raw = Positive(ref)
		age = refAge
	end
	if raw > 0 and age ~= nil and p.maxAgeDays ~= nil and age > p.maxAgeDays then
		return { copper = 0, ageDays = age, stale = true }
	end
	return { copper = raw, ageDays = age, stale = false }
end

--- NPC vendor prices: `buy` is what an NPC charges for the item, `sell` what an NPC pays for it.
--- fallbackBuy is a static vendor price from the generated DB; the lower positive buy price wins.
---@param itemKey string
---@param fallbackBuy number|nil
---@return table { buy, sell }
function HubPrices.Npc(itemKey, fallbackBuy)
	local info = Agio.PriceEngine and Agio.PriceEngine.GetVendorInfo and Agio.PriceEngine.GetVendorInfo(itemKey) or nil
	local buy, sell = 0, 0
	if info then
		buy = Positive(info.buy)
		sell = Positive(info.sell)
	end
	local fb = Positive(fallbackBuy)
	if fb > 0 and (buy <= 0 or fb < buy) then
		buy = fb
	end
	return { buy = buy, sell = sell }
end

--- What one unit costs to put into a craft: the engine's cost value (the cheaper of the NPC price, when an NPC
--- sells the item, and the reference). A stale reference is not a cost; the flag is reported.
---@param itemKey string
---@param prefs table|nil
---@param fallbackVendorBuy number|nil static vendor price from the DB
---@return table { copper, costSource ("ah"|"vendor"|nil), ageDays, stale }
function HubPrices.Cost(itemKey, prefs, fallbackVendorBuy)
	local p = HubPrices.Prefs(prefs)
	local ah = HubPrices.Auction(itemKey, prefs)
	local copper, channel = 0, nil
	if Agio.PriceEngine and Agio.PriceEngine.GetCostValue then
		copper, channel = Agio.PriceEngine.GetCostValue(itemKey, {
			nowDay = p.nowDay,
			maxAgeDays = p.maxAgeDays,
			vendorBuyFallback = fallbackVendorBuy,
			market = p.priceMode == "market",
		})
	end
	if channel == "npc" then
		return { copper = copper, costSource = "vendor", ageDays = nil, stale = false }
	end
	local out = { copper = copper, costSource = nil, ageDays = ah.ageDays, stale = ah.stale }
	if channel == "auction" then
		out.costSource = "ah"
	end
	return out
end

--- Unit value of an item the craft produces or a flip sells: the engine's sell value on the "auction" channel
--- (the AH cut applies), and the NPC sell price on the "npc" channel only when there is no reference.
---@param itemKey string
---@param prefs table|nil
---@return table { copper, ageDays, stale, channel ("auction"|"npc"|nil) }
function HubPrices.Sell(itemKey, prefs)
	local p = HubPrices.Prefs(prefs)
	if p.priceMode == "min" and Agio.PriceEngine and Agio.PriceEngine.GetReference then
		-- Minimum: GetReference without the flag, the latest lowest (the core falls back to the market when there is none).
		local ref, age = Agio.PriceEngine.GetReference(itemKey, { nowDay = p.nowDay })
		local lowest = Positive(ref)
		if lowest > 0 and (p.maxAgeDays == nil or age == nil or age <= p.maxAgeDays) then
			return { copper = lowest, ageDays = age, stale = false, channel = "auction" }
		end
	end
	local ah = HubPrices.Auction(itemKey, prefs)
	if not (Agio.PriceEngine and Agio.PriceEngine.GetSellValue) then
		return { copper = 0, ageDays = ah.ageDays, stale = ah.stale, channel = nil }
	end
	local copper, channel, age = Agio.PriceEngine.GetSellValue(itemKey, {
		nowDay = p.nowDay,
		maxAgeDays = p.maxAgeDays,
		market = p.priceMode == "market",
	})
	if channel == "auction" then
		return { copper = copper, ageDays = age, stale = false, channel = "auction" }
	end
	if channel == "npc" then
		return { copper = copper, ageDays = nil, stale = ah.stale, channel = "npc" }
	end
	return { copper = 0, ageDays = ah.ageDays, stale = ah.stale, channel = nil }
end

return HubPrices
