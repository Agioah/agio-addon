-- Synthetic Agio Sync pricebook history on request (schema 1) for the offline tests. It writes ns.PricebookHistory the way the
-- app's pricebook_history.lua does: one packed string per item id, "<hourly>|<daily>", where each point is
-- "<key>,<lowest>,<typical>,<listings>" (an empty field is no value) and the points are separated by ';'.
-- Tests only: never listed in a TOC and never loaded by the game.
local History = {}

-- One point of a packed string. A field left nil is written empty.
---@param p table  { key, lowest, typical, listings }
---@return string
local function Point(p)
	local function field(v)
		return v ~= nil and tostring(v) or ""
	end
	return table.concat({ field(p.key), field(p.lowest), field(p.typical), field(p.listings) }, ",")
end

-- The packed string of one item: the hourly points, a '|', the daily points (both ascending by key, as the app writes them).
---@param hourly table[]|nil
---@param daily table[]|nil
---@return string
function History.Pack(hourly, daily)
	local h, d = {}, {}
	for i, p in ipairs(hourly or {}) do
		h[i] = Point(p)
	end
	for i, p in ipairs(daily or {}) do
		d[i] = Point(p)
	end
	return table.concat(h, ";") .. "|" .. table.concat(d, ";")
end

-- Writes ns.PricebookHistory with the given items. items: { [itemId] = { hourly = {...}, daily = {...} } }. The header
-- names the house of the series (default: the US Normal Horde the offline tests assume).
---@param ns table  the addon namespace the adapter reads
---@param items table
---@param series table|nil  { region, ruleset, faction }
---@param opts table|nil    { all_items = boolean }
function History.Set(ns, items, series, opts)
	local packed = {}
	for id, rec in pairs(items) do
		packed[id] = History.Pack(rec.hourly, rec.daily)
	end
	ns.PricebookHistory = {
		schema = "agio_vault.history",
		schema_version = 1,
		as_of_date = "2026-12-01",
		all_items = opts and opts.all_items == true or nil,
		series = series or { region = "US", ruleset = "Normal", faction = "Horde" },
		items = packed,
	}
end

-- Removes ns.PricebookHistory (the state before any history was loaded).
---@param ns table
function History.Clear(ns)
	ns.PricebookHistory = nil
end

return History
