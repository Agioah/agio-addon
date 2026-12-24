-- ListPrices: the price a row of the Auction House item lists shows (Buy tab: favorites, categories, reagents and Top
-- sellers). No frame and no client API; the cheapest-offer rule is the core's (`Agio.AH.Query.CheapestUnitPrice`).
-- A row shows the live minimum of its item once that item has been opened in this session: the unit price of its
-- cheapest live offer. Before that it shows the price the row was built with. The live minimums are the core's
-- (Agio.PriceFeed.Live, one map for every list), so a list rebuilt from stored data does not lose them.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local ListPrices = {}
Agio.MODULES.ListPrices = ListPrices

--- Unit price of the cheapest offer, the first one the client lists; 0 when there is no offer (the core rule,
--- shared with the price the search answer stores).
---@param offers table[]|nil
---@return number copper
function ListPrices.CheapestUnit(offers)
	return Agio.AH.Query.CheapestUnitPrice(offers)
end

--- True when one of the rows shows one of the items whose price moved.
---@param rows table[]  rows with a `key`
---@param keys string[]|nil  the changed items (Agio.PriceFeed); nil when any item may have changed
---@return boolean
function ListPrices.AnyShown(rows, keys)
	if keys == nil then
		return true
	end
	local moved = {}
	for i = 1, #keys do
		moved[keys[i]] = true
	end
	for i = 1, #rows do
		if rows[i].key ~= nil and moved[rows[i].key] then
			return true
		end
	end
	return false
end

--- The price a row shows: the live minimum of the item when it is in the map, else the price it was built with
--- (`minPrice`), else the cheapest offer already loaded, else 0.
---@param item table
---@param live table<string, number>
---@return number copper
function ListPrices.Shown(item, live)
	local seen = item.key ~= nil and live[item.key] or nil
	if seen ~= nil then
		return seen
	end
	if item.minPrice ~= nil then
		return item.minPrice
	end
	return ListPrices.CheapestUnit(item.offers)
end

return ListPrices
