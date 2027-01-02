local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.Pricebook: the registry of the Agio Sync tables. Agio Sync writes its price files into the addon folder that owns
-- them: Agio_Prices (pricebook_active, pricebook_status, pricebook_extras), Agio_History (pricebook_history),
-- Agio_Houses (pricebook_houses) and Agio_Realms (pricebook_realm_1..3). Each addon has its own addon namespace, so a
-- table loaded by one addon is not visible to another: the Publish file of each folder hands its tables to this
-- registry with Set, and every reader asks Get.
-- A table that is not published (its addon is not loaded) is nil, and the reader has no figure from that file.

local Pricebook = {}
Agio.Pricebook = Pricebook

-- The kinds the registry holds. Anything else is refused.
local KINDS = { active = true, status = true, extras = true, history = true, houses = true, realms = true }

-- The published table of each kind, and where it came from.
local tables = {}
local origins = {}

-- The rows of every house of a houses book.
---@param book any
---@return integer
local function CountHouses(book)
	local n = 0
	if type(book) == "table" and type(book.houses) == "table" then
		for _, house in pairs(book.houses) do
			n = n + (type(house) == "table" and Agio.PriceRows.Count(house.data) or 0)
		end
	end
	return n
end

-- The number of rows of a published table, for the log: the item rows of the pricebook and of the history, the rows of all
-- houses of the houses file. nil for a table with no rows to count (the status and the extras).
---@param kind string
---@param tbl table
---@return integer|nil
local function CountRows(kind, tbl)
	if kind == "active" then
		return Agio.PriceRows.Count(tbl.items and tbl.items.data)
	elseif kind == "history" then
		return Agio.PriceRows.Count(tbl.items)
	elseif kind == "houses" then
		return CountHouses(tbl)
	elseif kind == "realms" then
		local n = 0
		for _, book in pairs(tbl) do
			n = n + CountHouses(book)
		end
		return n
	end
	return nil
end

--- Publishes one Agio Sync table (the one of its addon namespace). A table replaces the one of its kind. Logs the publish with
--- its row count when it has one, and fires PRICEBOOK_PUBLISHED with { kind } so the caches and the open windows can refresh.
--- Nothing is published for a value that is not a table.
---@param kind string  "active" | "status" | "extras" | "history" | "houses" | "realms"
---@param tbl any
---@param info { origin: string|nil, date: string|number|nil, ms: number|nil }|nil  where it came from ("file", "copy" or "mixed")
---@return boolean published
function Pricebook.Set(kind, tbl, info)
	if not KINDS[kind] then
		Agio.Log("warn", "pricebook", "kind.unknown", "Unknown pricebook kind: nothing published", { kind = tostring(kind) })
		return false
	end
	if type(tbl) ~= "table" then
		return false
	end
	info = info or {}
	tables[kind] = tbl
	origins[kind] = info.origin
	Agio.Log("info", "pricebook", "published", "Agio Sync table published", {
		kind = kind, rows = CountRows(kind, tbl), origin = info.origin, date = info.date,
	}, info.ms)
	Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = kind })
	return true
end

--- The published table of one kind, or nil while its addon has not published it.
---@param kind string
---@return table|nil
function Pricebook.Get(kind)
	if not KINDS[kind] then
		return nil
	end
	return tables[kind]
end

--- Where the published table of a kind came from: "file", "copy" or "mixed" (houses of both). nil when it is not known.
---@param kind string
---@return string|nil
function Pricebook.Origin(kind)
	return origins[kind]
end

--- Offline tests only: forgets every published table.
function Pricebook.ResetForTests()
	tables, origins = {}, {}
end

return Pricebook
