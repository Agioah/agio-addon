-- Pure sort rules for the item lists of the Auction House: the Buy item list and the Sell bag list.
-- Two ways to order a list. The Sell bag list keeps its column toggles ("Precio", "%MKT"), each cycling ascending,
-- descending and off (NewState, Cycle, Sort, SortText). The Buy lists (the item list header and the quick buy list) use
-- one order menu instead: Manual, Nombre, Precio, % del mercado, ascending only (SortByOrder, OrderText). Off is the
-- default order: the list keeps the order it already has. The value a sort uses is passed in by the view (the price from
-- Agio.PriceEngine.GetReference, or the % of the market value), never read here.
-- No frame or WoW API dependencies (tests/run.lua).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ahorder", {
		order_header = { es = "Ordenar por", en = "Sort by" },
		order_manual = { es = "Manual", en = "Manual" },
		order_sales = { es = "Ventas", en = "Sales" },
		order_name = { es = "Nombre", en = "Name" },
		order_price = { es = "Precio", en = "Price" },
		order_mkt = { es = "% del mercado", en = "% of market" },
		tip_order = { es = "Cambiar el orden", en = "Change the order" },
	})
end

local ItemListSort = {}
Agio.MODULES.ItemListSort = ItemListSort

local DIR_ASC, DIR_DESC = "asc", "desc"

--- Session state of one list: no direction (default order), "asc" or "desc".
---@return table
function ItemListSort.NewState()
	return {}
end

--- State after a click on the toggle: off -> ascending -> descending -> off.
---@param state table|nil
---@return table
function ItemListSort.Cycle(state)
	local cur = type(state) == "table" and state.dir or nil
	if cur == DIR_ASC then
		return { dir = DIR_DESC }
	end
	if cur == DIR_DESC then
		return ItemListSort.NewState()
	end
	return { dir = DIR_ASC }
end

--- Index of the item with the same key as `item` (0 when it is not listed).
---@param items table[]
---@param item table|nil
---@return number
function ItemListSort.IndexOf(items, item)
	if type(items) ~= "table" or type(item) ~= "table" or item.key == nil then
		return 0
	end
	for i = 1, #items do
		if items[i].key == item.key then
			return i
		end
	end
	return 0
end

--- Scroll offset that keeps row `index` visible: the offset moves only when the row is outside the window.
---@param index number row in the displayed list (0 when nothing is selected)
---@param offset number current first visible row offset (0-based)
---@param visibleRows number
---@param total number
---@return number
function ItemListSort.ScrollOffset(index, offset, visibleRows, total)
	local rows = math.max(1, math.floor(tonumber(visibleRows) or 1))
	local maxOff = math.max(0, math.floor(tonumber(total) or 0) - rows)
	local off = math.min(maxOff, math.max(0, math.floor(tonumber(offset) or 0)))
	local at = math.floor(tonumber(index) or 0)
	if at <= 0 then
		return off
	end
	if at <= off then
		off = at - 1
	elseif at > off + rows then
		off = at - rows
	end
	return math.min(maxOff, math.max(0, off))
end

-- Price order: items with a price by price (asc or desc); items without one always last, in both directions.
-- Ties (and the whole order of the items without a price) go by item id, then by position, which keeps it stable.
local function PriceLess(desc)
	return function(a, b)
		if a.price == nil or b.price == nil then
			if a.price ~= nil then
				return true
			end
			if b.price ~= nil then
				return false
			end
		elseif a.price ~= b.price then
			if desc then
				return a.price > b.price
			end
			return a.price < b.price
		end
		if a.id ~= b.id then
			return a.id < b.id
		end
		return a.index < b.index
	end
end

local COMPARATORS = {
	[DIR_ASC] = PriceLess(false),
	[DIR_DESC] = PriceLess(true),
}

--- A new list with the items in the order of `state`. The input list is not changed.
--- `priceOf(item)` returns the reference price in copper, or nil when the item has none. It is only called when a
--- direction is set.
---@param items table[]|nil
---@param state table|nil
---@param priceOf fun(item: table): number|nil  the sort value of an item (copper, or a percentage); nil when it has none
---@return table[]
function ItemListSort.Sort(items, state, priceOf)
	local list = type(items) == "table" and items or {}
	local dir = type(state) == "table" and state.dir or nil
	local out = {}
	if dir == nil then
		for i = 1, #list do
			out[i] = list[i]
		end
		return out
	end

	local entries = {}
	for i = 1, #list do
		local item = list[i]
		local price = priceOf and tonumber(priceOf(item)) or nil
		entries[i] = {
			item = item,
			index = i,
			id = tonumber(item.id) or 0,
			price = (price and price > 0) and price or nil,
		}
	end

	table.sort(entries, COMPARATORS[dir])
	for i = 1, #entries do
		out[i] = entries[i].item
	end
	return out
end

--- Text order (a name column): the same rules as Sort. `textOf(item)` gives the text of an item (folded by the caller); an
--- item with no text goes last in both directions, ties go by id, then by position. The input list is not changed.
---@param items table[]|nil
---@param state table|nil
---@param textOf fun(item: table): string|nil
---@return table[]
function ItemListSort.SortText(items, state, textOf)
	local list = type(items) == "table" and items or {}
	local dir = type(state) == "table" and state.dir or nil
	local out = {}
	if dir == nil then
		for i = 1, #list do
			out[i] = list[i]
		end
		return out
	end

	local entries = {}
	for i = 1, #list do
		local item = list[i]
		local text = textOf and textOf(item) or nil
		entries[i] = {
			item = item,
			index = i,
			id = tonumber(item.id) or 0,
			text = (type(text) == "string" and text ~= "") and text or nil,
		}
	end
	table.sort(entries, function(a, b)
		if a.text == nil or b.text == nil then
			if a.text ~= nil then
				return true
			end
			if b.text ~= nil then
				return false
			end
		elseif a.text ~= b.text then
			if dir == DIR_DESC then
				return a.text > b.text
			end
			return a.text < b.text
		end
		if a.id ~= b.id then
			return a.id < b.id
		end
		return a.index < b.index
	end)
	for i = 1, #entries do
		out[i] = entries[i].item
	end
	return out
end

-- The order menu of the Buy lists: the keys in the menu's order ("" is Manual) and the text key of each.
ItemListSort.ORDERS = { "", "name", "price", "mkt" }
-- The menu of a list whose own order is the name order (the categories): it has no Manual entry.
ItemListSort.NAMED_ORDERS = { "name", "price", "mkt" }
local ORDER_TEXT_KEYS = { [""] = "order_manual", name = "order_name", price = "order_price", mkt = "order_mkt" }

--- The text of an order's menu entry (and of the button that shows the current order). An unknown key reads as Manual.
--- In a sales ranking (`ranking`) the list's own order is the sales, so it reads "Ventas".
---@param key string|nil
---@param ranking boolean|nil
---@return string
function ItemListSort.OrderText(key, ranking)
	if ranking and ORDER_TEXT_KEYS[key or ""] == ORDER_TEXT_KEYS[""] then
		return Agio.Strings.T("ahorder", "order_sales")
	end
	return Agio.Strings.T("ahorder", ORDER_TEXT_KEYS[key or ""] or "order_manual")
end

--- The saved direction of an order-menu key: nil for the list's own order (""), "desc" when explicitly descending,
--- else "asc" (an order saved without a direction reads as ascending).
---@param key string|nil
---@param dir string|nil
---@return string|nil
function ItemListSort.ValidDir(key, dir)
	if key == nil or key == "" then
		return nil
	end
	return dir == DIR_DESC and DIR_DESC or DIR_ASC
end

--- The order key and direction after choosing `pickedKey` from the order menu. Choosing an order always starts
--- ascending; choosing the same order again toggles between descending and ascending. The list's own order ("")
--- has no direction.
---@param currentKey string|nil
---@param currentDir string|nil
---@param pickedKey string|nil
---@return string key
---@return string|nil dir
function ItemListSort.NextOrder(currentKey, currentDir, pickedKey)
	if pickedKey == nil or pickedKey == "" then
		return "", nil
	end
	if pickedKey == currentKey and currentDir ~= DIR_DESC then
		return pickedKey, DIR_DESC
	end
	return pickedKey, DIR_ASC
end

--- A new list in the order of an order-menu key: "" keeps the list order; "name", "price" and "mkt" sort ascending
--- (or descending when `desc` is true) by `valueOf(item)`, a number or a text the caller has already folded. An item
--- with no value (nil or "") goes last in both directions, and ties keep their position, so the sort is stable. The
--- input list is not changed.
---@param items table[]|nil
---@param key string|nil
---@param valueOf fun(item: table): number|string|nil
---@param desc boolean|nil
---@return table[]
function ItemListSort.SortByOrder(items, key, valueOf, desc)
	local list = type(items) == "table" and items or {}
	local out = {}
	if key == nil or key == "" then
		for i = 1, #list do
			out[i] = list[i]
		end
		return out
	end

	local entries = {}
	for i = 1, #list do
		local value = valueOf and valueOf(list[i]) or nil
		if value == "" then
			value = nil
		end
		entries[i] = { item = list[i], index = i, value = value }
	end
	table.sort(entries, function(a, b)
		local x, y = a.value, b.value
		if x == nil or y == nil then
			if x ~= nil then
				return true
			end
			if y ~= nil then
				return false
			end
		elseif x ~= y then
			if desc then
				return x > y
			end
			return x < y
		end
		return a.index < b.index
	end)
	for i = 1, #entries do
		out[i] = entries[i].item
	end
	return out
end

-- How many items a job reads or merges between two looks at the clock.
local JOB_READS, JOB_MERGES = 25, 250

--- The same order as SortByOrder (ascending, or descending when `desc` is true; items without a value last, ties in
--- their position), done in parts: Step(over) works until `over()` says the frame's time is up, and returns true once
--- `job.out` holds the ordered list. A big list never stops the game: a merge sort, one run at a time. The input list
--- is not changed.
---@param items table[]
---@param valueOf fun(item: table): number|string|nil
---@param desc boolean|nil
---@return table job  Step(over), out
function ItemListSort.NewJob(items, valueOf, desc)
	local job = { out = nil } ---@type table
	local list, values, tail = {}, {}, {}
	local read = 0
	local toList, toValues = {}, {}
	local width, lo, since = 1, 1, 0

	local function MergeRun()
		local n = #list
		local a, aEnd = lo, math.min(lo + width - 1, n)
		local b, bEnd = lo + width, math.min(lo + 2 * width - 1, n)
		for at = lo, math.max(aEnd, bEnd) do
			local takeA = b > bEnd
			if not takeA and a <= aEnd then
				takeA = desc and (values[a] >= values[b]) or (not desc and values[a] <= values[b])
			end
			if takeA then
				toList[at], toValues[at] = list[a], values[a]
				a = a + 1
			else
				toList[at], toValues[at] = list[b], values[b]
				b = b + 1
			end
		end
	end

	---@param over fun(): boolean
	---@return boolean done
	function job.Step(over)
		while read < #items do
			read = read + 1
			local item = items[read]
			local value = valueOf(item)
			if value == nil or value == "" then
				tail[#tail + 1] = item
			else
				list[#list + 1], values[#values + 1] = item, value
			end
			if read % JOB_READS == 0 and read < #items and over() then
				return false
			end
		end
		while width < #list do
			while lo <= #list do
				MergeRun()
				lo, since = lo + 2 * width, since + 2 * width
				if since >= JOB_MERGES then
					since = 0
					if over() then
						return false
					end
				end
			end
			list, toList = toList, list
			values, toValues = toValues, values
			width, lo = width * 2, 1
		end
		for i = 1, #tail do
			list[#list + 1] = tail[i]
		end
		job.out, tail = list, {}
		return true
	end

	return job
end

return ItemListSort
