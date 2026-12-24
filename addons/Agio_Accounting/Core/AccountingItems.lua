-- Agio.AccountingItems: the lifetime stats of each item of the accounting (`acc.items[itemKey]`). Each item is one packed
-- string of seven numbers separated by "|", in the order of FIELDS. Every reader and writer goes through Get, Set and
-- Remove; the stored value is always the packed string.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Items = {}
Agio.AccountingItems = Items

-- The seven fields, in packed order. avgCost is the lifetime average cost of the bought units (boughtTotal / boughtQty).
-- Farmed loot is not an accounting figure (it never enters the accounting), so there is no field for it.
Items.FIELDS = { "boughtQty", "boughtTotal", "avgCost", "soldQty", "soldTotal", "expiredQty", "lostDeposit" }

--- The stats of an item that has no movement yet: every field 0.
---@return table
function Items.NewStats()
	return { boughtQty = 0, boughtTotal = 0, avgCost = 0, soldQty = 0, soldTotal = 0, expiredQty = 0, lostDeposit = 0 }
end

--- The units still held from purchases: bought minus sold and expired, never below 0. It is a lifetime figure of the item,
--- not a flow of the period: an item bought before the period still counts while it is unsold.
---@param st table|nil
---@return number
function Items.UnsoldUnits(st)
	if type(st) ~= "table" then
		return 0
	end
	local bought = tonumber(st.boughtQty) or 0
	local sold = tonumber(st.soldQty) or 0
	local expired = tonumber(st.expiredQty) or 0
	return math.max(0, bought - sold - expired)
end

--- The packed text of a stats table (missing fields are 0).
---@param st table
---@return string
function Items.Pack(st)
	local parts = {}
	for i = 1, #Items.FIELDS do
		local value = math.floor(tonumber(st[Items.FIELDS[i]]) or 0)
		parts[i] = string.format("%.17g", value)
	end
	return table.concat(parts, "|")
end

--- The stats table of a packed text, or nil when the text is not a packed item.
---@param text any
---@return table|nil
function Items.Unpack(text)
	if type(text) ~= "string" or text == "" then
		return nil
	end
	local st = {}
	local i = 0
	for field in (text .. "|"):gmatch("([^|]*)|") do
		i = i + 1
		local name = Items.FIELDS[i]
		if name then
			st[name] = tonumber(field) or 0
		end
	end
	for j = 1, #Items.FIELDS do
		local name = Items.FIELDS[j]
		if st[name] == nil then
			st[name] = 0
		end
	end
	return st
end

--- The stats of an item of the store, as a new table (nil when the item has none). Changing it does not change the store:
--- Set it back.
---@param acc table  the accounting store
---@param itemKey string
---@return table|nil
function Items.Get(acc, itemKey)
	if type(acc) ~= "table" or type(acc.items) ~= "table" then
		return nil
	end
	return Items.Unpack(acc.items[itemKey])
end

--- Stores the stats of an item.
---@param acc table
---@param itemKey string
---@param st table
function Items.Set(acc, itemKey, st)
	if type(acc.items) ~= "table" then
		acc.items = {}
	end
	acc.items[itemKey] = Items.Pack(st)
end

--- Removes the stats of an item.
---@param acc table
---@param itemKey string
function Items.Remove(acc, itemKey)
	if type(acc.items) == "table" then
		acc.items[itemKey] = nil
	end
end

--- The item keys that have stats in the store.
---@param acc table
---@return string[]
function Items.Keys(acc)
	local keys = {}
	if type(acc) == "table" and type(acc.items) == "table" then
		for key in pairs(acc.items) do
			keys[#keys + 1] = key
		end
	end
	return keys
end

return Items
