local Agio = _G.Agio or {}
_G.Agio = Agio

-- Column visibility and order of the grids that the user can rearrange. The core holds the accounting grid (the "By item"
-- table); an optional module registers its own grid with GridColumns.Register (the profit advisor and the arbitrage window),
-- so a module that is not installed leaves no grid here. One catalog per grid: its columns, the
-- first one fixed (always visible, first, never offered as a chip), and the defaults (a catalog column with `default = false`
-- starts hidden; the rest start shown, in the order the grid had before). Each movable column also has an alignment, "l" (left), "c" (centre) or "r" (right), default "r" (a
-- catalog column may give its own default: `align`). The saved preferences are `<prefix>Columns` (a map column key ->
-- boolean), `<prefix>ColumnOrder` (the movable keys, left to right) and `<prefix>ColumnAlign` (a map column key -> "l" |
-- "c" | "r"), declared in the schema of the owner (Core/ConfigSchema.lua, or the module's schema); the window and the grids
-- read them only through this module, and write them only through Agio.Config.Set (so CONFIG_CHANGED reaches every grid
-- live). A missing or unknown saved value reads as the default. A module registers its
-- grid before it declares the grid's schema fields, because the defaults come from the catalog.
-- Pure data and rules: no frame is created here.
local GridColumns = {}
Agio.GridColumns = GridColumns

-- The grids. Each column has three i18n keys, read by the owning module's strings (the configuration window and the grid
-- use the same keys): `labelKey` is the SHORT header of the grid (about 9 letters, upper case), `nameKey` the full name of
-- the column and `helpKey` what it means (both shown in the configuration list and in the header tooltip). `weight` sizes
-- the column in the live preview of the configuration window.
local GRIDS = {
	acc = {
		prefKey = "accColumns",
		orderKey = "accColumnOrder",
		alignKey = "accColumnAlign",
		columns = {
			{ key = "name", labelKey = "col_item", nameKey = "col_item_name", helpKey = "col_item_help", fixed = true, weight = 2.2 },
			{ key = "sold", labelKey = "col_sold", nameKey = "col_sold_name", helpKey = "col_sold_help", weight = 1.0 },
			{ key = "bought", labelKey = "col_bought", nameKey = "col_bought_name", helpKey = "col_bought_help", weight = 1.0 },
			{ key = "avg_sale", labelKey = "col_avg_sale", nameKey = "col_avg_sale_name", helpKey = "col_avg_sale_help", weight = 1.2 },
			{ key = "avg_cost", labelKey = "col_avg_cost", nameKey = "col_avg_cost_name", helpKey = "col_avg_cost_help", weight = 1.2 },
			{ key = "margin", labelKey = "col_margin", nameKey = "col_margin_name", helpKey = "col_margin_help", weight = 1.0 },
			{ key = "balance", labelKey = "col_balance", nameKey = "col_balance_name", helpKey = "col_balance_help", weight = 1.2 },
			{ key = "spent", labelKey = "col_spent", nameKey = "col_spent_name", helpKey = "col_spent_help", weight = 1.1, default = false },
			{ key = "received", labelKey = "col_received", nameKey = "col_received_name", helpKey = "col_received_help", weight = 1.1, default = false },
			{ key = "held", labelKey = "col_held", nameKey = "col_held_name", helpKey = "col_held_help", weight = 1.0, default = false },
			{ key = "stock", labelKey = "col_stock", nameKey = "col_stock_name", helpKey = "col_stock_help", weight = 1.0, default = false },
			{ key = "expired", labelKey = "col_expired", nameKey = "col_expired_name", helpKey = "col_expired_help", weight = 1.0, default = false },
			{ key = "lost", labelKey = "col_lost", nameKey = "col_lost_name", helpKey = "col_lost_help", weight = 1.0, default = false },
		},
	},
}

-- Grid ids in the order the configuration lists them: the core's grids, then each registered grid in registration order.
GridColumns.IDS = { "acc" }

-- The alignments of a column ("l", "c", "r") and the text justification each one gives SetJustifyH.
local ALIGNS = { l = true, c = true, r = true }
local JUSTIFY = { l = "LEFT", c = "CENTER", r = "RIGHT" }
local DEFAULT_ALIGN = "r"
local FIXED_ALIGN = "l"

--- The SetJustifyH value of an alignment ("l", "c", "r"); an unknown value justifies to the right, the default.
---@param align string
---@return string
function GridColumns.Justify(align)
	return JUSTIFY[align] or JUSTIFY[DEFAULT_ALIGN]
end

local function Refuse(event, reason, gridId)
	Agio.Log("warn", "core", event, "Grid registration refused", { reason = reason, grid = tostring(gridId) })
	return false
end

--- Registers a module's grid. spec: { prefKey, orderKey, alignKey, columns } where columns is a list of
--- { key, labelKey, nameKey?, helpKey?, fixed?, weight?, align?, default? } and exactly one column is fixed. `default = false`
--- starts the column hidden. Every shipped grid gives nameKey and helpKey. A refused spec is logged (warn) and leaves
--- nothing behind. Returns true when registered.
---@param gridId string
---@param spec table
---@return boolean registered
function GridColumns.Register(gridId, spec)
	if type(gridId) ~= "string" or gridId == "" then
		return Refuse("grid.invalid", "gridId", gridId)
	end
	if GRIDS[gridId] then
		return Refuse("grid.duplicate", "gridId is already registered", gridId)
	end
	if type(spec) ~= "table" or type(spec.prefKey) ~= "string" or spec.prefKey == "" or type(spec.orderKey) ~= "string"
		or spec.orderKey == "" or type(spec.alignKey) ~= "string" or spec.alignKey == "" or type(spec.columns) ~= "table"
		or #spec.columns == 0 then
		return Refuse("grid.invalid", "prefKey, orderKey, alignKey or columns", gridId)
	end
	local columns, seen, fixed = {}, {}, 0
	for i = 1, #spec.columns do
		local c = spec.columns[i]
		if type(c) ~= "table" or type(c.key) ~= "string" or c.key == "" or type(c.labelKey) ~= "string" or c.labelKey == ""
			or seen[c.key] or (c.weight ~= nil and type(c.weight) ~= "number") or (c.fixed ~= nil and type(c.fixed) ~= "boolean")
			or (c.nameKey ~= nil and type(c.nameKey) ~= "string") or (c.helpKey ~= nil and type(c.helpKey) ~= "string")
			or (c.align ~= nil and not ALIGNS[c.align]) or (c.default ~= nil and type(c.default) ~= "boolean") then
			return Refuse("grid.invalid", "column " .. i, gridId)
		end
		seen[c.key] = true
		if c.fixed == true then
			fixed = fixed + 1
		end
			columns[i] = { key = c.key, labelKey = c.labelKey, nameKey = c.nameKey, helpKey = c.helpKey, fixed = c.fixed == true,
				weight = c.weight, align = c.align, default = c.default ~= false }
	end
	if fixed ~= 1 then
		return Refuse("grid.invalid", "exactly one fixed column is needed", gridId)
	end
	GRIDS[gridId] = { prefKey = spec.prefKey, orderKey = spec.orderKey, alignKey = spec.alignKey, columns = columns }
	GridColumns.IDS[#GridColumns.IDS + 1] = gridId
	Agio.Log("info", "core", "grid.registered", "Grid registered", { grid = gridId, columns = #columns })
	return true
end

--- Offline tests: takes a registered grid away again (the core grid "acc" is never taken away).
---@param gridId string
function GridColumns.ForgetForTests(gridId)
	if gridId == "acc" then
		return
	end
	GRIDS[gridId] = nil
	for i = #GridColumns.IDS, 1, -1 do
		if GridColumns.IDS[i] == gridId then
			table.remove(GridColumns.IDS, i)
		end
	end
end

local function GridDef(gridId)
	return GRIDS[gridId]
end

-- The movable (not fixed) columns of a grid, in their default order.
local function MovableOf(def)
	local out = {}
	for i = 1, #def.columns do
		local col = def.columns[i]
		if not col.fixed then
			out[#out + 1] = col
		end
	end
	return out
end

local function ByKey(def)
	local map = {}
	for i = 1, #def.columns do
		map[def.columns[i].key] = def.columns[i]
	end
	return map
end

--- The fixed column of a grid (its key), or nil for an unknown grid.
---@param gridId string
---@return string|nil
function GridColumns.FixedKey(gridId)
	local def = GridDef(gridId)
	if not def then return nil end
	for i = 1, #def.columns do
		if def.columns[i].fixed then return def.columns[i].key end
	end
	return nil
end

--- Every column of a grid, the fixed one first, in catalog order (copies of the catalog entries: key, labelKey (the short
--- header), nameKey (the full name), helpKey (its meaning), fixed, weight).
---@param gridId string
---@return table[]
function GridColumns.Catalog(gridId)
	local def = GridDef(gridId)
	if not def then return {} end
	local out = {}
	for i = 1, #def.columns do
		local c = def.columns[i]
		out[i] = { key = c.key, labelKey = c.labelKey, nameKey = c.nameKey, helpKey = c.helpKey, fixed = c.fixed == true,
			weight = c.weight or 1, default = c.default ~= false }
	end
	return out
end

--- The movable columns of a grid in catalog order (the list lines of the configuration window).
---@param gridId string
---@return table[]
function GridColumns.Movable(gridId)
	local out = {}
	local all = GridColumns.Catalog(gridId)
	for i = 1, #all do
		if not all[i].fixed then out[#out + 1] = all[i] end
	end
	return out
end

--- The preference keys of a grid: prefKey, orderKey and alignKey, or nil for an unknown grid.
---@param gridId string
---@return string|nil, string|nil, string|nil
function GridColumns.Keys(gridId)
	local def = GridDef(gridId)
	if not def then return nil, nil, nil end
	return def.prefKey, def.orderKey, def.alignKey
end

--- The default visibility map of a grid: every movable column with a default shown (all but those declared
--- `default = false`).
---@param gridId string
---@return table<string, boolean>
function GridColumns.DefaultVisible(gridId)
	local out = {}
	local def = GridDef(gridId)
	if not def then return out end
	local movable = MovableOf(def)
	for i = 1, #movable do
		out[movable[i].key] = movable[i].default ~= false
	end
	return out
end

--- The default order of a grid: the movable keys in the order the grid had before this module.
---@param gridId string
---@return string[]
function GridColumns.DefaultOrder(gridId)
	local out = {}
	local def = GridDef(gridId)
	if not def then return out end
	local movable = MovableOf(def)
	for i = 1, #movable do
		out[i] = movable[i].key
	end
	return out
end

--- A saved order cleaned against the catalog: unknown and repeated keys are dropped, missing keys are appended in default
--- order. Any value that is not a list reads as the default order.
---@param gridId string
---@param raw any
---@return string[]
function GridColumns.SanitizeOrder(gridId, raw)
	local def = GridDef(gridId)
	if not def then return {} end
	local known = {}
	local movable = MovableOf(def)
	for i = 1, #movable do
		known[movable[i].key] = true
	end
	local clean, seen = {}, {}
	if type(raw) == "table" then
		for i = 1, #raw do
			local k = raw[i]
			if type(k) == "string" and known[k] and not seen[k] then
				seen[k] = true
				clean[#clean + 1] = k
			end
		end
	end
	for i = 1, #movable do
		local k = movable[i].key
		if not seen[k] then
			seen[k] = true
			clean[#clean + 1] = k
		end
	end
	return clean
end

-- A saved alignment map cleaned against the catalog: a missing or unknown entry takes the column's default (its catalog
-- align, or "r").
local function CleanAlign(gridId, raw)
	local def = GridDef(gridId)
	local out = {}
	if not def then return out end
	local movable = MovableOf(def)
	for i = 1, #movable do
		local col = movable[i]
		local v = type(raw) == "table" and raw[col.key] or nil
		if type(v) ~= "string" or not ALIGNS[v] then
			v = col.align or DEFAULT_ALIGN
		end
		out[col.key] = v
	end
	return out
end

local function SavedAlign(gridId)
	local _, _, alignKey = GridColumns.Keys(gridId)
	local raw = (alignKey and Agio.Config and Agio.Config.Get) and Agio.Config.Get(alignKey) or nil
	return CleanAlign(gridId, raw)
end

--- The default alignment map of a grid: every movable column at its default (its catalog align, or "r").
---@param gridId string
---@return table<string, string>
function GridColumns.DefaultAlign(gridId)
	return CleanAlign(gridId, nil)
end

--- The alignment of a column: "l" for the fixed column, the saved one for a movable column. An unknown key or grid reads "r".
---@param gridId string
---@param key string
---@return string
function GridColumns.AlignOf(gridId, key)
	local def = GridDef(gridId)
	if not def then return DEFAULT_ALIGN end
	local col = ByKey(def)[key]
	if not col then return DEFAULT_ALIGN end
	if col.fixed then return FIXED_ALIGN end
	return SavedAlign(gridId)[key]
end

--- The alignment map after a change of one movable column, computed without writing anything (the configuration module
--- writes it). nil with a reason when the change is refused: the fixed or an unknown column, or an unknown alignment.
--- The map is a fresh table.
---@param gridId string
---@param key string
---@param align string "l" | "c" | "r"
---@return table<string, string>|nil map, string|nil reason
function GridColumns.AlignAfter(gridId, key, align)
	local def = GridDef(gridId)
	if not def then return nil, "unknown_grid" end
	local col = ByKey(def)[key]
	if not col or col.fixed then return nil, "fixed_or_unknown" end
	if type(align) ~= "string" or not ALIGNS[align] then return nil, "unknown_align" end
	local map = SavedAlign(gridId)
	map[key] = align
	return map, nil
end

-- A saved visibility map cleaned against the catalog: a missing or non-boolean entry takes the default, unknown names
-- are dropped, and a map that hides every movable column reads as the default (at least one column stays visible).
local function CleanVisible(gridId, raw)
	local def = GridDef(gridId)
	local defaults = GridColumns.DefaultVisible(gridId)
	local out, any = {}, false
	if not def then return out end
	local movable = MovableOf(def)
	for i = 1, #movable do
		local k = movable[i].key
		local v = nil
		if type(raw) == "table" then v = raw[k] end
		if type(v) ~= "boolean" then
			v = defaults[k] == true
		end
		out[k] = v
		if v then any = true end
	end
	if not any then
		for i = 1, #movable do
			out[movable[i].key] = defaults[movable[i].key] == true
		end
	end
	return out
end

local function SavedVisible(gridId)
	local prefKey = GridColumns.Keys(gridId)
	local raw = (prefKey and Agio.Config and Agio.Config.Get) and Agio.Config.Get(prefKey) or nil
	return CleanVisible(gridId, raw)
end

local function SavedOrder(gridId)
	local _, orderKey = GridColumns.Keys(gridId)
	local raw = (orderKey and Agio.Config and Agio.Config.Get) and Agio.Config.Get(orderKey) or nil
	return GridColumns.SanitizeOrder(gridId, raw)
end

--- The movable keys of a grid in the saved order (a fresh list).
---@param gridId string
---@return string[]
function GridColumns.GetOrder(gridId)
	return SavedOrder(gridId)
end

--- True when the column is shown. The fixed column is always shown; an unknown key is not.
---@param gridId string
---@param key string
---@return boolean
function GridColumns.IsVisible(gridId, key)
	if key == GridColumns.FixedKey(gridId) then return true end
	return SavedVisible(gridId)[key] == true
end

--- The columns a grid shows, left to right: the fixed column first, then the visible movable ones in the saved order.
--- Fresh entries (key, labelKey, nameKey, helpKey, fixed, weight, align: "l" | "c" | "r").
---@param gridId string
---@return table[]
function GridColumns.Visible(gridId)
	local catalog = GridColumns.Catalog(gridId)
	local byKey = {}
	for i = 1, #catalog do
		byKey[catalog[i].key] = catalog[i]
	end
	local out = {}
	local fixedKey = GridColumns.FixedKey(gridId)
	if fixedKey and byKey[fixedKey] then
		byKey[fixedKey].align = FIXED_ALIGN
		out[1] = byKey[fixedKey]
	end
	local visible = SavedVisible(gridId)
	local order = SavedOrder(gridId)
	local align = SavedAlign(gridId)
	for i = 1, #order do
		local k = order[i]
		if visible[k] == true and byKey[k] then
			byKey[k].align = align[k]
			out[#out + 1] = byKey[k]
		end
	end
	return out
end

--- The visibility map after a change of one movable column, computed without writing anything (the configuration module
--- writes it). nil with a reason when the change is refused: the fixed column, an unknown key, or the last visible
--- movable column. The map is a fresh table.
---@param gridId string
---@param key string
---@param shown boolean
---@return table<string, boolean>|nil map, string|nil reason
function GridColumns.VisibilityAfter(gridId, key, shown)
	local def = GridDef(gridId)
	if not def then return nil, "unknown_grid" end
	local col = ByKey(def)[key]
	if not col or col.fixed then return nil, "fixed_or_unknown" end
	local want = shown == true
	local map = SavedVisible(gridId)
	if not want then
		local others = 0
		for k, on in pairs(map) do
			if k ~= key and on == true then others = others + 1 end
		end
		if others == 0 then return nil, "last_visible" end
	end
	map[key] = want
	return map, nil
end

--- The order after moving the movable column at index `fromIdx` of the saved order to index `toIdx`, computed without
--- writing anything. nil when the move changes nothing or an index is out of range. The list is a fresh table.
---@param gridId string
---@param fromIdx integer
---@param toIdx integer
---@return string[]|nil
function GridColumns.OrderAfter(gridId, fromIdx, toIdx)
	if not GridDef(gridId) then return nil end
	local order = SavedOrder(gridId)
	local n = #order
	local src = math.floor(tonumber(fromIdx) or 0)
	local dst = math.floor(tonumber(toIdx) or 0)
	if src < 1 or src > n or dst < 1 or dst > n or src == dst then return nil end
	local key = table.remove(order, src)
	table.insert(order, dst, key)
	return order
end

return GridColumns
