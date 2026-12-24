-- Pure selection highlight for the auction offer grids.
-- Mirrors Blizzard's auction house behaviour: clicking one row paints the rows up to the
-- selected row (all cheaper first) so the user sees exactly which stack the action covers.
-- No frame or WoW API dependencies (tests/run.lua).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local RowSelection = {}
Agio.MODULES.RowSelection = RowSelection

--- Structural equality of two offers (id or price).
---@param a table|nil
---@param b table|nil
---@return boolean
function RowSelection.SameOffer(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	if a.id ~= nil and b.id ~= nil then
		return a.id == b.id
	end
	return tonumber(a.price) == tonumber(b.price)
end

---@param offers table[]
---@param offer table|nil
---@return number index 0 when not found
function RowSelection.IndexOf(offers, offer)
	local list = type(offers) == "table" and offers or {}
	for i = 1, #list do
		if RowSelection.SameOffer(list[i], offer) then
			return i
		end
	end
	return 0
end

--- Last row whose profit cell is calculated: rows 1..limit. The middle-click target (its row index, or the first
--- row whose unit price matches `targetPrice`) takes precedence over the primary-click `selected` row. 0 when neither
--- resolves to a row: the profit column stays blank.
---@param offers table[]|nil
---@param selected table|nil offer painted by a primary click
---@param targetIndex number|nil row index of the middle-click target
---@param targetPrice number|nil unit price of the middle-click target
---@return number
function RowSelection.ProfitLimit(offers, selected, targetIndex, targetPrice)
	local list = type(offers) == "table" and offers or {}
	local last = math.floor(tonumber(targetIndex) or 0)
	if last <= 0 then
		local price = math.floor(tonumber(targetPrice) or 0)
		if price > 0 then
			for i = 1, #list do
				local o = list[i]
				local unit = math.floor(tonumber(o.unitPrice) or tonumber(o.price) or 0)
				if unit == price then
					last = i
					break
				end
			end
		end
	end
	if last <= 0 then
		last = RowSelection.IndexOf(list, selected)
	end
	if last < 1 then
		return 0
	end
	return math.min(last, #list)
end

--- Rows covered by a click on `offer`.
--- "up" paints from the top of the list down to the clicked row (buys every cheaper stack
--- first), "down" paints from the clicked row to the last one (sell competition view),
--- "single" only paints the clicked row.
---@param offers table[]
---@param offer table|nil
---@param mode string|nil "up" | "down" | "single"
---@return table<number, boolean> painted, number first, number last
function RowSelection.Range(offers, offer, mode)
	local list = type(offers) == "table" and offers or {}
	local idx = RowSelection.IndexOf(list, offer)
	local painted = {}
	if idx <= 0 then
		return painted, 0, 0
	end
	local first, last = idx, idx
	if mode == "up" then
		first = 1
	elseif mode == "down" then
		last = #list
	end
	for i = first, last do
		painted[i] = true
	end
	return painted, first, last
end

---@param offers table[]
---@param fromIndex number
---@param toIndex number
---@return number units
function RowSelection.UnitsBetween(offers, fromIndex, toIndex)
	local list = type(offers) == "table" and offers or {}
	local a = math.max(1, math.floor(tonumber(fromIndex) or 1))
	local b = math.max(a, math.floor(tonumber(toIndex) or a))
	local units = 0
	for i = a, math.min(b, #list) do
		units = units + math.max(0, tonumber(list[i].qty) or 0)
	end
	return units
end

---@param offers table[]
---@param fromIndex number
---@param toIndex number
---@return number cost
function RowSelection.CostBetween(offers, fromIndex, toIndex)
	local list = type(offers) == "table" and offers or {}
	local a = math.max(1, math.floor(tonumber(fromIndex) or 1))
	local b = math.max(a, math.floor(tonumber(toIndex) or a))
	local cost = 0
	for i = a, math.min(b, #list) do
		local o = list[i]
		cost = cost + math.max(0, tonumber(o.price) or 0) * math.max(0, tonumber(o.qty) or 0)
	end
	return cost
end

--- Validate a user-typed quantity against the available units.
---@param typed number|nil
---@param available number
---@return number qty, string reason "ok" | "empty" | "unavailable" | "over"
function RowSelection.ValidateQuantity(typed, available)
	local n = math.floor(tonumber(typed) or 0)
	local avail = math.max(0, math.floor(tonumber(available) or 0))
	if n <= 0 then
		return 0, "empty"
	end
	if avail <= 0 then
		return n, "unavailable"
	end
	if n > avail then
		return n, "over"
	end
	return n, "ok"
end

return RowSelection
